BeforeAll {
    $script:ModulePath = Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1'
    $script:ExampleConfigPath = Join-Path -Path $PSScriptRoot -ChildPath '..\..\config\Spoor.config.example.psd1'
    Import-Module -Name $script:ModulePath -Force

    function New-GeldigeTestConfig {
        @{
            Environment    = 'Workgroup'
            ManagementHost = @{ IPAddress = '192.168.1.10' }
            Computers      = @(
                @{ Name = 'PC-01'; Role = 'Bureau' }
                @{ Name = 'PC-02'; Role = 'Kassa' }
            )
            Collectors     = @{ Enabled = @('System') }
            Rules          = @{ Enabled = @() }
            Logging        = @{ Level = 'Info'; Path = '.\Output\Logs'; RetentionDays = 30 }
            Output         = @{ Path = '.\Output' }
            AllowedPorts   = @{ Global = @(53, 80, 443); PerProcess = @{ 'Teams.exe' = @(3478, 3479) } }
        }
    }
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Test-SpoorConfig' {
    It 'keurt de voorbeeldconfiguratie goed' {
        $resultaat = Test-SpoorConfig -Path $script:ExampleConfigPath
        $resultaat.IsValid | Should -Be $true
        $resultaat.Errors | Should -BeNullOrEmpty
    }

    It 'keurt een geldige configuratie goed' {
        $resultaat = Test-SpoorConfig -Config (New-GeldigeTestConfig)
        $resultaat.IsValid | Should -Be $true
    }

    It 'meldt een ontbrekende verplichte sleutel' {
        $config = New-GeldigeTestConfig
        $config.Remove('Logging')
        $resultaat = Test-SpoorConfig -Config $config
        $resultaat.IsValid | Should -Be $false
        $resultaat.Errors | Should -Contain "De verplichte sleutel 'Logging' ontbreekt in de configuratie."
    }

    It 'meldt een ongeldig IP-adres' {
        $config = New-GeldigeTestConfig
        $config.ManagementHost.IPAddress = '999.999.999.999'
        $resultaat = Test-SpoorConfig -Config $config
        $resultaat.IsValid | Should -Be $false
        ($resultaat.Errors -join ' ') | Should -Match 'IPv4-adres'
    }

    It 'meldt een te lange computernaam' {
        $config = New-GeldigeTestConfig
        $config.Computers = @(@{ Name = 'DIT-IS-EEN-VEEL-TE-LANGE-NAAM'; Role = 'Bureau' })
        $resultaat = Test-SpoorConfig -Config $config
        $resultaat.IsValid | Should -Be $false
        ($resultaat.Errors -join ' ') | Should -Match 'NetBIOS-naam'
    }

    It 'meldt een dubbele computernaam' {
        $config = New-GeldigeTestConfig
        $config.Computers = @(
            @{ Name = 'PC-01'; Role = 'Bureau' }
            @{ Name = 'PC-01'; Role = 'Kassa' }
        )
        $resultaat = Test-SpoorConfig -Config $config
        $resultaat.IsValid | Should -Be $false
        ($resultaat.Errors -join ' ') | Should -Match 'meermaals'
    }

    It 'meldt een ongeldige poort' {
        $config = New-GeldigeTestConfig
        $config.AllowedPorts.Global = @(70000)
        $resultaat = Test-SpoorConfig -Config $config
        $resultaat.IsValid | Should -Be $false
        ($resultaat.Errors -join ' ') | Should -Match 'poortnummer'
    }

    It 'meldt een onbekend log-niveau' {
        $config = New-GeldigeTestConfig
        $config.Logging.Level = 'Kritiek'
        $resultaat = Test-SpoorConfig -Config $config
        $resultaat.IsValid | Should -Be $false
        ($resultaat.Errors -join ' ') | Should -Match 'Logging.Level'
    }

    It 'meldt een onbestaande omgeving' {
        $config = New-GeldigeTestConfig
        $config.Environment = 'NietBestaandeOmgeving'
        $resultaat = Test-SpoorConfig -Config $config
        $resultaat.IsValid | Should -Be $false
        ($resultaat.Errors -join ' ') | Should -Match 'omgeving'
    }

    It 'meldt duidelijk dat Logging een hashtable moet zijn, zonder te crashen' {
        $config = New-GeldigeTestConfig
        $config.Logging = 'tekst'
        { Test-SpoorConfig -Config $config } | Should -Not -Throw
        $resultaat = Test-SpoorConfig -Config $config
        $resultaat.IsValid | Should -Be $false
        $resultaat.Errors | Should -Contain 'Logging moet een hashtable zijn (@{ ... }).'
    }

    It 'meldt duidelijk dat ManagementHost een hashtable moet zijn, zonder te crashen' {
        $config = New-GeldigeTestConfig
        $config.ManagementHost = 5
        { Test-SpoorConfig -Config $config } | Should -Not -Throw
        $resultaat = Test-SpoorConfig -Config $config
        $resultaat.IsValid | Should -Be $false
        $resultaat.Errors | Should -Contain 'ManagementHost moet een hashtable zijn (@{ ... }).'
    }

    It 'meldt duidelijk dat Collectors een hashtable moet zijn, zonder te crashen' {
        $config = New-GeldigeTestConfig
        $config.Collectors = @('System')
        { Test-SpoorConfig -Config $config } | Should -Not -Throw
        $resultaat = Test-SpoorConfig -Config $config
        $resultaat.IsValid | Should -Be $false
        $resultaat.Errors | Should -Contain 'Collectors moet een hashtable zijn (@{ ... }).'
    }

    It 'meldt duidelijk dat Rules een hashtable moet zijn, zonder te crashen' {
        $config = New-GeldigeTestConfig
        $config.Rules = 'tekst'
        { Test-SpoorConfig -Config $config } | Should -Not -Throw
        $resultaat = Test-SpoorConfig -Config $config
        $resultaat.IsValid | Should -Be $false
        $resultaat.Errors | Should -Contain 'Rules moet een hashtable zijn (@{ ... }).'
    }

    It 'weigert een Allowlist die geen lijst is, zonder te crashen' {
        $config = New-GeldigeTestConfig
        $config.Allowlist = 'tekst'
        { Test-SpoorConfig -Config $config } | Should -Not -Throw
        $resultaat = Test-SpoorConfig -Config $config
        $resultaat.IsValid | Should -Be $false
        $resultaat.Errors -join ' ' | Should -Match 'Allowlist moet een lijst'
    }

    It 'meldt duidelijk dat AllowedPorts een hashtable moet zijn, zonder te crashen' {
        $config = New-GeldigeTestConfig
        $config.AllowedPorts = 'tekst'
        { Test-SpoorConfig -Config $config } | Should -Not -Throw
        $resultaat = Test-SpoorConfig -Config $config
        $resultaat.IsValid | Should -Be $false
        $resultaat.Errors | Should -Contain 'AllowedPorts moet een hashtable zijn (@{ ... }).'
    }

    It 'keurt een geldige omgeving met Environment.psd1 goed (Workgroup)' {
        $resultaat = Test-SpoorConfig -Config (New-GeldigeTestConfig)
        $resultaat.IsValid | Should -Be $true
    }

    It 'meldt een onbekende collector met de lijst van beschikbare (dynamisch opgevraagd)' {
        Mock -ModuleName Spoor -CommandName Get-SpoorCollector -MockWith {
            [PSCustomObject]@{ Name = 'Alfa'; DefaultOptions = @{} }
            [PSCustomObject]@{ Name = 'Beta'; DefaultOptions = @{} }
        }
        $config = New-GeldigeTestConfig
        $config.Collectors.Enabled = @('Alfa', 'Bestaatniet')
        $resultaat = Test-SpoorConfig -Config $config
        $resultaat.Errors.Count | Should -Be 1
        $resultaat.Errors[0] | Should -Match "'Bestaatniet'.*Beschikbare collectors: Alfa, Beta"
    }

    It 'controleert Collectors.Options: <Melding>' -ForEach @(
        @{ Opties = 'tekst'; Melding = 'Collectors.Options moet een hashtable' }
        @{ Opties = @{ Gamma = @{} }; Melding = "onbekende collector 'Gamma'" }
        @{ Opties = @{ Alfa = 'tekst' }; Melding = 'Collectors.Options.Alfa moet een hashtable' }
        @{ Opties = @{ Alfa = @{ Tikfout = 1 } }; Melding = "optie 'Tikfout' niet.*MetHash" }
        @{ Opties = @{ Alfa = @{ MetHash = $false } }; Melding = '' }
    ) {
        Mock -ModuleName Spoor -CommandName Get-SpoorCollector -MockWith { [PSCustomObject]@{ Name = 'Alfa'; DefaultOptions = @{ MetHash = $true } } }
        $config = New-GeldigeTestConfig
        $config.Collectors = @{ Enabled = @('Alfa'); Options = $Opties }
        $resultaat = Test-SpoorConfig -Config $config
        $resultaat.IsValid | Should -Be ($Melding -eq '')
        ($resultaat.Errors -join ' ') | Should -Match $Melding
    }

    It 'controleert Connection: <Melding>' -ForEach @(
        @{ Waarde = @{ OpenTimeoutSeconds = 1; OperationTimeoutSeconds = 3600 }; Melding = '' }
        @{ Waarde = @{}; Melding = '' }
        @{ Waarde = 'tekst'; Melding = 'Connection moet een hashtable' }
        @{ Waarde = @{ OpenTimeoutSeconds = 0 }; Melding = 'Connection.OpenTimeoutSeconds \(0\)' }
        @{ Waarde = @{ OperationTimeoutSeconds = 3601 }; Melding = 'Connection.OperationTimeoutSeconds \(3601\)' }
        @{ Waarde = @{ OpenTimeoutSeconds = '15' }; Melding = 'geheel getal' }
    ) {
        $config = New-GeldigeTestConfig
        $config.Connection = $Waarde
        $resultaat = Test-SpoorConfig -Config $config
        $resultaat.IsValid | Should -Be ($Melding -eq '')
        ($resultaat.Errors -join ' ') | Should -Match $Melding
    }

    It 'controleert Tools: <Melding>' -ForEach @(
        @{ Waarde = @{ Path = '.\Tools' }; Melding = '' }
        @{ Waarde = 'tekst'; Melding = 'Tools moet een hashtable' }
        @{ Waarde = @{ Path = '' }; Melding = 'Tools.Path' }
    ) {
        $config = New-GeldigeTestConfig
        $config.Tools = $Waarde
        $resultaat = Test-SpoorConfig -Config $config
        $resultaat.IsValid | Should -Be ($Melding -eq '')
        ($resultaat.Errors -join ' ') | Should -Match $Melding
    }

    It 'keurt een geldige Secrets.VaultName goed' {
        $config = New-GeldigeTestConfig
        $config.Secrets = @{ VaultName = 'Spoor' }
        (Test-SpoorConfig -Config $config).IsValid | Should -Be $true
    }

    It 'keurt een geldige SpoorAccount.Name goed' {
        $config = New-GeldigeTestConfig
        $config.SpoorAccount = @{ Name = 'beheer-account' }
        (Test-SpoorConfig -Config $config).IsValid | Should -Be $true
    }

    It 'meldt een ongeldige sleutel <Sleutel>: <Melding>' -ForEach @(
        @{ Sleutel = 'Secrets'; Waarde = 'tekst'; Melding = 'Secrets moet een hashtable' }
        @{ Sleutel = 'Secrets'; Waarde = @{ VaultName = '' }; Melding = 'Secrets.VaultName' }
        @{ Sleutel = 'Secrets'; Waarde = @{ VaultName = 'Spoor?' }; Melding = 'geen geldige kluisnaam' }
        @{ Sleutel = 'SpoorAccount'; Waarde = 'tekst'; Melding = 'SpoorAccount moet een hashtable' }
        @{ Sleutel = 'SpoorAccount'; Waarde = @{ Name = '' }; Melding = 'SpoorAccount.Name mag niet leeg zijn' }
        @{ Sleutel = 'Output'; Waarde = 'tekst'; Melding = 'Output moet een hashtable' }
        @{ Sleutel = 'Output'; Waarde = @{}; Melding = 'Output.Path ontbreekt' }
        @{ Sleutel = 'Logging'; Waarde = @{ Level = 'Info'; RetentionDays = 30 }; Melding = 'Logging.Path ontbreekt' }
    ) {
        $config = New-GeldigeTestConfig
        $config[$Sleutel] = $Waarde
        $resultaat = Test-SpoorConfig -Config $config
        $resultaat.IsValid | Should -Be $false
        ($resultaat.Errors -join ' ') | Should -Match $Melding
    }

    It 'meldt alle fouten tegelijk bij meerdere problemen' {
        $config = New-GeldigeTestConfig
        $config.ManagementHost.IPAddress = 'ongeldig'
        $config.Logging.Level = 'Kritiek'
        $config.Environment = 'NietBestaandeOmgeving'
        $resultaat = Test-SpoorConfig -Config $config
        $resultaat.IsValid | Should -Be $false
        $resultaat.Errors.Count | Should -BeGreaterOrEqual 3
    }
}

