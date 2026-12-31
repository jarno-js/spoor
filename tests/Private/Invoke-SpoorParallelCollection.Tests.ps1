BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '..\Helpers\SpoorTestHelpers.ps1')
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1') -Force

    function Invoke-ParallelTest {
        param([hashtable]$Config, [string[]]$ComputerName, [int]$ThrottleLimit = 4)
        $collector = @([PSCustomObject]@{ Id = 'C1'; Name = 'Test' })
        InModuleScope -ModuleName Spoor -Parameters @{ C = $Config; CN = $ComputerName; Col = $collector; P = $TestDrive; T = $ThrottleLimit } {
            param($C, $CN, $Col, $P, $T)
            Invoke-SpoorParallelCollection -Config $C -ComputerName $CN -Collector $Col -Path $P -RunId 'run-1' -ThrottleLimit $T
        }
    }

    function New-NepResultaat {
        param([string]$Naam, [string]$Status = 'OK', [int]$DelayMs = 100)
        [PSCustomObject]@{ ComputerName = $Naam; CollectorId = 'C1'; Collector = 'Test'; Status = $Status; ItemCount = 1; DurationMs = $DelayMs; Message = '' }
    }
}

AfterAll {
    Remove-Variable -Name SpoorTestConfig, SpoorTestPerPc, SpoorTestGetCredentialsAanroepen, SpoorTestGebeurtenissen -Scope Global -ErrorAction SilentlyContinue
    Remove-SpoorTestStub
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Invoke-SpoorParallelCollection' {
    BeforeEach {
        $global:SpoorTestConfig = New-SpoorTestConfig -OutputPath (Join-Path -Path $TestDrive -ChildPath 'Output')
        $global:SpoorTestGetCredentialsAanroepen = [System.Collections.Generic.List[string[]]]::new()

        Mock -ModuleName Spoor -CommandName Get-SpoorEnvironmentCommand -MockWith {
            {
                [CmdletBinding()] param([hashtable]$Config, [string[]]$ComputerName)
                # Een eigen lijst (geen $global:...Add rechtstreeks): dit draait in de
                # hoofdthread (GetCredentials wordt nooit vanuit een thread aangeroepen), dus
                # gewoon dezelfde $global:-lijst als de rest van de test.
                $global:SpoorTestGetCredentialsAanroepen.Add(@($ComputerName))
                foreach ($naam in $ComputerName) {
                    [PSCustomObject]@{ ComputerName = $naam; Credential = $null; Status = 'OK'; Message = '' }
                }
            }
        } -ParameterFilter { $Operation -eq 'GetCredentials' }

        # Elke "pc" is in werkelijkheid een ECHTE (snelle) Start-ThreadJob: dat test de
        # throttle-/polling-/Receive-Job-logica van Invoke-SpoorParallelCollection zelf
        # oprecht, zonder de module opnieuw te moeten importeren in een nieuwe runspace (dat
        # zou de -ModuleName Spoor-mocks hier onbereikbaar maken, zie
        # Invoke-SpoorCollection.Tests.ps1 voor dezelfde afweging).
        $script:EchteStartThreadJob = Get-Command -Name Start-ThreadJob -Module Microsoft.PowerShell.ThreadJob
        $global:SpoorTestGebeurtenissen = [System.Collections.Concurrent.ConcurrentQueue[object]]::new()
        Mock -ModuleName Spoor -CommandName Start-ThreadJob -MockWith {
            $pcNaam = $ArgumentList[2]
            $gedrag = $global:SpoorTestPerPc[$pcNaam]
            & $script:EchteStartThreadJob -ScriptBlock {
                param($Gebeurtenissen, $Naam, $Gedrag)
                $Gebeurtenissen.Enqueue([PSCustomObject]@{ Naam = $Naam; Type = 'Start'; Tijd = [datetime]::UtcNow })
                Start-Sleep -Milliseconds $Gedrag.DelayMs
                $Gebeurtenissen.Enqueue([PSCustomObject]@{ Naam = $Naam; Type = 'Eind'; Tijd = [datetime]::UtcNow })
                if ($Gedrag.Gooien) {
                    throw $Gedrag.Gooien
                }
                if ($Gedrag.NietStoppendeFout) {
                    # Zoals Write-SpoorLog -Level Error dat ECHT doet (Write-Error -ErrorAction
                    # Continue): niet-stoppend voor de thread zelf, maar wel een echte
                    # ErrorRecord in haar foutstroom, naast het gewone resultaat.
                    Write-Error -Message $Gedrag.NietStoppendeFout -ErrorAction Continue
                }
                $Gedrag.Resultaat
            } -ArgumentList $global:SpoorTestGebeurtenissen, $pcNaam, $gedrag
        }
    }

    It 'geeft de resultaten van alle pc''s terug' {
        $global:SpoorTestPerPc = @{
            'PC-01' = @{ DelayMs = 10; Resultaat = (New-NepResultaat 'PC-01') }
            'PC-02' = @{ DelayMs = 10; Resultaat = (New-NepResultaat 'PC-02') }
            'PC-03' = @{ DelayMs = 10; Resultaat = (New-NepResultaat 'PC-03') }
        }
        $resultaten = @(Invoke-ParallelTest -Config $global:SpoorTestConfig -ComputerName 'PC-01', 'PC-02', 'PC-03')
        $resultaten.Count | Should -Be 3
        $resultaten.ComputerName | Sort-Object | Should -Be @('PC-01', 'PC-02', 'PC-03')
    }

    It 'haalt de credentials van alle pc''s in ÉÉN keer op, in de hoofdthread' {
        $global:SpoorTestPerPc = @{
            'PC-01' = @{ DelayMs = 10; Resultaat = (New-NepResultaat 'PC-01') }
            'PC-02' = @{ DelayMs = 10; Resultaat = (New-NepResultaat 'PC-02') }
        }
        Invoke-ParallelTest -Config $global:SpoorTestConfig -ComputerName 'PC-01', 'PC-02' | Out-Null

        $global:SpoorTestGetCredentialsAanroepen.Count | Should -Be 1
        $global:SpoorTestGetCredentialsAanroepen[0] | Sort-Object | Should -Be @('PC-01', 'PC-02')
    }

    It 'laat een mislukte of trage pc de andere niet blokkeren' {
        $global:SpoorTestPerPc = @{
            'PC-01' = @{ DelayMs = 10; Gooien = 'PC-01 onbereikbaar' }
            'PC-02' = @{ DelayMs = 10; Resultaat = (New-NepResultaat 'PC-02') }
        }
        $resultaten = @(Invoke-ParallelTest -Config $global:SpoorTestConfig -ComputerName 'PC-01', 'PC-02')

        $resultaten.Count | Should -Be 2
        ($resultaten | Where-Object ComputerName -EQ 'PC-01').Status | Should -Be 'Fout'
        ($resultaten | Where-Object ComputerName -EQ 'PC-01').Message | Should -Match 'PC-01 onbereikbaar'
        ($resultaten | Where-Object ComputerName -EQ 'PC-02').Status | Should -Be 'OK'
    }

    It 'geeft de resultaten altijd terug gesorteerd op pc-naam, niet op wie het eerst klaar is' {
        # PC-C is het snelst, PC-A het traagst: zonder expliciet sorteren zou de volgorde dus
        # C, B, A zijn.
        $global:SpoorTestPerPc = @{
            'PC-A' = @{ DelayMs = 300; Resultaat = (New-NepResultaat 'PC-A') }
            'PC-B' = @{ DelayMs = 150; Resultaat = (New-NepResultaat 'PC-B') }
            'PC-C' = @{ DelayMs = 10; Resultaat = (New-NepResultaat 'PC-C') }
        }
        $resultaten = @(Invoke-ParallelTest -Config $global:SpoorTestConfig -ComputerName 'PC-A', 'PC-B', 'PC-C')
        $resultaten.ComputerName | Should -Be @('PC-A', 'PC-B', 'PC-C')
    }

    It 'gooit geldige resultaten niet weg als de thread daarnaast ook nog een niet-stoppende fout had (VM-eindtest, deel 12)' {
        # Zoals Write-SpoorLog -Level Error dat intern zou kunnen doen: een niet-stoppende
        # Write-Error ERGENS in de thread mag de al verzamelde, geldige resultaten van die pc
        # niet laten verdwijnen (zie de WHY bij Receive-Job -ErrorAction Continue in
        # Invoke-SpoorParallelCollection.ps1). Met de oude code (Receive-Job -ErrorAction Stop)
        # verdween PC-01's geldige resultaat hier volledig, vervangen door een lege "onverwacht
        # mislukt"-regel.
        $global:SpoorTestPerPc = @{
            'PC-01' = @{ DelayMs = 10; NietStoppendeFout = 'een losse, niet-stoppende foutmelding'; Resultaat = (New-NepResultaat 'PC-01') }
            'PC-02' = @{ DelayMs = 10; Resultaat = (New-NepResultaat 'PC-02') }
        }
        $resultaten = @(Invoke-ParallelTest -Config $global:SpoorTestConfig -ComputerName 'PC-01', 'PC-02')

        $resultaten.Count | Should -Be 2
        ($resultaten | Where-Object ComputerName -EQ 'PC-01').Status | Should -Be 'OK'
        ($resultaten | Where-Object ComputerName -EQ 'PC-01').CollectorId | Should -Be 'C1'
        ($resultaten | Where-Object ComputerName -EQ 'PC-02').Status | Should -Be 'OK'
    }

    It 'respecteert de ThrottleLimit: niet alle pc''s lopen tegelijk' {
        # 4 pc's van 400 ms, ThrottleLimit 2: dat moet ongeveer 2 "rondes" duren (~800 ms),
        # duidelijk meer dan 1 ronde (alles tegelijk, ~400 ms) en duidelijk minder dan 4
        # rondes (volledig na elkaar, ~1600 ms). Ruime marges tegen een trage CI-machine.
        $global:SpoorTestPerPc = @{}
        foreach ($naam in 'PC-01', 'PC-02', 'PC-03', 'PC-04') {
            $global:SpoorTestPerPc[$naam] = @{ DelayMs = 400; Resultaat = (New-NepResultaat $naam) }
        }
        $horloge = [System.Diagnostics.Stopwatch]::StartNew()
        Invoke-ParallelTest -Config $global:SpoorTestConfig -ComputerName 'PC-01', 'PC-02', 'PC-03', 'PC-04' -ThrottleLimit 2 | Out-Null
        $horloge.Stop()

        # Ruime marges: de polling-lus (elke 300 ms) voegt overhead toe boven op de twee
        # "rondes" van 400 ms. De echte, strikte controle is maxGelijktijdig hieronder.
        $horloge.ElapsedMilliseconds | Should -BeGreaterThan 700
        $horloge.ElapsedMilliseconds | Should -BeLessThan 2400

        # Ook rechtstreeks aan de Start/Eind-tijden af te lezen: op geen enkel moment meer dan
        # 2 pc's tegelijk "aan het lopen".
        $gebeurtenissen = @($global:SpoorTestGebeurtenissen.ToArray() | Sort-Object Tijd)
        $gelijktijdig = 0
        $maxGelijktijdig = 0
        foreach ($gebeurtenis in $gebeurtenissen) {
            if ($gebeurtenis.Type -eq 'Start') { $gelijktijdig++ } else { $gelijktijdig-- }
            if ($gelijktijdig -gt $maxGelijktijdig) { $maxGelijktijdig = $gelijktijdig }
        }
        $maxGelijktijdig | Should -BeLessOrEqual 2
    }
}

