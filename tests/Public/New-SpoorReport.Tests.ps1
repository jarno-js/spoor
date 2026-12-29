BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '..\Helpers\SpoorRunHelpers.ps1')
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1') -Force

    function Get-Rapport {
        param([string]$Run)
        Get-Content -LiteralPath (New-SpoorReport -Path $Run).FullName -Raw
    }
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'New-SpoorReport' {
    BeforeEach {
        Mock -ModuleName Spoor -CommandName Write-SpoorLog
        Mock -ModuleName Spoor -CommandName Get-SpoorCollector -MockWith {
            [PSCustomObject]@{ Name = 'Alfa'; DisplayName = 'Alfa-sporen'; ReportProperties = @('Tweede', 'Eerste'); ReportMaxRows = 3 }
            [PSCustomObject]@{ Name = 'Beta'; DisplayName = 'Beta-sporen'; ReportProperties = @(); ReportMaxRows = 50 }
        }
        $script:Run = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString())
    }

    It 'toont de kop, de waarschuwing, de status en de klokafwijking' {
        $html = Get-Rapport -Run (New-SpoorTestRun -Basis $TestDrive)
        $html | Should -Match '11111111-2222-3333-4444-555555555555'
        $html | Should -Match 'BEHEER'
        $html | Should -Match 'kan gevoelige gegevens bevatten'
        # Sinds deel 12 is het rapport ingedeeld in vaste secties (Samenvatting, Bevindingen, ...)
        # die elke pc als <h3> binnen die sectie tonen, in plaats van één <h2> per pc.
        $html | Should -Match '<h3>PC-01</h3>'
        $html | Should -Match '<td class="ok">OK</td>'
        $html | Should -Match 'Klokafwijking: 1\.5 seconden'
        $html | Should -Match 'Alfa-sporen'
    }

    It 'zet nooit code van een doel-pc in het rapport: waarden, kolomkoppen, meldingen en pc-namen' {
        $aanval = '<script>alert(1)</script>'
        New-SpoorTestComputer -Run $script:Run -Naam 'PC-01' -Melding $aanval -Collectors {
            param($Map)
            # Alfa: in een waarde. Beta: in de NAAM van een eigenschap (ConvertTo-Html codeert die niet)
            New-SpoorTestEnvelope -Map $Map -Id 'C1' -Naam 'Alfa' -Data @([PSCustomObject]@{ Eerste = 'cmd.exe <script>alert(1)</script>'; Tweede = '"><img src=x onerror=alert(2)>' })
            New-SpoorTestEnvelope -Map $Map -Id 'C6' -Naam 'Beta' -Data @([PSCustomObject]@{ '<script>alert(3)</script>' = 1 }) -Status 'Fout' -Melding '<script>alert(4)</script>'
        }
        $html = Get-Rapport -Run $script:Run
        # Het rapport bevat nu precies één (vertrouwd, eigen) inline script, voor de tijdlijnfilters.
        # Dat is géén code van een doel-pc: hier wordt enkel gecontroleerd dat er niet een TWEEDE
        # (aanvallers-)script bijkomt, en dat de aanvalstekst zelf nergens als levende markup staat.
        ([regex]::Matches($html, '<script')).Count | Should -Be 1
        $html | Should -Match '<script>\(function \(\) \{'
        $html | Should -Not -Match '<script>alert'
        $html | Should -Not -Match '<img'
        $html | Should -Match 'cmd\.exe &lt;script&gt;alert\(1\)&lt;/script&gt;'
        $html | Should -Match '<th>&lt;script&gt;alert\(3\)&lt;/script&gt;</th>'
        $html | Should -Match "Content-Security-Policy"
    }

    It 'respecteert ReportProperties (keuze en volgorde) en ReportMaxRows' {
        New-SpoorTestComputer -Run $script:Run -Naam 'PC-01' -Collectors {
            param($Map)
            New-SpoorTestEnvelope -Map $Map -Id 'C1' -Naam 'Alfa' -Data @(1..5 | ForEach-Object { [PSCustomObject]@{ Eerste = "e$_"; Tweede = "t$_"; Derde = "d$_" } })
        }
        $html = Get-Rapport -Run $script:Run
        $html | Should -Match '<th>Tweede</th><th>Eerste</th></tr>'
        $html | Should -Not -Match 'Derde'
        $html | Should -Match 't3'
        $html | Should -Not -Match 't4'
        $html | Should -Match '3 van de 5 rij'
    }

    It 'toont zonder ReportProperties de eerste 8 eigenschappen en 50 rijen, ook voor een onbekende collector: <_>' -ForEach @('Beta', 'Onbekend') {
        $script:Naam = $_
        $script:Rijen = 1..60 | ForEach-Object { $r = [ordered]@{}; foreach ($k in 1..10) { $r["K$k"] = "r$_" }; [PSCustomObject]$r }
        New-SpoorTestComputer -Run $script:Run -Naam 'PC-01' -Collectors { param($Map) New-SpoorTestEnvelope -Map $Map -Id 'C9' -Naam $script:Naam -Data $script:Rijen }
        $html = Get-Rapport -Run $script:Run
        $html | Should -Match '<th>K8</th></tr>'
        $html | Should -Not -Match '<th>K9</th>'
        $html | Should -Match '50 van de 60 rij'
    }

    It 'toont een mislukte pc, en een collector met status Fout of Overgeslagen' {
        New-SpoorTestComputer -Run $script:Run -Naam 'PC-01' -Status 'Fout' -Melding 'PC-01 is niet bereikbaar.' -Klok $null
        New-SpoorTestComputer -Run $script:Run -Naam 'PC-02' -Status 'Onvolledig' -Collectors {
            param($Map)
            New-SpoorTestEnvelope -Map $Map -Id 'C1' -Naam 'Alfa' -Status 'Fout' -Melding 'boem'
            New-SpoorTestEnvelope -Map $Map -Id 'C6' -Naam 'Beta' -Status 'Overgeslagen' -Melding 'geen admin'
        }
        $html = Get-Rapport -Run $script:Run
        $html | Should -Match 'PC-01 is niet bereikbaar\.'
        $html | Should -Match 'geen sporen verzameld'
        $html | Should -Match 'Klokafwijking: onbekend'
        $html | Should -Match '<td class="fout">Fout</td>'
        $html | Should -Match '<td class="overgeslagen">Overgeslagen</td>'
        $html | Should -Match 'boem'
        $html | Should -Match 'Geen gegevens'
    }

    It 'maakt het rapport ook als een JSON-bestand beschadigd is' {
        $run = New-SpoorTestRun -Basis $TestDrive
        '{kapot' | Set-Content -LiteralPath (Join-Path -Path $run -ChildPath 'PC-01\C1-Alfa.json')
        $html = Get-Rapport -Run $run
        $html | Should -Match 'C1-Alfa\.json kon niet gelezen worden'
        $html | Should -Match 'Beta-sporen'
    }

    It 'schrijft niets met -WhatIf' {
        $run = New-SpoorTestRun -Basis $TestDrive
        New-SpoorReport -Path $run -WhatIf
        Test-Path -LiteralPath (Join-Path -Path $run -ChildPath 'report.html') | Should -Be $false
    }

    It 'weigert een rapport in een verzegelde run' {
        Mock -ModuleName Spoor -CommandName Write-Information
        $run = New-SpoorTestRun -Basis $TestDrive
        New-SpoorEvidencePackage -Path $run | Out-Null
        { New-SpoorReport -Path $run } | Should -Throw -ExpectedMessage '*al verzegeld*'
    }

    Context 'Bevindingen' {
        BeforeEach {
            $script:MetAnalyse = New-SpoorTestRun -Basis $TestDrive
            $aanval = 'c:\temp\<img src=x onerror=alert(1)>.exe'
            [PSCustomObject]@{
                ComputerName = 'PC-01'; Severity = 'Kritiek'
                RuleResults  = @(
                    [PSCustomObject]@{ Id = 'R1'; DisplayName = 'Regel een'; Status = 'OK'; Reason = ''; SignalCount = 1; DurationMs = 5 }
                    [PSCustomObject]@{ Id = 'R2'; DisplayName = 'Regel twee'; Status = 'Overgeslagen'; Reason = 'collector Autostarts niet actief'; SignalCount = 0; DurationMs = 0 }
                )
                Findings     = @([PSCustomObject]@{
                        FindingId = 'ABC'; Severity = 'Kritiek'; Score = 5; Subject = $aanval; Rules = @('R1'); MitreAttack = @('T1053.005', '"><script>alert(2)</script>')
                        Signals = @([PSCustomObject]@{ RuleId = 'R1'; Weight = 5; Title = 'Titel'; Detail = '<script>alert(3)</script>' }); Recommendations = @('Doe iets')
                    })
                Suppressed   = @(
                    [PSCustomObject]@{ Reason = 'Editor <b>'; Allowlist = [PSCustomObject]@{ Path = 'C:\A\*'; Reason = 'Editor <b>' }; Signal = [PSCustomObject]@{ RuleId = 'R1'; SubjectKey = $aanval } }
                    [PSCustomObject]@{ Reason = 'Editor <b>'; Allowlist = [PSCustomObject]@{ Path = 'C:\A\*'; Reason = 'Editor <b>' }; Signal = [PSCustomObject]@{ RuleId = 'R1'; SubjectKey = 'c:\a\b.exe' } }
                )
            } | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path -Path $script:MetAnalyse -ChildPath 'PC-01\analysis.json')
        }

        It 'toont bevindingen, onderdrukte meldingen en overgeslagen regels' {
            $html = Get-Rapport -Run $script:MetAnalyse
            $html | Should -Match 'Risiconiveau: Kritiek'
            $html | Should -Match 'Score: 5'
            $html | Should -Match 'https://attack.mitre.org/techniques/T1053/005/'
            $html | Should -Match '2 melding\(en\) onderdrukt'
            $html | Should -Match '<td>2</td><td>Path: C:\\A\\\*</td>'
            $html | Should -Match 'Regel R2 overgeslagen: collector Autostarts niet actief'
        }

        It 'codeert een kwaadaardige bestandsnaam' {
            $html = Get-Rapport -Run $script:MetAnalyse
            # Het ene vertrouwde tijdlijn-script mag er staan; de aanvalstekst zelf mag nergens
            # als levende markup verschijnen (enkel HTML-gecodeerd, als platte tekst).
            ([regex]::Matches($html, '<script')).Count | Should -Be 1
            $html | Should -Not -Match '<img|<b>'
            $html | Should -Match '&lt;img src=x onerror=alert\(1\)&gt;\.exe'
        }

        It 'meldt dat er niet geanalyseerd is als analysis.json ontbreekt' {
            Get-Rapport -Run (New-SpoorTestRun -Basis $TestDrive) | Should -Match 'Niet geanalyseerd'
        }

        It 'toont alle secties van het rapport' {
            $html = Get-Rapport -Run $script:MetAnalyse
            $html | Should -Match '<h2>Samenvatting</h2>'
            $html | Should -Match '<h2>Bevindingen</h2>'
            $html | Should -Match '<h2>Verschillen met de baseline</h2>'
            $html | Should -Match '<h2>Tijdlijn</h2>'
            $html | Should -Match '<h2>Ruwe gegevens per collector</h2>'
            $html | Should -Match '<h2>Bewijsketen en integriteit</h2>'
            $html | Should -Match '<h2>Verzamelen: status per pc</h2>'
        }

        It 'laat als externe bron enkel attack.mitre.org- en virustotal.com-links toe, nooit in src/link' {
            $html = Get-Rapport -Run $script:MetAnalyse
            # Een MITRE-link moet er effectief staan (anders test dit niets): zie de BeforeEach
            # hierboven (MitreAttack 'T1053.005').
            $html | Should -Match 'https://attack\.mitre\.org/techniques/T1053/005/'

            $hrefs = [regex]::Matches($html, 'href="([^"]*)"') | ForEach-Object { $_.Groups[1].Value }
            foreach ($href in $hrefs) {
                if ($href -match '^https?://') {
                    $href | Should -Match '^https://(attack\.mitre\.org|www\.virustotal\.com)/'
                }
            }
            # Nergens een LEVENDE <img>-, <link>- of <script src="...">-tag naar om het even wat:
            # de Content-Security-Policy (default-src 'none') staat dat sowieso al niet toe, maar
            # dit test het ook rechtstreeks in de gegenereerde HTML. ('src=' als platte, HTML-
            # gecodeerde tekst in een aanvalspayload — bv. hierboven in de bevinding — mag wel:
            # die staat dan achter '&lt;', nooit achter een levende '<'.)
            $html | Should -Not -Match '<img'
            $html | Should -Not -Match '<link'
            $html | Should -Not -Match '<script[^>]*\ssrc='
        }

        It 'toont de vaste kop met inhoudstafel, de kaarten en de ernstklassen van de vormgeving (deel 12)' {
            $html = Get-Rapport -Run $script:MetAnalyse
            # Vaste kop: merk, run-id/datum, en een inhoudstafel die naar elke sectie-wrapper
            # verwijst (de ankers staan op <section>, niet op de <h2>'s zelf: zie New-SpoorReport.ps1
            # voor de WHY — die tekst ligt elders woordelijk vast).
            $html | Should -Match '<header class="spoor-kop">'
            $html | Should -Match '<span class="spoor-merk">Spoor</span>'
            foreach ($anker in 'samenvatting', 'bevindingen', 'baseline', 'tijdlijn', 'ruwe-gegevens', 'bewijsketen', 'status') {
                $html | Should -Match "<section id=""$anker"">"
                $html | Should -Match "href=""#$anker"""
            }
            # Samenvatting als kaarten per pc, met de drie cijfers en een zin in mensentaal.
            $html | Should -Match '<div class="spoor-kaarten">'
            $html | Should -Match '<div class="spoor-kaart">'
            $html | Should -Match '<span class="spoor-status ok">Bereikbaar</span>'
            $html | Should -Match 'class="spoor-cijfer-getal">1</span><span class="spoor-cijfer-label">Kritiek</span>'
            $html | Should -Match '<p class="spoor-kaart-zin">'
            # De bewijsdetails van een bevinding zijn ingeklapt (<details>), en de ernstklasse
            # (hier Kritiek) blijft ongewijzigd aanwezig als tekstlabel (zie Rapport/README).
            $html | Should -Match '<details class="spoor-bewijs">'
            $html | Should -Match '<p class="risico kritiek">Risiconiveau: Kritiek</p>'
            # De vormgeving voegt enkel ATTRIBUTEN/wrappers toe: nog altijd precies één script,
            # en nog steeds geen enkele externe src/href behalve attack.mitre.org/virustotal.com
            # (lokale ankers zoals #samenvatting hierboven zijn geen "externe bron").
            ([regex]::Matches($html, '<script')).Count | Should -Be 1
            $hrefs = [regex]::Matches($html, 'href="([^"]*)"') | ForEach-Object { $_.Groups[1].Value }
            foreach ($href in $hrefs) {
                if ($href -match '^https?://') {
                    $href | Should -Match '^https://(attack\.mitre\.org|www\.virustotal\.com)/'
                }
            }
            $html | Should -Not -Match '<img'
            $html | Should -Not -Match '<link'
            $html | Should -Not -Match '<script[^>]*\ssrc='
        }

        It 'toont een vriendelijke melding in plaats van een lege tabel zonder baselineverschillen' {
            $run = New-SpoorTestRun -Basis $TestDrive
            [PSCustomObject]@{ Status = 'OK'; Changes = @(); Skipped = @() } |
                ConvertTo-Json | Set-Content -LiteralPath (Join-Path -Path $run -ChildPath 'PC-01\baseline-diff.json')
            Get-Rapport -Run $run | Should -Match '<p class="spoor-leeg">Geen baselineverschillen gevonden\.</p>'
        }

        It 'de CSP-hash komt exact overeen met de inhoud van het inline tijdlijn-script' {
            $html = Get-Rapport -Run $script:MetAnalyse
            $cspMatch = [regex]::Match($html, "script-src 'sha256-([^']+)'")
            $cspMatch.Success | Should -Be $true
            $scriptMatch = [regex]::Match($html, '(?s)<script>(.*?)</script>')
            $scriptMatch.Success | Should -Be $true

            $berekend = [System.Convert]::ToBase64String([System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes($scriptMatch.Groups[1].Value)))
            $berekend | Should -Be $cspMatch.Groups[1].Value
        }
    }
}