Describe 'Test-SpoorConfig - Environment.psd1' {
    BeforeAll {
        $script:FakeEnvironmentPath = Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Environments\TestFakeOmgeving'
        New-Item -ItemType Directory -Path $script:FakeEnvironmentPath -Force | Out-Null
    }

    AfterAll {
        Remove-Item -Path $script:FakeEnvironmentPath -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'meldt een ontbrekend Environment.psd1' {
        $config = New-GeldigeTestConfig
        $config.Environment = 'TestFakeOmgeving'
        $resultaat = Test-SpoorConfig -Config $config
        $resultaat.IsValid | Should -Be $false
        ($resultaat.Errors -join ' ') | Should -Match 'heeft geen Environment.psd1'
    }

    It 'meldt een Environment.psd1 waarvan Name niet overeenkomt met de mapnaam' {
        '@{ Name = ''AndereNaam''; Description = ''test''; Version = ''0.1.0'' }' |
            Set-Content -Path (Join-Path -Path $script:FakeEnvironmentPath -ChildPath 'Environment.psd1')

        $config = New-GeldigeTestConfig
        $config.Environment = 'TestFakeOmgeving'
        $resultaat = Test-SpoorConfig -Config $config
        $resultaat.IsValid | Should -Be $false
        ($resultaat.Errors -join ' ') | Should -Match 'verkeerde\) Name'
    }

    Context 'Regels, allowlist en analyse' {
        It 'weigert een onbekende regel en toont welke er wel zijn' {
            $config = New-GeldigeTestConfig
            $config.Rules.Enabled = @('Bestaatniet')
            (Test-SpoorConfig -Config $config).Errors -join ' ' | Should -Match "De regel 'Bestaatniet' in Rules.Enabled bestaat niet\. Beschikbare regels: UserPathExecutable"
        }

        It 'vindt een tikfout in een optie van een regel' {
            $config = New-GeldigeTestConfig
            $config.Rules = @{ Enabled = @('UserPathExecutable'); Options = @{ UserPathExecutable = @{ UnsignedWeigt = 3 }; Foute = @{} } }
            $fouten = (Test-SpoorConfig -Config $config).Errors -join ' '
            $fouten | Should -Match "kent de optie 'UnsignedWeigt' niet\. Beschikbare opties: .*UnsignedWeight"
            $fouten | Should -Match "onbekende regel 'Foute'"
        }

        It 'legt bij de oude vorm van Allowlist uit hoe het nu moet' {
            $config = New-GeldigeTestConfig
            $config.Allowlist = @{ Publishers = @('Discord Inc.'); Paths = @(); Hashes = @() }
            (Test-SpoorConfig -Config $config).Errors -join ' ' | Should -Match "oude vorm.*Voorbeeld: Allowlist = @\( @\{ Publisher = .*Reason ="
        }

        It 'aanvaardt geldige uitzonderingen' {
            $config = New-GeldigeTestConfig
            $config.Allowlist = @(@{ Publisher = 'X'; Reason = 'r' }, @{ Path = 'C:\A\*'; Reason = 'r'; Rules = @('R1') }, @{ Sha256 = ('a' * 64); Reason = 'r' })
            (Test-SpoorConfig -Config $config).Errors | Should -BeNullOrEmpty
        }

        It 'weigert een uitzondering: <Wat>' -ForEach @(
            @{ Wat = 'zonder Reason'; Regel = @{ Publisher = 'X' }; Fout = 'Reason ontbreekt' }
            @{ Wat = 'met een lege Reason'; Regel = @{ Publisher = 'X'; Reason = ' ' }; Fout = 'Reason ontbreekt' }
            @{ Wat = 'zonder criterium'; Regel = @{ Reason = 'r' }; Fout = 'minstens Publisher, Path of Sha256' }
            @{ Wat = 'met een tikfout'; Regel = @{ Publisher = 'X'; Reason = 'r'; Pad = 'C:\x' }; Fout = "sleutel 'Pad' bestaat niet" }
            @{ Wat = 'met een foute hash'; Regel = @{ Sha256 = 'abc'; Reason = 'r' }; Fout = '64 hexadecimale' }
            @{ Wat = 'die alles onderdrukt'; Regel = @{ Path = 'C:\*'; Reason = 'r' }; Fout = 'te ruim' }
            @{ Wat = 'voor een onbekende regel'; Regel = @{ Publisher = 'X'; Reason = 'r'; Rules = @('R99') }; Fout = "regel 'R99' bestaat niet" }
        ) {
            $config = New-GeldigeTestConfig
            $config.Allowlist = @($Regel)
            (Test-SpoorConfig -Config $config).Errors -join ' ' | Should -Match $Fout
        }

        It 'controleert Analysis en TrustedPublishers' {
            $config = New-GeldigeTestConfig
            $config.Analysis = @{ CriticalMinRules = 0; Kritiek = 1 }
            $config.TrustedPublishers = @('Goed', 5)
            $fouten = (Test-SpoorConfig -Config $config).Errors -join ' '
            $fouten | Should -Match 'Analysis.CriticalMinRules \(0\)'
            $fouten | Should -Match "sleutel 'Kritiek' niet"
            $fouten | Should -Match 'TrustedPublishers moet een lijst'
        }

        It 'keurt een geldige VirusTotal- en Analysis.VirusTotal-configuratie goed (deel 10)' {
            $config = New-GeldigeTestConfig
            $config.VirusTotal = @{ Enabled = $true; ApiKeyEnvVar = 'SPOOR_VT_APIKEY'; RequestsPerMinute = 4; DailyLimit = 500; CacheDays = 7; NotFoundCacheDays = 1; TimeoutSeconds = 20 }
            $config.Analysis = @{ CriticalMinRules = 2; WarningMinWeight = 1; VirusTotal = @{ MaliciousThreshold = 3; MaliciousWeight = 5; LowDetectionWeight = 2 } }
            (Test-SpoorConfig -Config $config).IsValid | Should -Be $true
        }

        It 'controleert VirusTotal: <Melding>' -ForEach @(
            @{ Waarde = 'tekst'; Melding = 'VirusTotal moet een hashtable' }
            @{ Waarde = @{ Enabled = 'ja' }; Melding = 'VirusTotal.Enabled moet' }
            @{ Waarde = @{ ApiKeyEnvVar = ' ' }; Melding = 'ApiKeyEnvVar mag niet leeg' }
            @{ Waarde = @{ RequestsPerMinute = 0 }; Melding = 'VirusTotal.RequestsPerMinute \(0\)' }
            @{ Waarde = @{ DailyLimit = 0 }; Melding = 'VirusTotal.DailyLimit \(0\)' }
            @{ Waarde = @{ CacheDays = -1 }; Melding = 'VirusTotal.CacheDays \(-1\)' }
            @{ Waarde = @{ NotFoundCacheDays = 400 }; Melding = 'VirusTotal.NotFoundCacheDays \(400\)' }
            @{ Waarde = @{ TimeoutSeconds = 0 }; Melding = 'VirusTotal.TimeoutSeconds \(0\)' }
        ) {
            $config = New-GeldigeTestConfig
            $config.VirusTotal = $Waarde
            (Test-SpoorConfig -Config $config).Errors -join ' ' | Should -Match $Melding
        }

        It 'controleert Analysis.VirusTotal: <Melding>' -ForEach @(
            @{ Waarde = 'tekst'; Melding = 'Analysis.VirusTotal moet een hashtable' }
            @{ Waarde = @{ Tikfout = 1 }; Melding = "sleutel 'Tikfout' niet" }
            @{ Waarde = @{ MaliciousWeight = -1 }; Melding = 'Analysis.VirusTotal.MaliciousWeight \(-1\)' }
            @{ Waarde = @{ MaliciousThreshold = 'drie' }; Melding = 'Analysis.VirusTotal.MaliciousThreshold' }
        ) {
            $config = New-GeldigeTestConfig
            $config.Analysis = @{ CriticalMinRules = 2; WarningMinWeight = 1; VirusTotal = $Waarde }
            (Test-SpoorConfig -Config $config).Errors -join ' ' | Should -Match $Melding
        }

        It 'keurt een geldige Containment-configuratie goed (deel 11)' {
            $config = New-GeldigeTestConfig
            $config.Containment = @{ AllowDhcp = $true; ConfirmSeconds = 120 }
            (Test-SpoorConfig -Config $config).IsValid | Should -Be $true
        }

        It 'controleert Containment: <Melding>' -ForEach @(
            @{ Waarde = 'tekst'; Melding = 'Containment moet een hashtable' }
            @{ Waarde = @{ Tikfout = 1 }; Melding = "Containment kent de sleutel 'Tikfout' niet" }
            @{ Waarde = @{ AllowDhcp = 'ja' }; Melding = 'Containment.AllowDhcp moet' }
            @{ Waarde = @{ ConfirmSeconds = 5 }; Melding = 'Containment.ConfirmSeconds \(5\)' }
            @{ Waarde = @{ ConfirmSeconds = 9999 }; Melding = 'Containment.ConfirmSeconds \(9999\)' }
        ) {
            $config = New-GeldigeTestConfig
            $config.Containment = $Waarde
            (Test-SpoorConfig -Config $config).Errors -join ' ' | Should -Match $Melding
        }
    }

    Context 'Regels, allowlist en analyse' {
        It 'weigert een onbekende regel en toont welke er wel zijn' {
            $config = New-GeldigeTestConfig
            $config.Rules.Enabled = @('Bestaatniet')
            (Test-SpoorConfig -Config $config).Errors -join ' ' | Should -Match "De regel 'Bestaatniet' in Rules.Enabled bestaat niet\. Beschikbare regels: UserPathExecutable"
        }

        It 'vindt een tikfout in een optie van een regel' {
            $config = New-GeldigeTestConfig
            $config.Rules = @{ Enabled = @('UserPathExecutable'); Options = @{ UserPathExecutable = @{ UnsignedWeigt = 3 }; Foute = @{} } }
            $fouten = (Test-SpoorConfig -Config $config).Errors -join ' '
            $fouten | Should -Match "kent de optie 'UnsignedWeigt' niet\. Beschikbare opties: .*UnsignedWeight"
            $fouten | Should -Match "onbekende regel 'Foute'"
        }

        It 'legt bij de oude vorm van Allowlist uit hoe het nu moet' {
            $config = New-GeldigeTestConfig
            $config.Allowlist = @{ Publishers = @('Discord Inc.'); Paths = @(); Hashes = @() }
            (Test-SpoorConfig -Config $config).Errors -join ' ' | Should -Match "oude vorm.*Voorbeeld: Allowlist = @\( @\{ Publisher = .*Reason ="
        }

        It 'aanvaardt geldige uitzonderingen' {
            $config = New-GeldigeTestConfig
            $config.Allowlist = @(@{ Publisher = 'X'; Reason = 'r' }, @{ Path = 'C:\A\*'; Reason = 'r'; Rules = @('R1') }, @{ Sha256 = ('a' * 64); Reason = 'r' })
            (Test-SpoorConfig -Config $config).Errors | Should -BeNullOrEmpty
        }

        It 'weigert een uitzondering: <Wat>' -ForEach @(
            @{ Wat = 'zonder Reason'; Regel = @{ Publisher = 'X' }; Fout = 'Reason ontbreekt' }
            @{ Wat = 'met een lege Reason'; Regel = @{ Publisher = 'X'; Reason = ' ' }; Fout = 'Reason ontbreekt' }
            @{ Wat = 'zonder criterium'; Regel = @{ Reason = 'r' }; Fout = 'minstens Publisher, Path of Sha256' }
            @{ Wat = 'met een tikfout'; Regel = @{ Publisher = 'X'; Reason = 'r'; Pad = 'C:\x' }; Fout = "sleutel 'Pad' bestaat niet" }
            @{ Wat = 'met een foute hash'; Regel = @{ Sha256 = 'abc'; Reason = 'r' }; Fout = '64 hexadecimale' }
            @{ Wat = 'die alles onderdrukt'; Regel = @{ Path = 'C:\*'; Reason = 'r' }; Fout = 'te ruim' }
            @{ Wat = 'voor een onbekende regel'; Regel = @{ Publisher = 'X'; Reason = 'r'; Rules = @('R99') }; Fout = "regel 'R99' bestaat niet" }
        ) {
            $config = New-GeldigeTestConfig
            $config.Allowlist = @($Regel)
            (Test-SpoorConfig -Config $config).Errors -join ' ' | Should -Match $Fout
        }

        It 'controleert Analysis en TrustedPublishers' {
            $config = New-GeldigeTestConfig
            $config.Analysis = @{ CriticalMinRules = 0; Kritiek = 1 }
            $config.TrustedPublishers = @('Goed', 5)
            $fouten = (Test-SpoorConfig -Config $config).Errors -join ' '
            $fouten | Should -Match 'Analysis.CriticalMinRules \(0\)'
            $fouten | Should -Match "sleutel 'Kritiek' niet"
            $fouten | Should -Match 'TrustedPublishers moet een lijst'
        }
    }
}
