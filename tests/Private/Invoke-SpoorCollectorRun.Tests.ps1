BeforeAll {
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1') -Force

    function New-NepCollector {
        param([string]$Script, [bool]$RequiresAdmin = $false)
        [PSCustomObject]@{
            Id = 'C99'; Name = 'Nep'; RequiresAdmin = $RequiresAdmin; RequiredTools = @(); OptionalTools = @(); SkipToolsWhen = @{}
            ScriptBlock = [scriptblock]::Create("[CmdletBinding()] param([hashtable]`$Options) $Script")
        }
    }

    function Invoke-Run {
        param([hashtable]$Parameters)
        InModuleScope -ModuleName Spoor -Parameters @{ P = $Parameters } { param($P) Invoke-SpoorCollectorRun -ComputerName 'PC-01' @P }
    }

    # Een leeg PSSession-object zonder verbinding: genoeg voor een gemockte Invoke-Command
    $script:NepSessie = [System.Runtime.CompilerServices.RuntimeHelpers]::GetUninitializedObject([System.Management.Automation.Runspaces.PSSession])
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Invoke-SpoorCollectorRun' {
    It 'geeft lokaal een volledige envelop terug en geeft de opties door' {
        $envelop = Invoke-Run @{ Collector = (New-NepCollector '[PSCustomObject]@{ Waarde = $Options.A }; [PSCustomObject]@{ Waarde = 2 }'); Options = @{ A = 42 }; Local = $true }
        $envelop.PSObject.Properties.Name -join ',' | Should -Be 'CollectorId,CollectorName,ComputerName,StartedAt,EndedAt,DurationMs,Status,Message,ItemCount,ToolsUsed,Data,Metadata'
        $envelop.Metadata.Count | Should -Be 0
        $envelop.Status | Should -Be 'OK'
        $envelop.ComputerName | Should -Be 'PC-01'
        $envelop.ItemCount | Should -Be 2
        $envelop.Data[0].Waarde | Should -Be 42
        $envelop.StartedAt | Should -Match '^\d{4}-\d{2}-\d{2}T.*Z$'
    }

    It 'houdt Data een lijst bij 0 en bij 1 object, zodat de JSON altijd dezelfde vorm heeft' {
        (Invoke-Run @{ Collector = (New-NepCollector '[PSCustomObject]@{ A = 1 }'); Local = $true } | ConvertTo-Json -Depth 8 -Compress) | Should -Match '"Data":\[\{"A":1\}\]'
        (Invoke-Run @{ Collector = (New-NepCollector ''); Local = $true } | ConvertTo-Json -Depth 8 -Compress) | Should -Match '"Data":\[\]'
    }

    It 'haalt een item met PSTypeName Spoor.CollectorMetadata uit Data en voegt het samen in Metadata' {
        $envelop = Invoke-Run @{ Collector = (New-NepCollector '[PSCustomObject]@{ A = 1 }; [PSCustomObject]@{ PSTypeName = "Spoor.CollectorMetadata"; AanvullingCount = 3 }'); Local = $true }
        $envelop.ItemCount | Should -Be 1
        $envelop.Data.A | Should -Be 1
        $envelop.Metadata.AanvullingCount | Should -Be 3
    }

    It 'vangt een crash op, maar bewaart wat al verzameld was' {
        $envelop = Invoke-Run @{ Collector = (New-NepCollector '[PSCustomObject]@{ A = 1 }; throw "boem"'); Local = $true }
        $envelop.Status | Should -Be 'Fout'
        $envelop.Message | Should -Match 'boem'
        $envelop.ItemCount | Should -Be 1
    }

    It 'geeft Fout bij een niet-stoppende fout, en telt de fouten' {
        $envelop = Invoke-Run @{ Collector = (New-NepCollector 'Write-Error "een"; Write-Error "twee"; [PSCustomObject]@{ A = 1 }'); Local = $true }
        $envelop.Status | Should -Be 'Fout'
        $envelop.Message | Should -Match '^een.*nog 1 andere'
        $envelop.ItemCount | Should -Be 1
    }

    It 'slaat een collector die admin vereist lokaal over zonder adminrechten' {
        Mock -ModuleName Spoor -CommandName Test-SpoorAdministrator -MockWith { $false }
        $envelop = Invoke-Run @{ Collector = (New-NepCollector 'throw "mag niet draaien"' $true); Local = $true }
        $envelop.Status | Should -Be 'Overgeslagen'
        $envelop.Message | Should -Match 'adminrechten'
        $envelop.ItemCount | Should -Be 0
    }

    It 'voert een collector die admin vereist wel uit met adminrechten' {
        Mock -ModuleName Spoor -CommandName Test-SpoorAdministrator -MockWith { $true }
        (Invoke-Run @{ Collector = (New-NepCollector '[PSCustomObject]@{ A = 1 }' $true); Local = $true }).Status | Should -Be 'OK'
    }

    It 'stuurt het scriptblock en de opties via de sessie, en verwijdert de remoting-eigenschappen' {
        # -AsJob: de echte Invoke-Command geeft een Job terug; Receive-Job/Stop-Job/Remove-Job
        # werken enkel op een ECHTE job, dus de mock maakt er hier zelf een (Start-ThreadJob: sneller dan Start-Job, en voldoende echt voor Receive-Job/Stop-Job/Remove-Job).
        Mock -ModuleName Spoor -CommandName Invoke-Command -MockWith {
            Start-ThreadJob -ScriptBlock {
                [PSCustomObject]@{ Waarde = 1; PSComputerName = 'PC-01'; RunspaceId = [guid]::Empty; PSShowComputerName = $true }
            }
        }
        $collector = New-NepCollector '1'
        $envelop = Invoke-Run @{ Collector = $collector; Options = @{ A = 42 }; Session = $script:NepSessie }
        $envelop.Status | Should -Be 'OK'
        $envelop.Data[0].PSObject.Properties.Name | Should -Be 'Waarde'
        Should -Invoke -ModuleName Spoor -CommandName Invoke-Command -Times 1 -Exactly -ParameterFilter {
            "$ScriptBlock" -eq "$($collector.ScriptBlock)" -and $ArgumentList[0].A -eq 42
        }
    }

    It 'geeft Fout als de verbinding wegvalt' {
        Mock -ModuleName Spoor -CommandName Invoke-Command -MockWith { throw 'verbinding verbroken' }
        $envelop = Invoke-Run @{ Collector = (New-NepCollector '1'); Session = $script:NepSessie }
        $envelop.Status | Should -Be 'Fout'
        $envelop.Message | Should -Match 'verbinding verbroken'
    }

    It 'breekt een REMOTE collector af die de maximale duur overschrijdt, maar bewaart wat al verzameld was' {
        # OperationTimeout van de sessie breekt een trage collector niet af (idle-timeout, zie
        # Fix 4); Invoke-SpoorCollectorRun moet dat zelf doen via -AsJob en Stop-Job.
        Mock -ModuleName Spoor -CommandName Invoke-Command -MockWith {
            Start-ThreadJob -ScriptBlock {
                [PSCustomObject]@{ Waarde = 1 }
                Start-Sleep -Seconds 30
                [PSCustomObject]@{ Waarde = 'nooit bereikt' }
            }
        }
        $envelop = Invoke-Run @{ Collector = (New-NepCollector '1'); Session = $script:NepSessie; MaxDurationSeconds = 1 }
        $envelop.Status | Should -Be 'Fout'
        $envelop.Message | Should -Match 'maximale duur van 1 s'
        $envelop.Data.Count | Should -Be 1
        $envelop.Data[0].Waarde | Should -Be 1
    }

    It 'voert een snelle REMOTE collector gewoon uit binnen de maximale duur' {
        Mock -ModuleName Spoor -CommandName Invoke-Command -MockWith {
            Start-ThreadJob -ScriptBlock { [PSCustomObject]@{ Waarde = 1 } }
        }
        $envelop = Invoke-Run @{ Collector = (New-NepCollector '1'); Session = $script:NepSessie; MaxDurationSeconds = 30 }
        $envelop.Status | Should -Be 'OK'
        $envelop.Data[0].Waarde | Should -Be 1
    }
}

