BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '..\Helpers\SpoorTestHelpers.ps1')
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1') -Force

    # Zelfde opzet als ClientCommands.Tests.ps1: de publieke functies lossen hun
    # omgevingsfunctie op via Get-SpoorEnvironmentCommand (een CommandInfo), dus die mocken we
    # en geven per operatie een nepfunctie terug die noteert hoe ze aangeroepen werd.
    $global:SpoorTestOmgeving = @{
        EnableLogging    = {
            [CmdletBinding(SupportsShouldProcess)] param([hashtable]$Config, [string[]]$ComputerName, [switch]$Local)
            $global:SpoorTestAanroepen.Add(@{ Operatie = 'EnableLogging'; Parameters = $PSBoundParameters })
            [PSCustomObject]@{ ComputerName = 'PC-01'; Items = @(); Status = 'OK'; Message = '1 instelling(en) gewijzigd.' }
        }
        DisableLogging   = {
            [CmdletBinding(SupportsShouldProcess)] param([hashtable]$Config, [string[]]$ComputerName, [switch]$Local)
            $global:SpoorTestAanroepen.Add(@{ Operatie = 'DisableLogging'; Parameters = $PSBoundParameters })
            [PSCustomObject]@{ ComputerName = 'PC-01'; Items = @(); Status = 'OK'; Message = '' }
        }
        GetLoggingStatus = {
            [CmdletBinding()] param([hashtable]$Config, [string[]]$ComputerName, [switch]$Local)
            $global:SpoorTestAanroepen.Add(@{ Operatie = 'GetLoggingStatus'; Parameters = $PSBoundParameters })
            [PSCustomObject]@{ ComputerName = 'PC-01'; Items = @(); Status = 'OK'; Message = '' }
        }
    }
}

AfterAll {
    Remove-Variable -Name SpoorTestConfig, SpoorTestAanroepen, SpoorTestOmgeving -Scope Global -ErrorAction SilentlyContinue
    Remove-SpoorTestStub
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Publieke functies voor logging' {
    BeforeEach {
        $global:SpoorTestConfig = New-SpoorTestConfig -OutputPath (Join-Path -Path $TestDrive -ChildPath 'Output')
        $global:SpoorTestAanroepen = [System.Collections.Generic.List[hashtable]]::new()
        Mock -ModuleName Spoor -CommandName Get-SpoorConfig -MockWith { $global:SpoorTestConfig }
        Mock -ModuleName Spoor -CommandName Initialize-SpoorLog
        Mock -ModuleName Spoor -CommandName Get-SpoorEnvironmentCommand -MockWith { $global:SpoorTestOmgeving[$Operation] } -ParameterFilter { $Environment -eq 'Workgroup' }
    }

    It 'Enable-SpoorLogging geeft getypeerde objecten terug (Fix 8) en roept de omgevingsfunctie aan' {
        $resultaat = Enable-SpoorLogging -Confirm:$false
        $global:SpoorTestAanroepen.Operatie | Should -Be 'EnableLogging'
        $resultaat.Status | Should -Be 'OK'
        $resultaat.PSObject.TypeNames | Should -Contain 'Spoor.LoggingResult'
    }

    It 'Enable-SpoorLogging -Local geeft -Local door, niet -ComputerName' {
        Enable-SpoorLogging -Local -Confirm:$false | Out-Null
        $global:SpoorTestAanroepen[0].Parameters.Local | Should -Be $true
        $global:SpoorTestAanroepen[0].Parameters.ContainsKey('ComputerName') | Should -Be $false
    }

    It 'Enable-SpoorLogging geeft -ComputerName door als dat opgegeven is' {
        Enable-SpoorLogging -ComputerName 'PC-02' -Confirm:$false | Out-Null
        $global:SpoorTestAanroepen[0].Parameters.ComputerName | Should -Be 'PC-02'
    }

    It 'Enable-SpoorLogging geeft -WhatIf enkel door als het expliciet opgegeven is' {
        Enable-SpoorLogging -Local -WhatIf | Out-Null
        $global:SpoorTestAanroepen[0].Parameters.ContainsKey('WhatIf') | Should -Be $true

        $global:SpoorTestAanroepen.Clear()
        Enable-SpoorLogging -Local -Confirm:$false | Out-Null
        $global:SpoorTestAanroepen[0].Parameters.ContainsKey('WhatIf') | Should -Be $false
    }

    It 'Disable-SpoorLogging geeft getypeerde objecten terug en roept de omgevingsfunctie aan' {
        $resultaat = Disable-SpoorLogging -Local -Confirm:$false
        $global:SpoorTestAanroepen.Operatie | Should -Be 'DisableLogging'
        $resultaat.PSObject.TypeNames | Should -Contain 'Spoor.LoggingResult'
    }

    It 'Get-SpoorLoggingStatus is puur lezend: geen -WhatIf/-Confirm om door te geven' {
        $resultaat = Get-SpoorLoggingStatus -Local
        $global:SpoorTestAanroepen.Operatie | Should -Be 'GetLoggingStatus'
        $resultaat.PSObject.TypeNames | Should -Contain 'Spoor.LoggingStatusResult'
    }
}
