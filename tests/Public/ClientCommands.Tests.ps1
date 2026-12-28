BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '..\Helpers\SpoorTestHelpers.ps1')
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1') -Force

    # De publieke functies voeren de omgevingsfunctie uit via het CommandInfo-object van
    # Get-SpoorEnvironmentCommand. Zo'n aanroep gaat voorbij aan Pester-mocks, dus mocken we
    # Get-SpoorEnvironmentCommand zelf en geven we per operatie een nepfunctie terug die
    # noteert hoe ze aangeroepen werd. Dat elke operatie bij de juiste functie hoort, staat
    # in Get-SpoorEnvironmentCommand.Tests.ps1.
    $global:SpoorTestOmgeving = @{
        InitializeVault = {
            [CmdletBinding(SupportsShouldProcess)] param([hashtable]$Config)
            $global:SpoorTestAanroepen.Add(@{ Operatie = 'InitializeVault'; Parameters = $PSBoundParameters })
            'Spoor'
        }
        Register        = {
            [CmdletBinding(SupportsShouldProcess)] param([hashtable]$Config, [string]$RegistrationPath, [string[]]$ComputerName, [switch]$KeepCredentialFile)
            $global:SpoorTestAanroepen.Add(@{ Operatie = 'Register'; Parameters = $PSBoundParameters })
            [PSCustomObject]@{ ComputerName = 'PC-01'; Status = 'Geregistreerd'; Message = '' }
            [PSCustomObject]@{ ComputerName = 'PC-02'; Status = 'Fout'; Message = 'x' }
        }
        Unregister      = {
            [CmdletBinding(SupportsShouldProcess)] param([hashtable]$Config, [string]$ComputerName)
            $global:SpoorTestAanroepen.Add(@{ Operatie = 'Unregister'; Parameters = $PSBoundParameters })
        }
        NewSession      = {
            [CmdletBinding()] param([hashtable]$Config, [string[]]$ComputerName)
            $global:SpoorTestAanroepen.Add(@{ Operatie = 'NewSession'; Parameters = $PSBoundParameters })
            'sessie'
        }
        TestConnection  = {
            [CmdletBinding()] param([hashtable]$Config, [string[]]$ComputerName)
            $global:SpoorTestAanroepen.Add(@{ Operatie = 'TestConnection'; Parameters = $PSBoundParameters })
            [PSCustomObject]@{ ComputerName = 'PC-01'; PortOpen = $true; SessionOk = $true; IsAdmin = $true; Status = 'OK'; Message = '' }
        }
    }
}

AfterAll {
    Remove-Variable -Name SpoorTestConfig, SpoorTestAanroepen, SpoorTestOmgeving -Scope Global -ErrorAction SilentlyContinue
    Remove-SpoorTestStub
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Publieke functies voor registratie en verbinding' {
    BeforeEach {
        $global:SpoorTestConfig = New-SpoorTestConfig -OutputPath (Join-Path -Path $TestDrive -ChildPath 'Output')
        $global:SpoorTestAanroepen = [System.Collections.Generic.List[hashtable]]::new()
        Mock -ModuleName Spoor -CommandName Get-SpoorConfig -MockWith { $global:SpoorTestConfig }
        Mock -ModuleName Spoor -CommandName Initialize-SpoorLog
        Mock -ModuleName Spoor -CommandName Write-Information
        Mock -ModuleName Spoor -CommandName Get-SpoorEnvironmentCommand -MockWith { $global:SpoorTestOmgeving[$Operation] } -ParameterFilter { $Environment -eq 'Workgroup' }
    }

    It 'Register-SpoorClient maakt de kluis klaar, registreert en test enkel de geregistreerde pc''s' {
        $resultaat = @(Register-SpoorClient -RegistrationPath 'E:\Registrations' -KeepCredentialFile -Confirm:$false)

        $global:SpoorTestAanroepen.Operatie -join ',' | Should -Be 'InitializeVault,Register,TestConnection'
        $global:SpoorTestAanroepen[1].Parameters.RegistrationPath | Should -Be 'E:\Registrations'
        $global:SpoorTestAanroepen[1].Parameters.KeepCredentialFile | Should -Be $true
        $global:SpoorTestAanroepen[2].Parameters.ComputerName -join ',' | Should -Be 'PC-01'

        $resultaat.Count | Should -Be 2
        $resultaat[0].Status | Should -Be 'Geregistreerd'
        $resultaat[0].PSObject.TypeNames | Should -Contain 'Spoor.RegistrationResult'
        Should -Invoke -ModuleName Spoor -CommandName Initialize-SpoorLog -ParameterFilter { $Level -eq 'Debug' -and $Path -like '*Logs' }
    }

    It 'Register-SpoorClient test de verbinding niet met -SkipConnectionTest' {
        Register-SpoorClient -RegistrationPath 'E:\Registrations' -ComputerName 'PC-01' -SkipConnectionTest -Confirm:$false | Out-Null
        $global:SpoorTestAanroepen.Operatie -join ',' | Should -Be 'InitializeVault,Register'
        $global:SpoorTestAanroepen[1].Parameters.ComputerName | Should -Be 'PC-01'
    }

    It 'Register-SpoorClient doet niets met -WhatIf' {
        Register-SpoorClient -RegistrationPath 'E:\Registrations' -WhatIf
        $global:SpoorTestAanroepen.Count | Should -Be 0
    }

    It 'Unregister-SpoorClient roept de omgevingsfunctie aan, maar niet met -WhatIf' {
        Unregister-SpoorClient -ComputerName 'PC-01' -WhatIf
        $global:SpoorTestAanroepen.Count | Should -Be 0
        Unregister-SpoorClient -ComputerName 'PC-01' -Confirm:$false
        $global:SpoorTestAanroepen.Operatie | Should -Be 'Unregister'
        $global:SpoorTestAanroepen[0].Parameters.ComputerName | Should -Be 'PC-01'
    }

    It 'New-SpoorSession geeft de sessies van de omgeving terug' {
        New-SpoorSession -ComputerName 'PC-01', 'PC-02' | Should -Be 'sessie'
        $global:SpoorTestAanroepen.Operatie | Should -Be 'NewSession'
        $global:SpoorTestAanroepen[0].Parameters.ComputerName.Count | Should -Be 2
    }

    It 'Test-SpoorConnection geeft getypeerde objecten terug, zonder zelf iets te tonen (Fix 8)' {
        $resultaat = Test-SpoorConnection
        $resultaat.Status | Should -Be 'OK'
        $resultaat.PSObject.TypeNames | Should -Contain 'Spoor.ConnectionResult'
        $global:SpoorTestAanroepen.Operatie | Should -Be 'TestConnection'
        # Zonder -ComputerName beslist de omgeving zelf: alle pc's uit de configuratie
        $global:SpoorTestAanroepen[0].Parameters.ContainsKey('ComputerName') | Should -Be $false
        # Geen dubbele weergave: de functie schrijft zelf niets meer naar het scherm, de
        # tabelweergave komt van Spoor.Format.ps1xml zodra het resultaat getoond wordt
        Should -Invoke -ModuleName Spoor -CommandName Write-Information -Times 0
    }
}
