BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '..\Helpers\SpoorTestHelpers.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '..\Helpers\SpoorRunHelpers.ps1')
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1') -Force

    function New-Item2 {
        param([string]$Sleutel, [string]$Hash = 'H1', [string]$Tijd = 'T1', [string]$Bron = 'A', [string[]]$Groepen = @('x', 'y'))
        [PSCustomObject]@{ Key = $Sleutel; Naam = "Naam-$Sleutel"; Hash = $Hash; Tijd = $Tijd; Bron = $Bron; Groepen = $Groepen }
    }

    # Een verzegelde run met een baselinecollector (Alfa) en een gewone (Beta)
    function New-Run {
        param($Items, [string]$Status = 'OK', [string]$Pc = 'PC-01', [switch]$NietVerzegelen)
        $run = Join-Path -Path $script:Uitvoer -ChildPath "Collections\$([guid]::NewGuid())"
        $script:RunItems = $Items
        $script:RunStatus = $Status
        New-SpoorTestComputer -Run $run -Naam $Pc -Collectors {
            param($Map)
            New-SpoorTestEnvelope -Map $Map -Id 'C2' -Naam 'Alfa' -Data $script:RunItems -Status $script:RunStatus
            New-SpoorTestEnvelope -Map $Map -Id 'C1' -Naam 'Beta' -Data @([PSCustomObject]@{ Key = [guid]::NewGuid() })
        }
        if (-not $NietVerzegelen) { New-SpoorEvidencePackage -Path $run | Out-Null }
        $run
    }
}

