BeforeAll {
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1') -Force

    function New-NepCollector {
        param([string]$Naam, [hashtable]$Extra = @{})
        $basis = @{
            Id = 'C1'; Name = $Naam; DisplayName = $Naam; Description = ''; Order = 10; RequiresAdmin = $false
            Version = '1.0.0'; DefaultOptions = @{}; Path = ''; ReportProperties = @(); ReportMaxRows = 50
            RequiredTools = @(); OptionalTools = @(); SkipToolsWhen = @{}
            BaselineKeyProperty = $null; BaselineCompareProperties = @(); BaselineSourceProperty = $null
            TimeoutSeconds = $null
            ScriptBlock = [scriptblock]::Create('param([hashtable]$Options) 1')
        }
        foreach ($sleutel in $Extra.Keys) { $basis[$sleutel] = $Extra[$sleutel] }
        [PSCustomObject]$basis
    }

    function Invoke-Verzamelen {
        param([hashtable]$Config, [PSCustomObject[]]$Collector)
        InModuleScope -ModuleName Spoor -Parameters @{ Config = $Config; Collector = $Collector; Pad = $script:Pad } {
            param($Config, $Collector, $Pad)
            Invoke-SpoorComputerCollection -Config $Config -ComputerName 'PC-01' -Collector $Collector -Path $Pad -RunId 'run-1' -Local
        }
    }
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Invoke-SpoorComputerCollection: maximale duur per collector (Fix 4)' {
    BeforeEach {
        $script:Pad = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString())
        Mock -ModuleName Spoor -CommandName Write-SpoorLog
        Mock -ModuleName Spoor -CommandName Write-Progress
        Mock -ModuleName Spoor -CommandName Invoke-SpoorCollectorRun -MockWith {
            [PSCustomObject]@{ CollectorId = $Collector.Id; CollectorName = $Collector.Name; ComputerName = $ComputerName; StartedAt = ''; EndedAt = ''; DurationMs = 0; Status = 'OK'; Message = ''; ItemCount = 0; ToolsUsed = @(); Data = @() }
        }
    }

    It 'gebruikt 600 s als noch de collector, noch de configuratie iets opgeeft' {
        Invoke-Verzamelen -Config @{} -Collector @(New-NepCollector -Naam 'Alfa') | Out-Null
        Should -Invoke -ModuleName Spoor -CommandName Invoke-SpoorCollectorRun -Times 1 -Exactly -ParameterFilter { $MaxDurationSeconds -eq 600 }
    }

    It 'gebruikt Connection.OperationTimeoutSeconds uit de configuratie als de collector niets opgeeft' {
        Invoke-Verzamelen -Config @{ Connection = @{ OperationTimeoutSeconds = 900 } } -Collector @(New-NepCollector -Naam 'Alfa') | Out-Null
        Should -Invoke -ModuleName Spoor -CommandName Invoke-SpoorCollectorRun -Times 1 -Exactly -ParameterFilter { $MaxDurationSeconds -eq 900 }
    }

    It 'laat TimeoutSeconds van de collector voorgaan op Connection.OperationTimeoutSeconds' {
        Invoke-Verzamelen -Config @{ Connection = @{ OperationTimeoutSeconds = 900 } } -Collector @(New-NepCollector -Naam 'Alfa' -Extra @{ TimeoutSeconds = 120 }) | Out-Null
        Should -Invoke -ModuleName Spoor -CommandName Invoke-SpoorCollectorRun -Times 1 -Exactly -ParameterFilter { $MaxDurationSeconds -eq 120 }
    }

    It 'bepaalt de maximale duur per collector apart' {
        $collectors = @(
            (New-NepCollector -Naam 'Alfa' -Extra @{ Id = 'C1'; TimeoutSeconds = 60 })
            (New-NepCollector -Naam 'Beta' -Extra @{ Id = 'C2' })
        )
        Invoke-Verzamelen -Config @{ Connection = @{ OperationTimeoutSeconds = 900 } } -Collector $collectors | Out-Null
        Should -Invoke -ModuleName Spoor -CommandName Invoke-SpoorCollectorRun -Times 1 -Exactly -ParameterFilter { $Collector.Name -eq 'Alfa' -and $MaxDurationSeconds -eq 60 }
        Should -Invoke -ModuleName Spoor -CommandName Invoke-SpoorCollectorRun -Times 1 -Exactly -ParameterFilter { $Collector.Name -eq 'Beta' -and $MaxDurationSeconds -eq 900 }
    }
}