Describe 'Invoke-SpoorParallelCollection: private functie zichtbaar in de echte thread (regressietest)' {
    # Bewust GEEN mocks op Start-ThreadJob of Invoke-SpoorComputerCollection hier (in
    # tegenstelling tot de Describe hierboven): dat zou precies de bug verbergen die de
    # VM-eindtest blootlegde. Deze test start een ECHTE thread job, met de echte Import-Module
    # in die nieuwe runspace, en roept de echte Invoke-SpoorComputerCollection aan via hetzelfde
    # werkscript-patroon als de productiecode (zie Invoke-SpoorParallelCollection.ps1).
    #
    # Met de oude (foute) code geeft de thread "CommandNotFoundException: The term
    # 'Invoke-SpoorComputerCollection' is not recognized..." (een private functie is enkel
    # zichtbaar in de sessiestatus van de module zelf, nooit in de globale scope van de
    # thread die ze importeert). Met de gefixte code (aanroep via het moduleobject, in de
    # module-scope) vindt de thread de functie wél, en faalt ze pas DAARNA, op het eigenlijke
    # verzamelen: een niet-geregistreerde computernaam laat New-SpoorWorkgroupSession snel en
    # LOKAAL falen (enkel een bestand dat niet bestaat, geen netwerkverkeer, geen WinRM-timeout
    # nodig), zodat deze test toch snel blijft.
    It 'laat een ECHTE thread job Invoke-SpoorComputerCollection vinden en uitvoeren, in plaats van "term not recognized"' {
        $config = @{ Environment = 'Workgroup'; Output = @{ Path = $TestDrive } }
        $resultaat = InModuleScope -ModuleName Spoor -Parameters @{ Config = $config; Pad = $TestDrive } {
            param($Config, $Pad)
            Invoke-SpoorParallelCollection -Config $Config -ComputerName 'PC-ONBESTAAND' -Collector @([PSCustomObject]@{ Id = 'C1'; Name = 'Test' }) -Path $Pad -RunId 'regressie-1' -ThrottleLimit 1
        }

        $resultaat | Should -Not -BeNullOrEmpty
        $resultaat.ComputerName | Should -Be 'PC-ONBESTAAND'
        $resultaat.Status | Should -Be 'Fout'
        # De kern van de regressietest: GEEN "term ... is not recognized" (de oude bug), wel de
        # eigen, verwachte foutmelding van New-SpoorWorkgroupSession.
        $resultaat.Message | Should -Not -Match 'is not recognized'
        $resultaat.Message | Should -Match 'niet geregistreerd'
    }
}
