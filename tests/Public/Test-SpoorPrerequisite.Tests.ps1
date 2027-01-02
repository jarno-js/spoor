BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '..\Helpers\SpoorTestHelpers.ps1')
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1') -Force

    # Een configuratie waarbij, met de standaardmocks hieronder, ELKE controle OK zou geven:
    # elke test wijzigt enkel wat voor DIE ene controle nodig is.
    function New-SpoorTestPrereqConfig {
        @{
            Environment = 'Workgroup'
            Collectors  = @{ Enabled = @() }
            Output      = @{ Path = (Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString())) }
            Tools       = @{ Path = $TestDrive }
            VirusTotal  = @{ Enabled = $false }
        }
    }
}

AfterAll {
    Remove-SpoorTestStub
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Test-SpoorPrerequisite' {
    BeforeEach {
        Mock -ModuleName Spoor -CommandName Write-SpoorLog
        Mock -ModuleName Spoor -CommandName Test-SpoorConfig -MockWith { [PSCustomObject]@{ IsValid = $true; Errors = @() } }
        Mock -ModuleName Spoor -CommandName Get-Module -MockWith { [PSCustomObject]@{ Version = [version]'99.0.0' } } -ParameterFilter { $ListAvailable }
        Mock -ModuleName Spoor -CommandName Get-Command -MockWith { [PSCustomObject]@{ Name = 'Get-SecretVault' } } -ParameterFilter { $Name -eq 'Get-SecretVault' }
        Mock -ModuleName Spoor -CommandName Get-SecretVault -MockWith { [PSCustomObject]@{ Name = 'Spoor'; ModuleName = 'Microsoft.PowerShell.SecretStore' } }
        Mock -ModuleName Spoor -CommandName Get-SpoorEnvironmentCommand -MockWith {
            { [CmdletBinding(SupportsShouldProcess)] param() [PSCustomObject]@{ NotAfter = (Get-Date).AddYears(1) } }
        } -ParameterFilter { $Operation -eq 'GetManagementCertificate' }
        Mock -ModuleName Spoor -CommandName Get-SpoorEnvironmentCommand -MockWith {
            { param($Config) 'Spoor' }
        } -ParameterFilter { $Operation -eq 'GetVaultName' }
        Mock -ModuleName Spoor -CommandName Get-SpoorVirusTotalApiKey -MockWith { 'nep-sleutel-nooit-getoond' }
        Mock -ModuleName Spoor -CommandName Test-SpoorAdministrator -MockWith { $true }
        Mock -ModuleName Spoor -CommandName Get-SpoorCollector -MockWith { @() }
    }

    It 'geeft OK voor alle controles als alles in orde is' {
        $resultaten = Test-SpoorPrerequisite -Config (New-SpoorTestPrereqConfig) -Local
        $resultaten | Should -Not -BeNullOrEmpty
        ($resultaten | Where-Object Status -ne 'OK') | Should -BeNullOrEmpty
        ($resultaten | Where-Object Name -eq 'PowerShell-versie').Status | Should -Be 'OK'
    }

    It 'slaat de kluis, het certificaat en de SecretManagement/SecretStore/ThreadJob-modules over bij -Local' {
        # -Local haalt nooit een credential van een andere pc op en gebruikt nooit thread jobs
        # (zie Invoke-SpoorCollection.ps1): deze controles gaan dan enkel over infrastructuur
        # die een lokale run niet nodig heeft, en zouden ze anders onnodig blokkeren.
        Mock -ModuleName Spoor -CommandName Get-Module -ParameterFilter { $ListAvailable } -MockWith { $null }
        Mock -ModuleName Spoor -CommandName Get-SecretVault -MockWith { $null }
        Mock -ModuleName Spoor -CommandName Get-SpoorEnvironmentCommand -MockWith {
            { [CmdletBinding(SupportsShouldProcess)] param() $null }
        } -ParameterFilter { $Operation -eq 'GetManagementCertificate' }

        $resultaten = Test-SpoorPrerequisite -Config (New-SpoorTestPrereqConfig) -Local
        ($resultaten | Where-Object Status -ne 'OK') | Should -BeNullOrEmpty
        ($resultaten | Where-Object Name -like 'Module:*') | Should -BeNullOrEmpty
        ($resultaten | Where-Object Name -eq 'Beheercertificaat') | Should -BeNullOrEmpty
        ($resultaten | Where-Object Name -like 'Secretkluis*') | Should -BeNullOrEmpty
    }

    Context 'Vereiste modules' {
        It 'geeft Fout als een module niet geïnstalleerd is' {
            Mock -ModuleName Spoor -CommandName Get-Module -ParameterFilter { $ListAvailable -and "$Name" -eq 'Microsoft.PowerShell.SecretStore' }
            $resultaat = Test-SpoorPrerequisite -Config (New-SpoorTestPrereqConfig) | Where-Object Name -eq 'Module: Microsoft.PowerShell.SecretStore'
            $resultaat.Status | Should -Be 'Fout'
            $resultaat.Fix | Should -Match 'Install-Module Microsoft\.PowerShell\.SecretStore'
        }

        It 'geeft Waarschuwing als een module ouder is dan de minimumversie' {
            Mock -ModuleName Spoor -CommandName Get-Module -MockWith { [PSCustomObject]@{ Version = [version]'0.0.1' } } -ParameterFilter { $ListAvailable -and "$Name" -eq 'Microsoft.PowerShell.ThreadJob' }
            $resultaat = Test-SpoorPrerequisite -Config (New-SpoorTestPrereqConfig) | Where-Object Name -eq 'Module: Microsoft.PowerShell.ThreadJob'
            $resultaat.Status | Should -Be 'Waarschuwing'
        }
    }

    Context 'Configuratie' {
        It 'geeft Fout met de concrete fouten als de configuratie ongeldig is' {
            Mock -ModuleName Spoor -CommandName Test-SpoorConfig -MockWith { [PSCustomObject]@{ IsValid = $false; Errors = @('Output.Path ontbreekt.') } }
            $resultaat = Test-SpoorPrerequisite -Config (New-SpoorTestPrereqConfig) | Where-Object Name -eq 'Configuratie'
            $resultaat.Status | Should -Be 'Fout'
            $resultaat.Detail | Should -Match 'Output\.Path ontbreekt\.'
        }
    }

    Context 'Beheercertificaat' {
        It 'geeft Fout als er geen certificaat gevonden is' {
            Mock -ModuleName Spoor -CommandName Get-SpoorEnvironmentCommand -MockWith {
                { [CmdletBinding(SupportsShouldProcess)] param() $null }
            } -ParameterFilter { $Operation -eq 'GetManagementCertificate' }
            $resultaat = Test-SpoorPrerequisite -Config (New-SpoorTestPrereqConfig) | Where-Object Name -eq 'Beheercertificaat'
            $resultaat.Status | Should -Be 'Fout'
        }

        It 'geeft Waarschuwing als het certificaat binnen 30 dagen verloopt' {
            Mock -ModuleName Spoor -CommandName Get-SpoorEnvironmentCommand -MockWith {
                { [CmdletBinding(SupportsShouldProcess)] param() [PSCustomObject]@{ NotAfter = (Get-Date).AddDays(10) } }
            } -ParameterFilter { $Operation -eq 'GetManagementCertificate' }
            $resultaat = Test-SpoorPrerequisite -Config (New-SpoorTestPrereqConfig) | Where-Object Name -eq 'Beheercertificaat'
            $resultaat.Status | Should -Be 'Waarschuwing'
        }

        It 'geeft OK als het certificaat nog ruim geldig is' {
            $resultaat = Test-SpoorPrerequisite -Config (New-SpoorTestPrereqConfig) | Where-Object Name -eq 'Beheercertificaat'
            $resultaat.Status | Should -Be 'OK'
        }
    }

    Context 'Secretkluis' {
        It 'geeft Fout als de kluis niet bestaat' {
            Mock -ModuleName Spoor -CommandName Get-SecretVault -MockWith { $null }
            $resultaat = Test-SpoorPrerequisite -Config (New-SpoorTestPrereqConfig) | Where-Object Name -like "Secretkluis*"
            $resultaat.Status | Should -Be 'Fout'
        }

        It 'geeft Fout (met verwijzing naar de modulecontrole) als Get-SecretVault niet bestaat' {
            Mock -ModuleName Spoor -CommandName Get-Command -MockWith { $null } -ParameterFilter { $Name -eq 'Get-SecretVault' }
            $resultaat = Test-SpoorPrerequisite -Config (New-SpoorTestPrereqConfig) | Where-Object Name -like "Secretkluis*"
            $resultaat.Status | Should -Be 'Fout'
            $resultaat.Detail | Should -Match 'SecretManagement'
        }

        It 'geeft OK als de kluis al bestaat' {
            $resultaat = Test-SpoorPrerequisite -Config (New-SpoorTestPrereqConfig) | Where-Object Name -like "Secretkluis*"
            $resultaat.Status | Should -Be 'OK'
        }
    }

    Context 'Output.Path schrijfbaar' {
        It 'geeft Fout als Output.Path niet geschreven kan worden' {
            $blokker = Join-Path -Path $TestDrive -ChildPath "blokker-$([guid]::NewGuid())"
            Set-Content -LiteralPath $blokker -Value 'x'
            $config = New-SpoorTestPrereqConfig
            $config.Output.Path = Join-Path -Path $blokker -ChildPath 'Sub'
            $resultaat = Test-SpoorPrerequisite -Config $config | Where-Object Name -eq 'Output.Path schrijfbaar'
            $resultaat.Status | Should -Be 'Fout'
        }

        It 'geeft OK als Output.Path echt geschreven en weer verwijderd kan worden' {
            $resultaat = Test-SpoorPrerequisite -Config (New-SpoorTestPrereqConfig) | Where-Object Name -eq 'Output.Path schrijfbaar'
            $resultaat.Status | Should -Be 'OK'
        }
    }

    Context 'Externe hulpprogramma''s (Autoruns-achtig, generiek)' {
        BeforeEach {
            Mock -ModuleName Spoor -CommandName Get-SpoorCollector -MockWith {
                [PSCustomObject]@{ Name = 'NepCollector'; RequiredTools = @(); OptionalTools = @('nep-tool.exe'); DefaultOptions = @{ Mode = 'Auto' } }
            }
        }

        It 'geeft Fout als het hulpprogramma ontbreekt terwijl Mode op Autoruns staat' {
            Mock -ModuleName Spoor -CommandName Get-SpoorTool -MockWith { [PSCustomObject]@{ IsUsable = $false; Message = 'nep-tool.exe ontbreekt.' } }
            $config = New-SpoorTestPrereqConfig
            $config.Collectors.Enabled = @('NepCollector')
            $config.Collectors.Options = @{ NepCollector = @{ Mode = 'Autoruns' } }
            $resultaat = Test-SpoorPrerequisite -Config $config | Where-Object Name -eq 'Hulpprogramma: nep-tool.exe'
            $resultaat.Status | Should -Be 'Fout'
        }

        It 'meldt niets over het hulpprogramma als Mode niet op Autoruns staat' {
            $config = New-SpoorTestPrereqConfig
            $config.Collectors.Enabled = @('NepCollector')
            $resultaten = Test-SpoorPrerequisite -Config $config
            ($resultaten | Where-Object Name -like 'Hulpprogramma:*') | Should -BeNullOrEmpty
        }

        It 'geeft OK als het hulpprogramma aanwezig en geldig is bij Mode Autoruns' {
            Mock -ModuleName Spoor -CommandName Get-SpoorTool -MockWith { [PSCustomObject]@{ IsUsable = $true; Path = 'C:\Tools\nep-tool.exe' } }
            $config = New-SpoorTestPrereqConfig
            $config.Collectors.Enabled = @('NepCollector')
            $config.Collectors.Options = @{ NepCollector = @{ Mode = 'Autoruns' } }
            $resultaat = Test-SpoorPrerequisite -Config $config | Where-Object Name -eq 'Hulpprogramma: nep-tool.exe'
            $resultaat.Status | Should -Be 'OK'
        }
    }

    Context 'VirusTotal-sleutel' {
        It 'meldt niets als VirusTotal uitstaat' {
            $resultaten = Test-SpoorPrerequisite -Config (New-SpoorTestPrereqConfig)
            ($resultaten | Where-Object Name -eq 'VirusTotal-sleutel') | Should -BeNullOrEmpty
        }

        It 'geeft Waarschuwing (geen Fout) als VirusTotal aanstaat zonder sleutel' {
            Mock -ModuleName Spoor -CommandName Get-SpoorVirusTotalApiKey -MockWith { $null }
            $config = New-SpoorTestPrereqConfig
            $config.VirusTotal.Enabled = $true
            $resultaat = Test-SpoorPrerequisite -Config $config | Where-Object Name -eq 'VirusTotal-sleutel'
            $resultaat.Status | Should -Be 'Waarschuwing'
        }

        It 'geeft OK als VirusTotal aanstaat met een sleutel' {
            $config = New-SpoorTestPrereqConfig
            $config.VirusTotal.Enabled = $true
            $resultaat = Test-SpoorPrerequisite -Config $config | Where-Object Name -eq 'VirusTotal-sleutel'
            $resultaat.Status | Should -Be 'OK'
        }
    }

    Context 'Administrator' {
        It 'wordt enkel gecontroleerd met -Local' {
            $resultaten = Test-SpoorPrerequisite -Config (New-SpoorTestPrereqConfig)
            ($resultaten | Where-Object Name -eq 'Administrator') | Should -BeNullOrEmpty
        }

        It 'geeft Waarschuwing (geen Fout) zonder adminrechten bij -Local' {
            Mock -ModuleName Spoor -CommandName Test-SpoorAdministrator -MockWith { $false }
            $resultaat = Test-SpoorPrerequisite -Config (New-SpoorTestPrereqConfig) -Local | Where-Object Name -eq 'Administrator'
            $resultaat.Status | Should -Be 'Waarschuwing'
        }

        It 'geeft OK met adminrechten bij -Local' {
            $resultaat = Test-SpoorPrerequisite -Config (New-SpoorTestPrereqConfig) -Local | Where-Object Name -eq 'Administrator'
            $resultaat.Status | Should -Be 'OK'
        }
    }

    It 'toont nergens de VirusTotal-sleutel zelf, enkel OF ze gezet is' {
        $config = New-SpoorTestPrereqConfig
        $config.VirusTotal.Enabled = $true
        $resultaten = Test-SpoorPrerequisite -Config $config -Local
        $tekst = $resultaten | ForEach-Object { "$($_.Name) $($_.Status) $($_.Detail) $($_.Fix)" }
        $tekst | Should -Not -Match 'nep-sleutel-nooit-getoond'
    }
}