AfterAll {
    Remove-Variable -Name SpoorTestConfig -Scope Global -ErrorAction SilentlyContinue
    Remove-SpoorTestStub
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Baseline' {
    BeforeEach {
        $script:Uitvoer = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString())
        $global:SpoorTestConfig = New-SpoorTestConfig -OutputPath $script:Uitvoer
        Mock -ModuleName Spoor -CommandName Get-SpoorConfig -MockWith { $global:SpoorTestConfig }
        Mock -ModuleName Spoor -CommandName Write-Information
        Mock -ModuleName Spoor -CommandName Write-Warning
        Mock -ModuleName Spoor -CommandName Get-SpoorCollector -MockWith {
            [PSCustomObject]@{ Id = 'C2'; Name = 'Alfa'; BaselineKeyProperty = 'Key'; BaselineCompareProperties = @('Hash', 'Groepen'); BaselineSourceProperty = 'Bron'; ReportProperties = @('Naam', 'Hash') }
            [PSCustomObject]@{ Id = 'C1'; Name = 'Beta'; BaselineKeyProperty = $null; BaselineCompareProperties = @(); BaselineSourceProperty = $null; ReportProperties = @() }
        }
        $script:Toen = New-Run -Items @((New-Item2 'a'), (New-Item2 'b'), (New-Item2 'c'))
        $script:Bestand = Join-Path -Path $script:Uitvoer -ChildPath 'Baselines\PC-01.json'
    }

    Context 'Set-SpoorBaseline' {
        It 'bewaart een verwijzing met de hash van het manifest, en enkel de baselinecollectors' {
            $resultaat = Set-SpoorBaseline -RunPath $script:Toen
            $json = Get-Content -LiteralPath $script:Bestand -Raw | ConvertFrom-Json
            $json.RunPath | Should -Be $script:Toen
            $json.RunId | Should -Be '11111111-2222-3333-4444-555555555555'
            $json.Collectors | Should -Be 'Alfa'
            $json.ManifestSha256 | Should -Be (Get-FileHash -LiteralPath "$script:Toen\manifest.json").Hash
            $resultaat.ComputerName | Should -Be 'PC-01'
        }

        It 'weigert een run die niet intact is' {
            $doel = "$script:Toen\PC-01\C2-Alfa.json"
            Set-ItemProperty -LiteralPath $doel -Name IsReadOnly -Value $false
            'x' | Add-Content -LiteralPath $doel
            { Set-SpoorBaseline -RunPath $script:Toen } | Should -Throw -ExpectedMessage '*geen baseline worden*C2-Alfa*'
            Test-Path -LiteralPath $script:Bestand | Should -Be $false
        }

        It 'weigert een run zonder geslaagde baselinecollector, en een pc die niet in de run zit' {
            { Set-SpoorBaseline -RunPath (New-Run -Items @() -Status 'Fout') } | Should -Throw -ExpectedMessage '*geen enkele geslaagde*'
            { Set-SpoorBaseline -RunPath $script:Toen -ComputerName 'PC-99' } | Should -Throw -ExpectedMessage '*zit niet in de run*'
        }

        It 'logt de oude baseline bij het vervangen, en schrijft niets met -WhatIf' {
            Set-SpoorBaseline -RunPath $script:Toen | Out-Null
            $oud = Get-Content -LiteralPath $script:Bestand -Raw
            $nieuw = New-Run -Items @(New-Item2 'z')
            Set-SpoorBaseline -RunPath $nieuw -WhatIf
            Get-Content -LiteralPath $script:Bestand -Raw | Should -Be $oud

            Set-SpoorBaseline -RunPath $nieuw -Confirm:$false | Out-Null
            (Get-Content -LiteralPath $script:Bestand -Raw | ConvertFrom-Json).RunPath | Should -Be $nieuw
            Should -Invoke -ModuleName Spoor -CommandName Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -match 'vervangen' -and $Message -match [regex]::Escape((Split-Path -Path $script:Toen -Leaf)) }
        }

        It 'vereist bevestiging (ConfirmImpact High)' {
            $attribuut = (Get-Command -Name Set-SpoorBaseline).ScriptBlock.Attributes | Where-Object { $_ -is [System.Management.Automation.CmdletBindingAttribute] }
            $attribuut.ConfirmImpact | Should -Be 'High'
        }
    }

    Context 'New-SpoorBaseline' {
        BeforeEach {
            Mock -ModuleName Spoor -CommandName Set-SpoorBaseline
        }

        It 'verzamelt enkel met baselinecollectors en stelt enkel voor geslaagde pcs een baseline in' {
            Mock -ModuleName Spoor -CommandName Invoke-SpoorCollection -MockWith {
                [PSCustomObject]@{ Path = 'X:\run'; ManifestSha256 = 'ABC'; Results = @(
                        [PSCustomObject]@{ ComputerName = 'PC-01'; Status = 'OK' }
                        [PSCustomObject]@{ ComputerName = 'PC-02'; Status = 'OK' }
                        [PSCustomObject]@{ ComputerName = 'PC-02'; Status = 'Fout' }) }
            }
            New-SpoorBaseline
            Should -Invoke -ModuleName Spoor -CommandName Invoke-SpoorCollection -Times 1 -Exactly -ParameterFilter { "$Collector" -eq 'Alfa' -and $NoBaselineCompare }
            Should -Invoke -ModuleName Spoor -CommandName Set-SpoorBaseline -Times 1 -Exactly
            Should -Invoke -ModuleName Spoor -CommandName Set-SpoorBaseline -Times 1 -Exactly -ParameterFilter { $ComputerName -eq 'PC-01' -and $RunPath -eq 'X:\run' }
        }

        It 'stopt als de run niet verzegeld is, en verzamelt niets met -WhatIf' {
            Mock -ModuleName Spoor -CommandName Invoke-SpoorCollection -MockWith { [PSCustomObject]@{ Path = 'X:\run'; ManifestSha256 = $null; Results = @() } }
            New-SpoorBaseline -Local -WhatIf
            Should -Invoke -ModuleName Spoor -CommandName Invoke-SpoorCollection -Times 0
            { New-SpoorBaseline -Local } | Should -Throw -ExpectedMessage '*niet verzegeld*'
        }
    }

    Context 'Compare-SpoorBaseline' {
        BeforeEach {
            Set-SpoorBaseline -RunPath $script:Toen | Out-Null
        }

        It 'vindt Nieuw, Gewijzigd en Verdwenen, met Nieuw eerst' {
            $nu = New-Run -Items @((New-Item2 'a'), (New-Item2 'b' -Hash 'H2'), (New-Item2 'd'))
            $verschillen = @(Compare-SpoorBaseline -RunPath $nu)
            ($verschillen | ForEach-Object { "$($_.ChangeType):$($_.Key)" }) -join ',' | Should -Be 'Nieuw:d,Gewijzigd:b,Verdwenen:c'

            $verschillen[0].ComputerName | Should -Be 'PC-01'
            $verschillen[0].CollectorId | Should -Be 'C2'
            $verschillen[0].CollectorName | Should -Be 'Alfa'
            $verschillen[0].Summary | Should -Be 'Naam-d | H1'
            $verschillen[0].Before | Should -BeNullOrEmpty
            $verschillen[0].After.Naam | Should -Be 'Naam-d'

            $verschillen[1].Changes.Count | Should -Be 1
            $verschillen[1].Changes[0].Property | Should -Be 'Hash'
            $verschillen[1].Changes[0].Before | Should -Be 'H1'
            $verschillen[1].Changes[0].After | Should -Be 'H2'
            $verschillen[2].After | Should -BeNullOrEmpty
        }

        It 'negeert eigenschappen die niet vergeleken worden, en de volgorde van lijsten' {
            $nu = New-Run -Items @((New-Item2 'c' -Tijd 'T9'), (New-Item2 'b' -Groepen 'y', 'x'), (New-Item2 'a'))
            @(Compare-SpoorBaseline -RunPath $nu).Count | Should -Be 0
        }

        It 'ziet een tweede item met dezelfde sleutel' {
            $nu = New-Run -Items @((New-Item2 'a' -Hash 'KWAAD'), (New-Item2 'a'), (New-Item2 'b'), (New-Item2 'c'))
            $verschillen = @(Compare-SpoorBaseline -RunPath $nu)
            $verschillen.Count | Should -Be 1
            $verschillen[0].ChangeType | Should -Be 'Nieuw'
            $verschillen[0].After.Hash | Should -Be 'KWAAD'
        }

        It 'weigert een gewijzigde baseline, ook als het manifest mee vervalst is' {
            # De aanvaller zet zijn item in de baseline en verzegelt die netjes opnieuw
            Get-ChildItem -LiteralPath $script:Toen -Recurse -File | ForEach-Object { $_.IsReadOnly = $false }
            $doel = "$script:Toen\PC-01\C2-Alfa.json"
            (Get-Content -LiteralPath $doel -Raw).Replace('"b"', '"kwaad"') | Set-Content -LiteralPath $doel
            Get-ChildItem -LiteralPath $script:Toen -File | Remove-Item
            Remove-Item -LiteralPath "$script:Toen.zip"
            New-SpoorEvidencePackage -Path $script:Toen | Out-Null

            @(Compare-SpoorBaseline -RunPath (New-Run -Items @(New-Item2 'kwaad'))).Count | Should -Be 0
            Should -Invoke -ModuleName Spoor -CommandName Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -match 'NIET betrouwbaar' }
        }

        It 'weigert een baseline waarvan de run verdwenen is' {
            Remove-Item -LiteralPath $script:Toen -Recurse -Force
            @(Compare-SpoorBaseline -RunPath (New-Run -Items @(New-Item2 'a'))).Count | Should -Be 0
            Should -Invoke -ModuleName Spoor -CommandName Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -match 'NIET betrouwbaar' }
        }

        It 'slaat een pc zonder baseline over zonder fout' {
            { Compare-SpoorBaseline -RunPath (New-Run -Items @(New-Item2 'a') -Pc 'PC-02') -ErrorAction Stop } | Should -Not -Throw
            Should -Invoke -ModuleName Spoor -CommandName Write-Information -ParameterFilter { $MessageData -match 'nog geen baseline voor PC-02' }
        }

        It 'slaat een collector met status Fout over, met een waarschuwing' {
            @(Compare-SpoorBaseline -RunPath (New-Run -Items @(New-Item2 'a') -Status 'Fout')).Count | Should -Be 0
            Should -Invoke -ModuleName Spoor -CommandName Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -match "Alfa is niet.*status 'Fout' in deze run" }
        }

        It 'slaat een collector over die in de baseline mislukt was' {
            # Beide collectors hebben hier een sleutel; Alfa is in de baseline mislukt, Beta gelukt
            Mock -ModuleName Spoor -CommandName Get-SpoorCollector -MockWith {
                foreach ($c in @('C2', 'Alfa'), @('C1', 'Beta')) {
                    [PSCustomObject]@{ Id = $c[0]; Name = $c[1]; BaselineKeyProperty = 'Key'; BaselineCompareProperties = @('Hash'); BaselineSourceProperty = $null; ReportProperties = @() }
                }
            }
            Set-SpoorBaseline -RunPath (New-Run -Items @() -Status 'Fout') -Confirm:$false | Out-Null
            $verschillen = @(Compare-SpoorBaseline -RunPath (New-Run -Items @(New-Item2 'a')))
            $verschillen.CollectorName | Sort-Object -Unique | Should -Be 'Beta'
            Should -Invoke -ModuleName Spoor -CommandName Write-Warning -ParameterFilter { $Message -match "status 'Fout' in de baseline" }
        }

        It 'vergelijkt niet als de items op een andere manier verzameld zijn' {
            @(Compare-SpoorBaseline -RunPath (New-Run -Items @(New-Item2 'a' -Bron 'B'))).Count | Should -Be 0
            Should -Invoke -ModuleName Spoor -CommandName Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -match 'anders verzameld \(baseline: A, nu: B\)' }
        }

        It 'blijft Autoruns-runs onderling vergelijken, ook als de aanvulling (Builtin) toevallig wel of niet meetelt (Fix 5)' {
            # 'Builtin' is bij Autostarts enkel een AANVULLING op Autoruns (de HKCU-hive van
            # andere aangemelde gebruikers, die Autoruns via remoting mist); of die aanvulling
            # effectief items oplevert hangt toevallig af van wie er op dat moment aangemeld
            # was, en mag dus geen 'anders verzameld' veroorzaken zolang 'Autoruns' in beide
            # aanwezig is.
            Set-SpoorBaseline -RunPath (New-Run -Items @(New-Item2 'a' -Bron 'Autoruns')) -Confirm:$false | Out-Null
            $verschillen = @(Compare-SpoorBaseline -RunPath (New-Run -Items @((New-Item2 'a' -Bron 'Autoruns'), (New-Item2 'b' -Bron 'Builtin'))))
            Should -Invoke -ModuleName Spoor -CommandName Write-Warning -Times 0 -ParameterFilter { $Message -match 'anders verzameld' }
            $verschillen.ChangeType | Should -Be 'Nieuw'
            $verschillen.Key | Should -Be 'b'
        }

        It 'geeft een fout voor een pc die niet in de run zit' {
            { Compare-SpoorBaseline -RunPath $script:Toen -ComputerName 'PC-99' } | Should -Throw -ExpectedMessage '*PC-99*'
        }
    }
}
