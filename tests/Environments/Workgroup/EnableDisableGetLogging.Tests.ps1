BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '..\..\Helpers\SpoorTestHelpers.ps1')
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\..\src\Spoor\Spoor.psm1') -Force

    # Een leeg PSSession-object zonder verbinding: genoeg voor een gemockte Invoke-Command, en
    # het TYPE klopt (nodig: -Session is [PSSession[]], een gewone string/tekst daar doorgeven
    # geeft een ArgumentTransformationException al voor de mock-body draait). Zie ook
    # Invoke-SpoorCollectorRun.Tests.ps1, waar dezelfde truc gebruikt wordt.
    $script:NepSessie = [System.Runtime.CompilerServices.RuntimeHelpers]::GetUninitializedObject([System.Management.Automation.Runspaces.PSSession])
}

AfterAll {
    Remove-Variable -Name AuditState, LASTEXITCODE -Scope Global -ErrorAction SilentlyContinue
    Remove-SpoorTestStub
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Enable-/Disable-/Get-SpoorWorkgroupLogging' {
    BeforeEach {
        $script:Config = New-SpoorTestConfig -OutputPath (Join-Path -Path $TestDrive -ChildPath 'Output')

        # auditpol/wevtutil/registerinstellingen: dezelfde gemockte "systeemstaat" als
        # SpoorWorkgroupLoggingAction.Tests.ps1, want hier draait exact diezelfde tekst (als
        # scriptblock), enkel aangeroepen via Enable-/Disable-/Get-SpoorWorkgroupLogging.
        $global:AuditState = @{ '{0CCE9215-69AE-11D9-BED3-505054503030}' = @{ Success = $false; Failure = $false } }
        Mock -ModuleName Spoor -CommandName auditpol -MockWith {
            $commandLine = $args -join ' '
            if ($commandLine -match '/get /subcategory:([^ ]+) /r') {
                $guid = $Matches[1]
                $staat = $global:AuditState[$guid]
                if (-not $staat) { $staat = @{ Success = $false; Failure = $false } }
                $inclusie = 'No Auditing'
                if ($staat.Success -and $staat.Failure) { $inclusie = 'Success and Failure' } elseif ($staat.Success) { $inclusie = 'Success' }
                $global:LASTEXITCODE = 0
                'Machine Name,Policy Target,Subcategory,Subcategory GUID,Inclusion Setting,Exclusion Setting'
                "PC01,System,Test,$guid,$inclusie,"
            } elseif ($commandLine -match '/set /subcategory:([^ ]+) /success:(\w+) /failure:(\w+)') {
                $global:AuditState[$Matches[1]] = @{ Success = ($Matches[2] -eq 'enable'); Failure = ($Matches[3] -eq 'enable') }
                $global:LASTEXITCODE = 0
            } elseif ($commandLine -match '^/backup|^/restore') {
                $global:LASTEXITCODE = 0
            } else {
                $global:LASTEXITCODE = 0
                'Machine Name,Policy Target,Subcategory,Subcategory GUID,Inclusion Setting,Exclusion Setting'
            }
        }
        Mock -ModuleName Spoor -CommandName wevtutil -MockWith {
            $commandLine = $args -join ' '
            if ($commandLine -match '^gl Security') {
                $global:LASTEXITCODE = 0
                'maxSize: 20971520'
            } else {
                $global:LASTEXITCODE = 0
            }
        }
        Mock -ModuleName Spoor -CommandName Get-ItemProperty -MockWith { $null }
        Mock -ModuleName Spoor -CommandName New-ItemProperty
        Mock -ModuleName Spoor -CommandName Remove-ItemProperty
        Mock -ModuleName Spoor -CommandName New-Item
        Mock -ModuleName Spoor -CommandName Remove-Item
        Mock -ModuleName Spoor -CommandName Test-Path -MockWith { $false }
    }

    Context '-Local' {
        It 'Enable-SpoorWorkgroupLogging wijzigt niets met -WhatIf' {
            $resultaat = InModuleScope -ModuleName Spoor -Parameters @{ Config = $script:Config } {
                param($Config)
                Enable-SpoorWorkgroupLogging -Config $Config -Local -WhatIf
            }
            $resultaat.Status | Should -Be 'Overgeslagen'
            Should -Invoke -ModuleName Spoor -CommandName auditpol -Times 0
        }

        It 'Enable-SpoorWorkgroupLogging zet de audit-subcategorie effectief aan' {
            InModuleScope -ModuleName Spoor -Parameters @{ Config = $script:Config } {
                param($Config)
                Enable-SpoorWorkgroupLogging -Config $Config -Local -Confirm:$false
            } | Out-Null
            $global:AuditState['{0CCE9215-69AE-11D9-BED3-505054503030}'].Success | Should -Be $true
        }

        It 'Get-SpoorWorkgroupLoggingStatus leest enkel, zonder iets te wijzigen' {
            $resultaat = InModuleScope -ModuleName Spoor -Parameters @{ Config = $script:Config } {
                param($Config)
                Get-SpoorWorkgroupLoggingStatus -Config $Config -Local
            }
            $resultaat.Status | Should -Be 'Afwijkend'
            Should -Invoke -ModuleName Spoor -CommandName auditpol -ParameterFilter { ($args -join ' ') -match '/set' } -Times 0
        }

        It 'Disable-SpoorWorkgroupLogging meldt Status Fout als Enable hier nooit gedraaid heeft' {
            # Enable-/Disable-SpoorWorkgroupLogging vangen een fout per pc zelf op (zie
            # try/catch/finally): ze gooien niet door, maar geven Status 'Fout' terug, zodat
            # andere pc's niet geblokkeerd worden (zie de -ComputerName-tests hieronder).
            $resultaat = InModuleScope -ModuleName Spoor -Parameters @{ Config = $script:Config } {
                param($Config)
                Disable-SpoorWorkgroupLogging -Config $Config -Local -Confirm:$false
            }
            $resultaat.Status | Should -Be 'Fout'
            $resultaat.Message | Should -Match 'nooit.*uitgevoerd'
        }
    }

    Context '-ComputerName (sessie)' {
        BeforeEach {
            Mock -ModuleName Spoor -CommandName New-SpoorWorkgroupSession -MockWith {
                param($Config, $ComputerName)
                if ($ComputerName -eq 'PC-01') {
                    throw 'PC-01 is niet bereikbaar'
                }
                $script:NepSessie
            }
            # Geeft rechtstreeks een kant-en-klaar antwoord terug, ZONDER de meegegeven
            # scriptblock (de echte actietekst) uit te voeren: dat zou hier, binnen de
            # mock-body van Invoke-Command zelf, niet meer betrouwbaar door de auditpol/
            # wevtutil-mocks hierboven onderschept worden, met het risico dat de ECHTE
            # auditpol.exe/wevtutil.exe op deze laptop draait. Dat mag nooit (zie Deel 8,
            # Part F): deze test gaat enkel over de orkestratie (welke pc lukt/faalt), niet
            # over wat de actiescript-tekst precies doet (dat dekt
            # SpoorWorkgroupLoggingAction.Tests.ps1 al, rechtstreeks, zonder Invoke-Command).
            Mock -ModuleName Spoor -CommandName Invoke-Command -MockWith {
                [PSCustomObject]@{ ComputerName = $env:COMPUTERNAME; Items = @() }
            }
            Mock -ModuleName Spoor -CommandName Remove-PSSession
        }

        It 'laat de ene pc de andere niet blokkeren' {
            $resultaten = @(InModuleScope -ModuleName Spoor -Parameters @{ Config = $script:Config } {
                    param($Config)
                    Enable-SpoorWorkgroupLogging -Config $Config -Confirm:$false
                })

            $resultaten.Count | Should -Be 2
            ($resultaten | Where-Object ComputerName -EQ 'PC-01').Status | Should -Be 'Fout'
            ($resultaten | Where-Object ComputerName -EQ 'PC-01').Message | Should -Match 'niet bereikbaar'
            ($resultaten | Where-Object ComputerName -EQ 'PC-02').Status | Should -Be 'OK'
        }

        It 'beperkt zich tot -ComputerName als dat opgegeven is' {
            $resultaat = InModuleScope -ModuleName Spoor -Parameters @{ Config = $script:Config } {
                param($Config)
                Get-SpoorWorkgroupLoggingStatus -Config $Config -ComputerName 'PC-02'
            }
            @($resultaat).ComputerName | Should -Be 'PC-02'
        }
    }
}
