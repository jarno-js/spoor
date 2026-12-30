BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '..\Helpers\SpoorRunHelpers.ps1')
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1') -Force

    # Een vaste, afgeronde "nu": zo zijn de klokcorrecties exact te vergelijken (geen
    # sub-seconde-afrondingsverschillen bij het heen-en-weer schrijven als ISO 8601).
    function Get-SpoorTestNu {
        $n = [datetime]::UtcNow
        [datetime]::new($n.Year, $n.Month, $n.Day, $n.Hour, $n.Minute, $n.Second, [DateTimeKind]::Utc)
    }

    # Get-SpoorTimeline is een PRIVATE functie: vanuit het testbestand (buiten de module) niet
    # rechtstreeks bij naam op te roepen, vandaar InModuleScope (zie ook andere Private-tests).
    function Invoke-SpoorTestTimeline {
        param([string]$RunPath, [int]$TimelineDays = 7, [switch]$TimelineFindingsOnly)
        InModuleScope -ModuleName Spoor -Parameters @{ RunPath = $RunPath; TimelineDays = $TimelineDays; FindingsOnly = [bool]$TimelineFindingsOnly } {
            param($RunPath, $TimelineDays, $FindingsOnly)
            Get-SpoorTimeline -RunPath $RunPath -TimelineDays $TimelineDays -TimelineFindingsOnly:$FindingsOnly
        }
    }
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SpoorTimeline' {
    BeforeEach {
        Mock -ModuleName Spoor -CommandName Write-SpoorLog
        Mock -ModuleName Spoor -CommandName Get-SpoorCollector -MockWith {
            [PSCustomObject]@{
                Name = 'Alfa'; DisplayName = 'Alfa-bron'
                TimelineProperties = @(
                    @{ Property = 'Tijdstip'; Label = 'Test-gebeurtenis'; SummaryProperty = 'Eerste' }
                )
            }
        }
        # Twee niveaus diep, zoals een echte run (<Output.Path>\Collections\<run>): Get-SpoorTimeline
        # leidt <Output.Path> af als twee mappen boven de run (zie Get-SpoorTimeline.ps1), dus met
        # maar één niveau zou dat BUITEN de (per test unieke) guid-map belanden en tussen tests lekken.
        $script:Run = Join-Path -Path $TestDrive -ChildPath "$([guid]::NewGuid())\20261216-100000_11111111"
        $script:Nu = Get-SpoorTestNu
    }

    It 'corrigeert een POSITIEVE klokafwijking (pc loopt voor op de beheer-pc)' {
        $script:oorspronkelijk = $script:Nu.AddHours(-1)
        New-SpoorTestComputer -Run $script:Run -Naam 'PC-01' -Klok 30 -Collectors {
            param($Map)
            New-SpoorTestEnvelope -Map $Map -Id 'C1' -Naam 'Alfa' -Data @([PSCustomObject]@{ Eerste = 'Item-plus'; Tijdstip = $script:oorspronkelijk.ToString('o') })
        }
        $tijdlijn = Invoke-SpoorTestTimeline -RunPath $script:Run
        $item = $tijdlijn.Items | Where-Object Summary -eq 'Item-plus'
        $item | Should -Not -BeNullOrEmpty
        [datetime]$item.OriginalTime | Should -Be $script:oorspronkelijk
        [datetime]$item.TimeUtc | Should -Be $script:oorspronkelijk.AddSeconds(-30)
    }

    It 'corrigeert een NEGATIEVE klokafwijking (pc loopt achter op de beheer-pc)' {
        $script:oorspronkelijk = $script:Nu.AddHours(-1)
        New-SpoorTestComputer -Run $script:Run -Naam 'PC-01' -Klok -45 -Collectors {
            param($Map)
            New-SpoorTestEnvelope -Map $Map -Id 'C1' -Naam 'Alfa' -Data @([PSCustomObject]@{ Eerste = 'Item-min'; Tijdstip = $script:oorspronkelijk.ToString('o') })
        }
        $tijdlijn = Invoke-SpoorTestTimeline -RunPath $script:Run
        $item = $tijdlijn.Items | Where-Object Summary -eq 'Item-min'
        [datetime]$item.TimeUtc | Should -Be $script:oorspronkelijk.AddSeconds(45)
    }

    It 'beperkt standaard tot de laatste 7 dagen, en respecteert -TimelineDays' {
        $script:binnen = $script:Nu.AddDays(-1)
        $script:buiten = $script:Nu.AddDays(-10)
        New-SpoorTestComputer -Run $script:Run -Naam 'PC-01' -Klok 0 -Collectors {
            param($Map)
            New-SpoorTestEnvelope -Map $Map -Id 'C1' -Naam 'Alfa' -Data @(
                [PSCustomObject]@{ Eerste = 'Binnen-venster'; Tijdstip = $script:binnen.ToString('o') }
                [PSCustomObject]@{ Eerste = 'Buiten-venster'; Tijdstip = $script:buiten.ToString('o') }
            )
        }
        $tijdlijn = Invoke-SpoorTestTimeline -RunPath $script:Run
        $tijdlijn.Items.Summary | Should -Contain 'Binnen-venster'
        $tijdlijn.Items.Summary | Should -Not -Contain 'Buiten-venster'

        # Met een kleiner venster valt ook "binnen" (1 dag geleden) buiten een venster van een halve dag
        $kleinereTijdlijn = Invoke-SpoorTestTimeline -RunPath $script:Run -TimelineDays 1
        $kleinereTijdlijn.TimelineDays | Should -Be 1
    }

    It 'toont met -TimelineFindingsOnly enkel items die bij een bevinding horen' {
        New-SpoorTestComputer -Run $script:Run -Naam 'PC-01' -Klok 0 -Collectors {
            param($Map)
            New-SpoorTestEnvelope -Map $Map -Id 'C1' -Naam 'Alfa' -Data @(
                [PSCustomObject]@{ Eerste = 'Geen-bevinding'; Tijdstip = $script:Nu.AddHours(-1).ToString('o'); ImagePath = 'C:\Onschuldig\app.exe' }
                [PSCustomObject]@{ Eerste = 'Wel-bevinding'; Tijdstip = $script:Nu.AddHours(-2).ToString('o'); ImagePath = 'C:\Kwaad\virus.exe' }
            )
        }
        [PSCustomObject]@{
            ComputerName = 'PC-01'
            Findings     = @([PSCustomObject]@{
                    FindingId = 'F1'; Severity = 'Kritiek'; SubjectKey = 'C:\Kwaad\virus.exe'; Subject = 'C:\Kwaad\virus.exe'
                    Rules     = @('R1'); Signals = @()
                })
        } | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path -Path $script:Run -ChildPath 'PC-01\analysis.json')

        $tijdlijn = Invoke-SpoorTestTimeline -RunPath $script:Run -TimelineFindingsOnly
        $tijdlijn.FindingsOnly | Should -Be $true
        $tijdlijn.Items.Summary | Should -Contain 'Wel-bevinding'
        $tijdlijn.Items.Summary | Should -Not -Contain 'Geen-bevinding'
    }

    It 'markeert een tijdlijnregel die dezelfde SubjectKey heeft als een bevinding, met Severity en RuleIds' {
        New-SpoorTestComputer -Run $script:Run -Naam 'PC-01' -Klok 0 -Collectors {
            param($Map)
            New-SpoorTestEnvelope -Map $Map -Id 'C1' -Naam 'Alfa' -Data @(
                [PSCustomObject]@{ Eerste = 'Verdacht-proces'; Tijdstip = $script:Nu.AddHours(-1).ToString('o'); ImagePath = 'C:\Kwaad\virus.exe' }
            )
        }
        [PSCustomObject]@{
            ComputerName = 'PC-01'
            Findings     = @([PSCustomObject]@{
                    FindingId = 'F1'; Severity = 'Waarschuwing'; SubjectKey = 'C:\Kwaad\virus.exe'; Subject = 'C:\Kwaad\virus.exe'
                    Rules     = @('R1', 'R4'); Signals = @()
                })
        } | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path -Path $script:Run -ChildPath 'PC-01\analysis.json')

        $item = (Invoke-SpoorTestTimeline -RunPath $script:Run).Items | Where-Object Summary -eq 'Verdacht-proces'
        $item.Marked | Should -Be $true
        $item.Severity | Should -Be 'Waarschuwing'
        $item.RuleIds | Should -Be @('R1', 'R4')
    }

    It 'neemt een quarantaine-actie op als tijdlijnregel' {
        # Eigen pc-naam (PC-02, niet PC-01): Output.Path (twee niveaus boven de run) is dezelfde
        # $TestDrive voor alle It's hier, en Containment\<PC>.json is bewust run-onafhankelijk
        # (de quarantainestatus hoort bij de PC, niet bij één run) — zonder eigen naam zou deze
        # registratie dus blijven liggen voor de andere tests die ook 'PC-01' gebruiken.
        New-SpoorTestComputer -Run $script:Run -Naam 'PC-02' -Klok 0 -Collectors { param($Map) }
        $outputPath = Split-Path -Path (Split-Path -Path $script:Run -Parent) -Parent
        New-Item -ItemType Directory -Path (Join-Path -Path $outputPath -ChildPath 'Containment') -Force | Out-Null
        [PSCustomObject]@{
            ComputerName = 'PC-02'; Status = 'Geïsoleerd'; Reason = 'Test'; Examiner = 'jarno'
            IsolatedAtUtc = $script:Nu.AddHours(-1).ToString('o'); Message = 'Geïsoleerd op verzoek.'
        } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path -Path $outputPath -ChildPath 'Containment\PC-02.json')

        $tijdlijn = Invoke-SpoorTestTimeline -RunPath $script:Run
        $item = $tijdlijn.Items | Where-Object Source -eq 'Containment'
        $item | Should -Not -BeNullOrEmpty
        $item.Label | Should -Be 'Quarantaine'
        $item.Summary | Should -Match 'Geïsoleerd'
    }

    It 'neemt GEEN tijdlijnregel op voor een mislukte quarantainepoging (geen IsolatedAtUtc)' {
        # IsolatedAtUtc is leeg bij Status 'Fout' (zie Invoke-SpoorContainment): deze pc is dan
        # nooit echt geïsoleerd geweest, dus hoort de tijdlijn daar ook niets over te tonen -
        # geen regel, en zeker geen waarschuwing in het logboek (dit is geen leesfout).
        New-SpoorTestComputer -Run $script:Run -Naam 'PC-03' -Klok 0 -Collectors { param($Map) }
        $outputPath = Split-Path -Path (Split-Path -Path $script:Run -Parent) -Parent
        New-Item -ItemType Directory -Path (Join-Path -Path $outputPath -ChildPath 'Containment') -Force | Out-Null
        [PSCustomObject]@{
            ComputerName = 'PC-03'; Status = 'Fout'; Reason = 'Test'; Examiner = 'jarno'
            IsolatedAtUtc = $null; Message = 'Isoleren mislukt.'
        } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path -Path $outputPath -ChildPath 'Containment\PC-03.json')

        $tijdlijn = Invoke-SpoorTestTimeline -RunPath $script:Run
        @($tijdlijn.Items | Where-Object { $_.Source -eq 'Containment' -and $_.ComputerName -eq 'PC-03' }) | Should -BeNullOrEmpty
        # Geen waarschuwing: dit is geen leesfout, de registratie is prima gelezen, ze toont
        # gewoon terecht geen quarantainetijdstip. Zonder deze check zou een [datetime]::Parse
        # op de lege IsolatedAtUtc onopgemerkt in de generieke catch terechtkomen en hier wél
        # (onterecht) "kon niet gelezen worden" loggen.
        Should -Invoke -ModuleName Spoor -CommandName Write-SpoorLog -Times 0 -ParameterFilter { $Message -like '*kon niet gelezen worden*' }
    }

    It 'kapt af bij meer dan 5000 regels, en houdt de meest recente' {
        $script:items = 1..5001 | ForEach-Object {
            [PSCustomObject]@{ Eerste = "Regel-$_"; Tijdstip = $script:Nu.AddSeconds(-(5001 - $_)).ToString('o') }
        }
        New-SpoorTestComputer -Run $script:Run -Naam 'PC-01' -Klok 0 -Collectors {
            param($Map)
            New-SpoorTestEnvelope -Map $Map -Id 'C1' -Naam 'Alfa' -Data $script:items
        }
        $tijdlijn = Invoke-SpoorTestTimeline -RunPath $script:Run
        $tijdlijn.TotalCount | Should -Be 5001
        $tijdlijn.Truncated | Should -Be $true
        $tijdlijn.Items.Count | Should -Be 5000
        # Regel-1 is de OUDSTE (5000 seconden geleden) en valt dus als enige weg
        $tijdlijn.Items.Summary | Should -Not -Contain 'Regel-1'
        $tijdlijn.Items.Summary | Should -Contain 'Regel-5001'
    }
}
