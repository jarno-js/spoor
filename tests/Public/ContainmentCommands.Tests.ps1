BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '..\Helpers\SpoorTestHelpers.ps1')
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1') -Force

    # Zelfde techniek als ClientCommands.Tests.ps1: Get-SpoorEnvironmentCommand gemockt, zodat
    # deze tests enkel de generieke laag (Invoke-/Undo-SpoorContainment, Get-SpoorContainmentStatus)
    # controleren, los van de echte Workgroup-implementatie (die dekt
    # EnableDisableGetIsolation.Tests.ps1 en SpoorWorkgroupIsolationAction.Tests.ps1 al).
    $global:SpoorTestOmgeving = @{
        EnableIsolation    = {
            [CmdletBinding(SupportsShouldProcess)] param([hashtable]$Config, [string[]]$ComputerName, [string]$Reason)
            $global:SpoorTestAanroepen.Add(@{ Operatie = 'EnableIsolation'; Parameters = $PSBoundParameters })
            foreach ($naam in $ComputerName) {
                [PSCustomObject]@{ ComputerName = $naam; Status = 'OK'; Message = 'Geïsoleerd.'; RuleCount = 4; SafetyNetConfirmed = $true }
            }
        }
        DisableIsolation   = {
            [CmdletBinding(SupportsShouldProcess)] param([hashtable]$Config, [string[]]$ComputerName)
            $global:SpoorTestAanroepen.Add(@{ Operatie = 'DisableIsolation'; Parameters = $PSBoundParameters })
            foreach ($naam in $ComputerName) {
                [PSCustomObject]@{ ComputerName = $naam; Status = 'OK'; Message = 'Ongedaan gemaakt.' }
            }
        }
        GetIsolationStatus = {
            [CmdletBinding()] param([hashtable]$Config, [string[]]$ComputerName)
            $global:SpoorTestAanroepen.Add(@{ Operatie = 'GetIsolationStatus'; Parameters = $PSBoundParameters })
            [PSCustomObject]@{ ComputerName = 'PC-01'; IsIsolated = $true; IsolatedAtUtc = '2026-12-01T00:00:00Z'; IsolatedBy = 'BEHEER\jan'; Reason = 'Test'; RuleCount = 4; SafetyTaskPresent = $false; Status = 'OK'; Message = '' }
        }
    }

    # Bouwt '<Output.Path>\Collections\<run>\<PC>\collection.json' na, zodat Get-SpoorLatestRunPath
    # een bestaande run vindt (zie Get-SpoorRunInfo voor het echte formaat).
    function New-SpoorTestRunForCustody {
        param([string]$OutputPath, [string]$ComputerName = 'PC-01', [string]$RunName = '20261201-100000_11111111')
        $map = Join-Path -Path $OutputPath -ChildPath "Collections\$RunName\$ComputerName"
        New-Item -ItemType Directory -Path $map -Force | Out-Null
        [PSCustomObject]@{ ComputerName = $ComputerName; RunId = '11111111-2222-3333-4444-555555555555' } |
            ConvertTo-Json | Set-Content -LiteralPath (Join-Path -Path $map -ChildPath 'collection.json') -Encoding utf8
        return (Join-Path -Path $OutputPath -ChildPath "Collections\$RunName")
    }
}