Describe 'Test-SpoorPrerequisite onder StrictMode, met de ECHTE Write-SpoorLog' {
    <#
        REGRESSIETEST voor punt 2: Describe 'Test-SpoorPrerequisite' hierboven mockt Write-
        SpoorLog in ELKE test weg (zie de globale BeforeEach), waardoor de echte functiebody van
        Write-SpoorLog (en dus het $Level-parameter waarover de bugmelding ging) daar NOOIT
        effectief uitgevoerd wordt. Deze Describe mockt Write-SpoorLog NIET, zodat Add-
        Resultaat's voortgangsregel (zie Test-SpoorPrerequisite.ps1) de ECHTE Write-SpoorLog voor
        elke controle aanroept, onder een expliciete Set-StrictMode -Version Latest.
    #>
    BeforeEach {
        Set-StrictMode -Version Latest
        Mock -ModuleName Spoor -CommandName Test-SpoorConfig -MockWith { [PSCustomObject]@{ IsValid = $true; Errors = @() } }
        Mock -ModuleName Spoor -CommandName Get-Module -MockWith { [PSCustomObject]@{ Version = [version]'99.0.0' } } -ParameterFilter { $ListAvailable }
        Mock -ModuleName Spoor -CommandName Get-Command -MockWith { [PSCustomObject]@{ Name = 'Get-SecretVault' } } -ParameterFilter { $Name -eq 'Get-SecretVault' }
        Mock -ModuleName Spoor -CommandName Get-SecretVault -MockWith { [PSCustomObject]@{ Name = 'Spoor'; ModuleName = 'Microsoft.PowerShell.SecretStore' } }
        Mock -ModuleName Spoor -CommandName Get-SpoorEnvironmentCommand -MockWith {
            { [CmdletBinding(SupportsShouldProcess)] param() [PSCustomObject]@{ NotAfter = (Get-Date).AddYears(1) } }
        } -ParameterFilter { $Operation -eq 'GetManagementCertificate' }
        Mock -ModuleName Spoor -CommandName Get-SpoorEnvironmentCommand -MockWith {
            { param($Config) 'Spoor' }
        } -ParameterFilter { $Operation -eq 'GetVaultName' }
        Mock -ModuleName Spoor -CommandName Get-SpoorVirusTotalApiKey -MockWith { 'nep-sleutel-nooit-getoond' }
        Mock -ModuleName Spoor -CommandName Test-SpoorAdministrator -MockWith { $true }
        Mock -ModuleName Spoor -CommandName Get-SpoorCollector -MockWith { @() }
    }

    It 'geeft geen enkele StrictMode-fout als alles OK is (incl. de Secretkluis-controle)' {
        { $script:resultaten = Test-SpoorPrerequisite -Config (New-SpoorTestPrereqConfig) } | Should -Not -Throw
        ($script:resultaten | Where-Object Status -ne 'OK') | Should -BeNullOrEmpty
        ($script:resultaten | Where-Object Name -like 'Secretkluis*').Status | Should -Be 'OK' -Because 'de bugmelding noemde specifiek deze regel als ontbrekend'
    }

    It 'geeft geen StrictMode-fout bij een Waarschuwing-controle (verouderde module)' {
        Mock -ModuleName Spoor -CommandName Get-Module -MockWith { [PSCustomObject]@{ Version = [version]'0.0.1' } } -ParameterFilter { $ListAvailable -and "$Name" -eq 'Microsoft.PowerShell.ThreadJob' }
        { Test-SpoorPrerequisite -Config (New-SpoorTestPrereqConfig) } | Should -Not -Throw
    }

    It 'geeft geen StrictMode-fout bij een Fout-controle (ontbrekende module/kluis)' {
        Mock -ModuleName Spoor -CommandName Get-Module -ParameterFilter { $ListAvailable -and "$Name" -eq 'Microsoft.PowerShell.SecretStore' }
        Mock -ModuleName Spoor -CommandName Get-SecretVault -MockWith { $null }
        { $script:resultaten = Test-SpoorPrerequisite -Config (New-SpoorTestPrereqConfig) } | Should -Not -Throw
        ($script:resultaten | Where-Object Name -like 'Secretkluis*').Status | Should -Be 'Fout'
    }

    It 'geeft geen StrictMode-fout bij -Local (andere controles overgeslagen)' {
        { Test-SpoorPrerequisite -Config (New-SpoorTestPrereqConfig) -Local } | Should -Not -Throw
    }
}