Describe 'Get-SpoorClockOffset' {
    It 'geeft <Verwacht> als de doel-pc <Tijd> aangeeft' -ForEach @(
        @{ Tijd = '2026-12-16T10:01:30.0000000Z'; Verwacht = 90 }
        @{ Tijd = '2026-12-16T09:59:00.0000000Z'; Verwacht = -60 }
        @{ Tijd = '2026-12-16T11:00:00.0000000+01:00'; Verwacht = 0 }
    ) {
        $envelop = [PSCustomObject]@{ EndedAt = '2026-12-16T10:00:00.0000000Z'; Data = @([PSCustomObject]@{ CurrentTimeUtc = $Tijd }) }
        InModuleScope -ModuleName Spoor -Parameters @{ E = $envelop } { param($E) Get-SpoorClockOffset -Envelope $E } | Should -Be $Verwacht
    }

    It 'geeft niets terug als geen enkel object de tijd bevat' {
        $envelop = [PSCustomObject]@{ EndedAt = '2026-12-16T10:00:00.0000000Z'; Data = @([PSCustomObject]@{ A = 1 }) }
        InModuleScope -ModuleName Spoor -Parameters @{ E = $envelop } { param($E) Get-SpoorClockOffset -Envelope $E } | Should -BeNullOrEmpty
    }
}