AfterAll {
    Remove-Variable -Name SpoorTestConfig, SpoorTestAanroepen, SpoorTestOmgeving -Scope Global -ErrorAction SilentlyContinue
    Remove-SpoorTestStub
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Invoke-/Undo-SpoorContainment, Get-SpoorContainmentStatus' {
    BeforeEach {
        $global:SpoorTestConfig = New-SpoorTestConfig -OutputPath (Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString()))
        $global:SpoorTestAanroepen = [System.Collections.Generic.List[hashtable]]::new()
        Mock -ModuleName Spoor -CommandName Get-SpoorConfig -MockWith { $global:SpoorTestConfig }
        Mock -ModuleName Spoor -CommandName Initialize-SpoorLog
        Mock -ModuleName Spoor -CommandName Write-Information
        Mock -ModuleName Spoor -CommandName Write-Warning
        Mock -ModuleName Spoor -CommandName Get-SpoorEnvironmentCommand -MockWith { $global:SpoorTestOmgeving[$Operation] } -ParameterFilter { $Environment -eq 'Workgroup' }
    }

    It 'Invoke-SpoorContainment isoleert, schrijft een registratie en geeft getypeerde objecten terug (Fix 8)' {
        $resultaat = @(Invoke-SpoorContainment -ComputerName 'PC-01' -Isolate -Reason 'Verdachte C2-verbinding' -Confirm:$false)

        $resultaat.Count | Should -Be 1
        $resultaat[0].Status | Should -Be 'OK'
        $resultaat[0].PSObject.TypeNames | Should -Contain 'Spoor.ContainmentResult'
        $global:SpoorTestAanroepen[0].Operatie | Should -Be 'EnableIsolation'
        $global:SpoorTestAanroepen[0].Parameters.Reason | Should -Be 'Verdachte C2-verbinding'

        $registratiePad = Join-Path -Path $global:SpoorTestConfig.Output.Path -ChildPath 'Containment\PC-01.json'
        Test-Path -LiteralPath $registratiePad | Should -Be $true
        $registratie = Get-Content -LiteralPath $registratiePad -Raw | ConvertFrom-Json
        $registratie.ComputerName | Should -Be 'PC-01'
        $registratie.Reason | Should -Be 'Verdachte C2-verbinding'
        $registratie.Status | Should -Be 'OK'
    }

    It 'Invoke-SpoorContainment geeft -WhatIf door aan de omgevingsfunctie (die zelf beslist wat ze doet)' {
        # Invoke-SpoorContainment is zelf een pure doorgeef-functie (zie de
        # SuppressMessageAttribute): de ECHTE ShouldProcess, en dus het "niets wijzigen" van
        # -WhatIf, zit in de omgevingsfunctie (getest in EnableDisableGetIsolation.Tests.ps1).
        # Hier enkel controleren dat -WhatIf effectief doorgegeven wordt.
        Invoke-SpoorContainment -ComputerName 'PC-01' -Isolate -WhatIf
        $global:SpoorTestAanroepen[0].Parameters.WhatIf | Should -Be $true
    }

    It 'voegt een regel toe aan de bewijsketen van de meest recente run, als die bestaat' {
        $runMap = New-SpoorTestRunForCustody -OutputPath $global:SpoorTestConfig.Output.Path
        Invoke-SpoorContainment -ComputerName 'PC-01' -Isolate -Confirm:$false | Out-Null

        $keten = @(Get-Content -LiteralPath (Join-Path -Path $runMap -ChildPath 'custody.jsonl') | ConvertFrom-Json)
        $keten.Count | Should -Be 1
        $keten[0].Action | Should -Be 'Quarantaine'
        $keten[0].Comment | Should -Match 'PC-01'
    }

    It 'slaat de bewijsketen stil over als er geen run van die pc bestaat' {
        { Invoke-SpoorContainment -ComputerName 'PC-01' -Isolate -Confirm:$false } | Should -Not -Throw
    }

    It 'Undo-SpoorContainment maakt de isolatie ongedaan en verwijdert de registratie' {
        Invoke-SpoorContainment -ComputerName 'PC-01' -Isolate -Confirm:$false | Out-Null
        $registratiePad = Join-Path -Path $global:SpoorTestConfig.Output.Path -ChildPath 'Containment\PC-01.json'
        Test-Path -LiteralPath $registratiePad | Should -Be $true

        $resultaat = @(Undo-SpoorContainment -ComputerName 'PC-01' -Confirm:$false)
        $resultaat[0].Status | Should -Be 'OK'
        $resultaat[0].PSObject.TypeNames | Should -Contain 'Spoor.ContainmentResult'
        $global:SpoorTestAanroepen[1].Operatie | Should -Be 'DisableIsolation'
        Test-Path -LiteralPath $registratiePad | Should -Be $false
    }

    It 'Get-SpoorContainmentStatus leest enkel, zonder iets te wijzigen' {
        $resultaat = @(Get-SpoorContainmentStatus -ComputerName 'PC-01')
        $resultaat[0].IsIsolated | Should -Be $true
        $resultaat[0].PSObject.TypeNames | Should -Contain 'Spoor.ContainmentStatusResult'
        $global:SpoorTestAanroepen.Operatie | Should -Be 'GetIsolationStatus'
    }

    It 'laat een fout bij één pc de andere niet blokkeren' {
        Mock -ModuleName Spoor -CommandName Get-SpoorEnvironmentCommand -ParameterFilter { $Environment -eq 'Workgroup' -and $Operation -eq 'EnableIsolation' } -MockWith {
            {
                [CmdletBinding(SupportsShouldProcess)] param([hashtable]$Config, [string[]]$ComputerName, [string]$Reason)
                [PSCustomObject]@{ ComputerName = 'PC-01'; Status = 'Fout'; Message = 'niet bereikbaar'; RuleCount = 0; SafetyNetConfirmed = $false }
                [PSCustomObject]@{ ComputerName = 'PC-02'; Status = 'OK'; Message = 'Geïsoleerd.'; RuleCount = 4; SafetyNetConfirmed = $true }
            }
        }
        $resultaat = @(Invoke-SpoorContainment -ComputerName 'PC-01', 'PC-02' -Isolate -Confirm:$false)
        ($resultaat | Where-Object ComputerName -EQ 'PC-01').Status | Should -Be 'Fout'
        ($resultaat | Where-Object ComputerName -EQ 'PC-02').Status | Should -Be 'OK'
    }

    It 'zet IsolatedAtUtc enkel bij Status OK in de registratie, niet bij een mislukte isolatie (opruimen na mislukte isolatie)' {
        # PC-01 is nooit echt geïsoleerd geweest (Status 'Fout'): de registratie mag daar dus
        # GEEN IsolatedAtUtc tonen, anders lijkt het alsof deze pc nog steeds geïsoleerd is
        # (zie Get-SpoorTimeline, die dezelfde registratie leest voor de tijdlijn).
        Mock -ModuleName Spoor -CommandName Get-SpoorEnvironmentCommand -ParameterFilter { $Environment -eq 'Workgroup' -and $Operation -eq 'EnableIsolation' } -MockWith {
            {
                [CmdletBinding(SupportsShouldProcess)] param([hashtable]$Config, [string[]]$ComputerName, [string]$Reason)
                [PSCustomObject]@{ ComputerName = 'PC-01'; Status = 'Fout'; Message = 'niet bereikbaar'; RuleCount = 0; SafetyNetConfirmed = $false }
                [PSCustomObject]@{ ComputerName = 'PC-02'; Status = 'OK'; Message = 'Geïsoleerd.'; RuleCount = 4; SafetyNetConfirmed = $true }
            }
        }
        Invoke-SpoorContainment -ComputerName 'PC-01', 'PC-02' -Isolate -Confirm:$false | Out-Null

        $registratieFout = Get-Content -LiteralPath (Join-Path -Path $global:SpoorTestConfig.Output.Path -ChildPath 'Containment\PC-01.json') -Raw | ConvertFrom-Json
        $registratieOk = Get-Content -LiteralPath (Join-Path -Path $global:SpoorTestConfig.Output.Path -ChildPath 'Containment\PC-02.json') -Raw | ConvertFrom-Json

        $registratieFout.IsolatedAtUtc | Should -BeNullOrEmpty
        $registratieOk.IsolatedAtUtc | Should -Not -BeNullOrEmpty
    }
}
