BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '..\..\Helpers\SpoorTestHelpers.ps1')
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\..\src\Spoor\Spoor.psm1') -Force

    # Zelfde truc als Invoke-SpoorCollectorRun.Tests.ps1/EnableDisableGetLogging.Tests.ps1: een
    # leeg PSSession-object, enkel om het TYPE te laten kloppen voor de gemockte Invoke-Command.
    $script:NepSessie = [System.Runtime.CompilerServices.RuntimeHelpers]::GetUninitializedObject([System.Management.Automation.Runspaces.PSSession])
}

AfterAll {
    Remove-SpoorTestStub
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Enable-/Disable-/Get-SpoorWorkgroupIsolation' {
    BeforeEach {
        $script:Config = New-SpoorTestConfig -OutputPath (Join-Path -Path $TestDrive -ChildPath 'Output')
        $script:Config.ManagementHost = @{ IPAddress = '192.168.0.210' }
        Mock -ModuleName Spoor -CommandName Remove-PSSession
    }

    Context 'Enable-SpoorWorkgroupIsolation: het veiligheidsnet' {
        It 'bevestigt (Confirm) als een NIEUWE sessie na de wijziging lukt' {
            $script:Aanroepen = [System.Collections.Generic.List[hashtable]]::new()
            Mock -ModuleName Spoor -CommandName New-SpoorWorkgroupSession -MockWith { $script:NepSessie }
            Mock -ModuleName Spoor -CommandName Invoke-Command -MockWith {
                param($Session, $ScriptBlock, $ArgumentList)
                $script:Aanroepen.Add(@{ Actie = $ArgumentList[0] })
                if ($ArgumentList[0] -eq 'Enable') {
                    [PSCustomObject]@{ ComputerName = 'PC-01'; RuleCount = 4 }
                }
            }

            $resultaat = InModuleScope -ModuleName Spoor -Parameters @{ Config = $script:Config } {
                param($Config)
                Enable-SpoorWorkgroupIsolation -Config $Config -ComputerName 'PC-01' -Reason 'Test' -Confirm:$false
            }

            $resultaat.Status | Should -Be 'OK'
            $resultaat.RuleCount | Should -Be 4
            $resultaat.SafetyNetConfirmed | Should -Be $true
            $script:Aanroepen.Actie -join ',' | Should -Be 'Enable,Confirm'
            Should -Invoke -ModuleName Spoor -CommandName New-SpoorWorkgroupSession -Times 2 -Exactly
        }

        It 'meldt "automatisch teruggedraaid" als de NIEUWE sessie na de wijziging mislukt' {
            $script:EersteSessieGebruikt = $false
            Mock -ModuleName Spoor -CommandName New-SpoorWorkgroupSession -MockWith {
                if (-not $script:EersteSessieGebruikt) {
                    $script:EersteSessieGebruikt = $true
                    return $script:NepSessie
                }
                throw 'PC-01 is niet bereikbaar (misschien net de verkeerde regels)'
            }
            Mock -ModuleName Spoor -CommandName Invoke-Command -MockWith {
                [PSCustomObject]@{ ComputerName = 'PC-01'; RuleCount = 4 }
            }

            $resultaat = InModuleScope -ModuleName Spoor -Parameters @{ Config = $script:Config } {
                param($Config)
                Enable-SpoorWorkgroupIsolation -Config $Config -ComputerName 'PC-01' -Reason 'Test' -Confirm:$false
            }

            $resultaat.Status | Should -Be 'Teruggedraaid'
            $resultaat.Message | Should -Match 'automatisch'
            $resultaat.Message | Should -Match '120'
            $resultaat.SafetyNetConfirmed | Should -Be $false
        }

        It 'doet niets met -WhatIf: geen enkele sessie wordt geopend' {
            Mock -ModuleName Spoor -CommandName New-SpoorWorkgroupSession
            Mock -ModuleName Spoor -CommandName Invoke-Command

            $resultaat = InModuleScope -ModuleName Spoor -Parameters @{ Config = $script:Config } {
                param($Config)
                Enable-SpoorWorkgroupIsolation -Config $Config -ComputerName 'PC-01' -WhatIf
            }

            $resultaat.Status | Should -Be 'Overgeslagen'
            Should -Invoke -ModuleName Spoor -CommandName New-SpoorWorkgroupSession -Times 0 -Exactly
        }

        It 'laat een fout bij één pc de andere niet blokkeren' {
            Mock -ModuleName Spoor -CommandName New-SpoorWorkgroupSession -MockWith {
                param($Config, $ComputerName)
                if ($ComputerName -eq 'PC-01') {
                    throw 'PC-01 is niet bereikbaar'
                }
                $script:NepSessie
            }
            Mock -ModuleName Spoor -CommandName Invoke-Command -MockWith {
                [PSCustomObject]@{ ComputerName = 'PC-02'; RuleCount = 4 }
            }

            $resultaten = InModuleScope -ModuleName Spoor -Parameters @{ Config = $script:Config } {
                param($Config)
                @(Enable-SpoorWorkgroupIsolation -Config $Config -ComputerName 'PC-01', 'PC-02' -Confirm:$false)
            }

            ($resultaten | Where-Object ComputerName -EQ 'PC-01').Status | Should -Be 'Fout'
            ($resultaten | Where-Object ComputerName -EQ 'PC-01').Message | Should -Match 'niet bereikbaar'
            ($resultaten | Where-Object ComputerName -EQ 'PC-02').Status | Should -Be 'OK'
        }

        It 'geeft de opgegeven Reason door aan de doel-pc' {
            $script:DoorgegevenReason = $null
            Mock -ModuleName Spoor -CommandName New-SpoorWorkgroupSession -MockWith { $script:NepSessie }
            Mock -ModuleName Spoor -CommandName Invoke-Command -MockWith {
                param($Session, $ScriptBlock, $ArgumentList)
                if ($ArgumentList[0] -eq 'Enable') {
                    $script:DoorgegevenReason = $ArgumentList[6]
                    [PSCustomObject]@{ ComputerName = 'PC-01'; RuleCount = 2 }
                }
            }

            InModuleScope -ModuleName Spoor -Parameters @{ Config = $script:Config } {
                param($Config)
                Enable-SpoorWorkgroupIsolation -Config $Config -ComputerName 'PC-01' -Reason 'Verdachte C2-verbinding' -Confirm:$false
            } | Out-Null

            $script:DoorgegevenReason | Should -Be 'Verdachte C2-verbinding'
        }
    }

    Context 'Disable-SpoorWorkgroupIsolation' {
        It 'roept Action Disable aan via de sessie, en niet met -WhatIf' {
            Mock -ModuleName Spoor -CommandName New-SpoorWorkgroupSession -MockWith { $script:NepSessie }
            Mock -ModuleName Spoor -CommandName Invoke-Command -MockWith {
                [PSCustomObject]@{ ComputerName = 'PC-01' }
            }

            $overgeslagen = InModuleScope -ModuleName Spoor -Parameters @{ Config = $script:Config } {
                param($Config)
                Disable-SpoorWorkgroupIsolation -Config $Config -ComputerName 'PC-01' -WhatIf
            }
            $overgeslagen.Status | Should -Be 'Overgeslagen'
            Should -Invoke -ModuleName Spoor -CommandName New-SpoorWorkgroupSession -Times 0 -Exactly

            $resultaat = InModuleScope -ModuleName Spoor -Parameters @{ Config = $script:Config } {
                param($Config)
                Disable-SpoorWorkgroupIsolation -Config $Config -ComputerName 'PC-01' -Confirm:$false
            }
            $resultaat.Status | Should -Be 'OK'
            Should -Invoke -ModuleName Spoor -CommandName Invoke-Command -ParameterFilter { $ArgumentList[0] -eq 'Disable' } -Times 1 -Exactly
        }

        It 'laat een fout bij één pc de andere niet blokkeren' {
            Mock -ModuleName Spoor -CommandName New-SpoorWorkgroupSession -MockWith {
                param($Config, $ComputerName)
                if ($ComputerName -eq 'PC-01') { throw 'niet bereikbaar' }
                $script:NepSessie
            }
            Mock -ModuleName Spoor -CommandName Invoke-Command -MockWith { [PSCustomObject]@{ ComputerName = 'PC-02' } }

            $resultaten = InModuleScope -ModuleName Spoor -Parameters @{ Config = $script:Config } {
                param($Config)
                @(Disable-SpoorWorkgroupIsolation -Config $Config -ComputerName 'PC-01', 'PC-02' -Confirm:$false)
            }
            ($resultaten | Where-Object ComputerName -EQ 'PC-01').Status | Should -Be 'Fout'
            ($resultaten | Where-Object ComputerName -EQ 'PC-02').Status | Should -Be 'OK'
        }
    }

    Context 'Get-SpoorWorkgroupIsolationStatus' {
        It 'leest de status via de sessie, zonder iets te wijzigen' {
            Mock -ModuleName Spoor -CommandName New-SpoorWorkgroupSession -MockWith { $script:NepSessie }
            Mock -ModuleName Spoor -CommandName Invoke-Command -MockWith {
                [PSCustomObject]@{ IsIsolated = $true; IsolatedAtUtc = '2026-12-01T00:00:00Z'; IsolatedBy = 'BEHEER\jan'; Reason = 'Test'; RuleCount = 4; SafetyTaskPresent = $false }
            }

            $resultaat = InModuleScope -ModuleName Spoor -Parameters @{ Config = $script:Config } {
                param($Config)
                Get-SpoorWorkgroupIsolationStatus -Config $Config -ComputerName 'PC-01'
            }

            $resultaat.Status | Should -Be 'OK'
            $resultaat.IsIsolated | Should -Be $true
            $resultaat.Message | Should -Match 'jan'
        }

        It 'meldt een niet-bereikbare pc als Fout, en blokkeert de andere niet' {
            Mock -ModuleName Spoor -CommandName New-SpoorWorkgroupSession -MockWith {
                param($Config, $ComputerName)
                if ($ComputerName -eq 'PC-01') { throw 'niet bereikbaar' }
                $script:NepSessie
            }
            Mock -ModuleName Spoor -CommandName Invoke-Command -MockWith {
                [PSCustomObject]@{ IsIsolated = $false; IsolatedAtUtc = $null; IsolatedBy = $null; Reason = $null; RuleCount = 0; SafetyTaskPresent = $false }
            }

            $resultaten = InModuleScope -ModuleName Spoor -Parameters @{ Config = $script:Config } {
                param($Config)
                @(Get-SpoorWorkgroupIsolationStatus -Config $Config -ComputerName 'PC-01', 'PC-02')
            }
            ($resultaten | Where-Object ComputerName -EQ 'PC-01').Status | Should -Be 'Fout'
            ($resultaten | Where-Object ComputerName -EQ 'PC-02').Status | Should -Be 'OK'
            ($resultaten | Where-Object ComputerName -EQ 'PC-02').IsIsolated | Should -Be $false
        }

        It 'gebruikt standaard alle pc''s uit de configuratie zonder -ComputerName' {
            Mock -ModuleName Spoor -CommandName New-SpoorWorkgroupSession -MockWith { $script:NepSessie }
            Mock -ModuleName Spoor -CommandName Invoke-Command -MockWith { [PSCustomObject]@{ IsIsolated = $false; IsolatedAtUtc = $null; IsolatedBy = $null; Reason = $null; RuleCount = 0; SafetyTaskPresent = $false } }

            $resultaten = InModuleScope -ModuleName Spoor -Parameters @{ Config = $script:Config } {
                param($Config)
                @(Get-SpoorWorkgroupIsolationStatus -Config $Config)
            }
            $resultaten.ComputerName -join ',' | Should -Be 'PC-01,PC-02'
        }
    }
}