Describe 'Invoke-SpoorComputerCollection: een crashende collector mag de andere niet meeslepen (VM-eindtest, deel 12)' {
    # BEWUST Invoke-SpoorCollectorRun hier NIET mocken (in tegenstelling tot hierboven): dit
    # moet de ECHTE foutafhandeling van Invoke-SpoorCollectorRun EN van Invoke-SpoorComputerCollection
    # samen bewijzen, met een ECHTE Set-StrictMode-fout (zoals Get-MemberViaAdsi's '.Properties'-
    # adapterfout, zie Collectors/Accounts.Tests.ps1), niet enkel een gemockte envelop.
    BeforeEach {
        $script:Pad = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString())
        Mock -ModuleName Spoor -CommandName Write-SpoorLog
        Mock -ModuleName Spoor -CommandName Write-Progress
    }

    It 'geeft enkel de crashende collector Status Fout; de andere blijven OK' {
        $collectors = @(
            (New-NepCollector -Naam 'Processes' -Extra @{ Id = 'C1'; ScriptBlock = [scriptblock]::Create('param([hashtable]$Options) [PSCustomObject]@{ RecordType = "Process" }') })
            (New-NepCollector -Naam 'Accounts' -Extra @{
                    Id          = 'C3'
                    ScriptBlock = [scriptblock]::Create(@'
param([hashtable]$Options)
Set-StrictMode -Version Latest
$lid = [PSCustomObject]@{ Bestaat = $true }
# Precies de fout uit de VM-eindtest: een eigenschap die niet bestaat, onder StrictMode.
$null = $lid.NietBestaandeEigenschap
'@)
                })
            (New-NepCollector -Naam 'System' -Extra @{ Id = 'C6'; ScriptBlock = [scriptblock]::Create('param([hashtable]$Options) [PSCustomObject]@{ RecordType = "System" }') })
        )

        $resultaten = Invoke-Verzamelen -Config @{} -Collector $collectors

        ($resultaten | Where-Object Collector -EQ 'Processes').Status | Should -Be 'OK'
        ($resultaten | Where-Object Collector -EQ 'Accounts').Status | Should -Be 'Fout'
        ($resultaten | Where-Object Collector -EQ 'Accounts').Message | Should -Match 'NietBestaandeEigenschap'
        ($resultaten | Where-Object Collector -EQ 'System').Status | Should -Be 'OK'

        # Geen aparte "hele pc mislukt"-regel (die krijgt ComputerName maar GEEN CollectorId,
        # zie Invoke-SpoorComputerCollection): deze pc is 'Onvolledig', niet 'Fout'.
        @($resultaten | Where-Object { $null -eq $_.CollectorId }).Count | Should -Be 0

        $collectionJson = Get-Content -LiteralPath (Join-Path -Path $script:Pad -ChildPath 'PC-01\collection.json') -Raw | ConvertFrom-Json
        $collectionJson.Status | Should -Be 'Onvolledig'
        ($collectionJson.Collectors | Where-Object Collector -EQ 'Processes').Status | Should -Be 'OK'
        ($collectionJson.Collectors | Where-Object Collector -EQ 'Accounts').Status | Should -Be 'Fout'
        ($collectionJson.Collectors | Where-Object Collector -EQ 'System').Status | Should -Be 'OK'
    }
}
