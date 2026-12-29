function New-SpoorReport {
    <#
    .SYNOPSIS
        Maakt een afgewerkt HTML-rapport van een verzamelrun.

    .DESCRIPTION
        Bouwt report.html in zeven onderdelen: (1) een samenvatting bovenaan (run, onderzoeker,
        per pc het aantal Kritiek/Waarschuwing/Info, verzegelings- en quarantainestatus),
        (2) de bevindingen per pc, (3) de baselineverschillen, (4) een tijdlijn met filters en
        zoeken, (5) per collector de ruwe gegevens (ingeklapt, <details>), (6) de bewijsketen en
        integriteit, en (7) verzamelfouten/overgeslagen collectors met hun reden.

        ZELF geschreven in HTML (ConvertTo-Html + eigen fragmenten), GEEN externe module zoals
        PSWriteHTML en GEEN CDN: zie README.md ("Designwijzigingen t.o.v. het voorstel") voor de
        volledige afweging. Samengevat: het rapport hoort BIJ het bewijspakket (het wordt mee
        verzegeld, zie hieronder) en moet dus op elke pc, ook zonder internet en zonder dat
        module geïnstalleerd is, exact hetzelfde en volledig open kunnen. Een module die niet op
        de beheer-pc staat (PSWriteHTML is geen vereiste van Spoor) zou dat breken, en elke
        externe bron (CDN voor CSS/JS) staat haaks op de Content-Security-Policy hieronder.

        INTERACTIVITEIT ONDER DE CSP: de meta-CSP hieronder is `default-src 'none'`: zonder meer
        zou dat OOK het ene kleine inline scriptje (de tijdlijnfilters) blokkeren. In plaats van
        dat te verzwakken met `script-src 'unsafe-inline'` (dat zou ELK scriptje toelaten, ook
        een dat een aanvaller via onverwacht ongefilterde data zou weten te injecteren), staat
        in `script-src` de SHA-256-hash van PRECIES deze ene scripttekst
        (`'sha256-<base64>'`): de browser voert enkel een inline script uit waarvan de hash
        klopt. Verandert de tekst ook maar één teken (bv. een geslaagde injectie), dan klopt de
        hash niet meer en weigert de browser het alsnog. Dat is sterker dan een nonce: een nonce
        moet bij elke vernieuwing opnieuw gegenereerd en op twee plaatsen (meta + script)
        identiek gezet worden, wat voor een STATISCH bestand dat nooit meer verandert geen enkel
        voordeel geeft, enkel meer plaatsen waar het fout kan gaan. Zonder JavaScript (CSP-
        weigering, of uitgezet) blijven gewoon de volledige, ongefilterde tabellen zichtbaar.

        Het rapport moet gemaakt worden VOOR het verzegelen, zodat het mee in het manifest komt.

    .PARAMETER Path
        De run-map, bv. '.\Output\Collections\20261216-104800_596f5d1d'.

    .PARAMETER TimelineDays
        De tijdlijn toont enkel de laatste zoveel dagen. Standaard 7.

    .PARAMETER TimelineFindingsOnly
        De tijdlijn toont enkel items die bij een bevinding horen.

    .EXAMPLE
        New-SpoorReport -Path $run.Path | Invoke-Item

        Maakt het rapport en opent het in de browser.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([System.IO.FileInfo])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $Path,

        [Parameter()]
        [ValidateRange(1, 3650)]
        [int]
        $TimelineDays = 7,

        [Parameter()]
        [switch]
        $TimelineFindingsOnly
    )

    $run = Get-SpoorRunInfo -Path $Path
    if (Test-Path -LiteralPath (Join-Path -Path $run.Path -ChildPath 'manifest.json')) {
        throw "Spoor: '$($run.Path)' is al verzegeld. Een nieuw rapport zou het bewijspakket wijzigen."
    }
    $rapportPad = Join-Path -Path $run.Path -ChildPath 'report.html'
    if (-not $PSCmdlet.ShouldProcess($rapportPad, 'Rapport maken')) {
        return
    }

    # <Output.Path> is twee niveaus boven de run-map (...\Output\Collections\<run>), voor de
    # quarantaineregistraties (zie ConvertTo-SpoorSummaryHtml en Get-SpoorTimeline).
    $outputPath = Split-Path -Path (Split-Path -Path $run.Path -Parent) -Parent

    $collectors = @(Get-SpoorCollector)
    $body = [System.Collections.Generic.List[string]]::new()
    $codeer = { param($Waarde) [System.Net.WebUtility]::HtmlEncode("$Waarde") }

    # Hetzelfde tijdstip in de vaste kop ÉN in de samenvattingstabel (ConvertTo-SpoorSummaryHtml):
    # twee aparte UtcNow-aanroepen zouden een paar milliseconden kunnen verschillen.
    $rapportGemaaktUtc = [datetime]::UtcNow

    # Vaste kop (blijft bovenaan staan bij scrollen, zie .spoor-kop in de stijl hieronder) met
    # een inhoudstafel. De ankers staan NIET op de <h2>'s zelf (die tekst ligt woordelijk vast
    # in de tests hieronder), maar op een omringende <section>: dat werkt voor "spring naar"-
    # links precies even goed, en raakt de bestaande koppen niet aan. "Baseline" is hier bewust
    # KORTER dan de echte sectietitel "Verschillen met de baseline": zou de inhoudstafel die
    # titel woordelijk bevatten, dan stond die tekst al VOOR de eerste "Risiconiveau" in het
    # document, en dat zou de volgorde die elders getest wordt (Risiconiveau vóór "Verschillen
    # met de baseline") net omdraaien.
    $body.Add(@"
<header class="spoor-kop">
<div class="spoor-kop-rij">
<span class="spoor-merk">Spoor</span>
<span class="spoor-kop-meta">Run <code>$(& $codeer $run.RunId)</code> &middot; $(& $codeer $rapportGemaaktUtc.ToString('yyyy-MM-dd HH:mm')) UTC</span>
</div>
<nav class="spoor-toc" aria-label="Inhoud van het rapport">
<a href="#samenvatting">Samenvatting</a>
<a href="#bevindingen">Bevindingen</a>
<a href="#baseline">Baseline</a>
<a href="#tijdlijn">Tijdlijn</a>
<a href="#ruwe-gegevens">Ruwe gegevens</a>
<a href="#bewijsketen">Bewijsketen</a>
<a href="#status">Status per pc</a>
</nav>
</header>
"@)
    $body.Add('<h1>Spoor - rapport van een verzamelrun</h1>')
    $body.Add('<p class="waarschuwing">Dit rapport kan gevoelige gegevens bevatten (bv. wachtwoorden in command lines). Deel het enkel met bevoegde personen.</p>')

    # --------------------------------------------------------------- 1. Samenvatting
    $body.Add('<section id="samenvatting">')
    $body.Add((ConvertTo-SpoorSummaryHtml -Run $run -OutputPath $outputPath -RapportGemaaktUtc $rapportGemaaktUtc))
    $body.Add('</section>')

    # --------------------------------------------------------------- 2. Bevindingen per pc
    $body.Add('<section id="bevindingen">')
    $body.Add('<h2>Bevindingen</h2>')
    foreach ($computer in $run.Computers) {
        $body.Add("<h3>$(& $codeer $computer.ComputerName)</h3>")
        foreach ($deel in (ConvertTo-SpoorAnalysisHtml -Path (Join-Path -Path $run.Path -ChildPath $computer.ComputerName))) {
            $body.Add($deel)
        }
    }
    $body.Add('</section>')

    # --------------------------------------------------------------- 3. Baselineverschillen
    $body.Add('<section id="baseline">')
    $body.Add('<h2>Verschillen met de baseline</h2>')
    foreach ($computer in $run.Computers) {
        $body.Add("<h3>$(& $codeer $computer.ComputerName)</h3>")
        foreach ($deel in (ConvertTo-SpoorBaselineHtml -Path (Join-Path -Path $run.Path -ChildPath $computer.ComputerName))) {
            $body.Add($deel)
        }
    }
    $body.Add('</section>')

    # --------------------------------------------------------------- 4. Tijdlijn
    $tijdlijn = Get-SpoorTimeline -RunPath $run.Path -TimelineDays $TimelineDays -TimelineFindingsOnly:$TimelineFindingsOnly
    $tijdlijnHtml = ConvertTo-SpoorTimelineHtml -Timeline $tijdlijn
    $body.Add('<section id="tijdlijn">')
    $body.Add($tijdlijnHtml.Html)
    $body.Add('</section>')

    # --------------------------------------------------------------- 5. Ruwe gegevens per collector (ingeklapt)
    $body.Add('<section id="ruwe-gegevens">')
    $body.Add('<h2>Ruwe gegevens per collector</h2>')
    foreach ($computer in $run.Computers) {
        $body.Add("<h3>$(& $codeer $computer.ComputerName)</h3>")
        if (@($computer.Collectors).Count -eq 0) {
            $body.Add('<p>Op deze pc zijn geen sporen verzameld.</p>')
            continue
        }
        foreach ($item in $computer.Collectors) {
            $bestandsnaam = "$($item.CollectorId)-$($item.Collector).json"
            $collector = $collectors | Where-Object { $_.Name -eq $item.Collector } | Select-Object -First 1
            $titel = $item.Collector
            $kolommen = @()
            $maxRijen = 50
            if ($null -ne $collector) {
                $titel = $collector.DisplayName
                $kolommen = @($collector.ReportProperties)
                $maxRijen = $collector.ReportMaxRows
            }

            $inhoud = [System.Collections.Generic.List[string]]::new()
            try {
                $bestand = Join-Path -Path (Join-Path -Path $run.Path -ChildPath $computer.ComputerName) -ChildPath $bestandsnaam
                $data = @((Get-Content -LiteralPath $bestand -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop).Data | Where-Object { $null -ne $_ })
            } catch {
                # Eén onleesbaar bestand mag niet het hele rapport tegenhouden
                $body.Add("<details><summary>$(& $codeer "$($item.CollectorId) - $titel")</summary><p class=""fout"">$(& $codeer "$bestandsnaam kon niet gelezen worden: $($_.Exception.Message)")</p></details>")
                continue
            }

            if ($data.Count -eq 0) {
                $inhoud.Add('<p>Geen gegevens.</p>')
            } else {
                if ($kolommen.Count -eq 0) {
                    $kolommen = @($data[0].PSObject.Properties.Name | Select-Object -First 8)
                }
                $getoond = @($data | Select-Object -First $maxRijen)
                $inhoud.Add("<p>$($getoond.Count) van de $($data.Count) rij(en) getoond. Alle gegevens staan in $(& $codeer "$($computer.ComputerName)/$bestandsnaam").</p>")
                $inhoud.Add((ConvertTo-SpoorHtmlTable -InputObject $getoond -Property $kolommen))
            }
            # <details> is PUUR HTML (geen JavaScript nodig): ingeklapt op het scherm, en via de
            # @media print-regel hieronder altijd uitgeklapt als je het rapport afdrukt/als PDF
            # bewaart (point B3: dan wil je alles zien, niet enkel wat net opengeklapt stond).
            $body.Add("<details><summary>$(& $codeer "$($item.CollectorId) - $titel")</summary>$($inhoud -join "`n")</details>")
        }
    }
    $body.Add('</section>')

    # --------------------------------------------------------------- 6. Bewijsketen en integriteit
    $body.Add('<section id="bewijsketen">')
    $body.Add((ConvertTo-SpoorCustodyHtml -Path $run.Path))
    $body.Add('</section>')

    # --------------------------------------------------------------- 7. Verzamelfouten/overgeslagen collectors
    $body.Add('<section id="status">')
    $body.Add('<h2>Verzamelen: status per pc</h2>')
    foreach ($computer in $run.Computers) {
        $body.Add("<h3>$(& $codeer $computer.ComputerName)</h3>")

        $klok = 'onbekend (geen collector gaf de tijd door)'
        if ($null -ne $computer.ClockOffsetSeconds) {
            $seconden = ([double]$computer.ClockOffsetSeconds).ToString('0.0', [System.Globalization.CultureInfo]::InvariantCulture)
            $klok = "$seconden seconden (positief = deze pc loopt voor op de beheer-pc)"
        }
        $body.Add("<p>Status: <strong>$(& $codeer $computer.Status)</strong>. Klokafwijking: $(& $codeer $klok).</p>")
        if ($computer.Message) {
            $body.Add("<p class=""fout"">$(& $codeer $computer.Message)</p>")
        }

        if (@($computer.Collectors).Count -eq 0) {
            $body.Add('<p>Op deze pc zijn geen sporen verzameld.</p>')
            continue
        }

        $statusRijen = foreach ($item in $computer.Collectors) {
            [PSCustomObject]@{
                'Id'        = $item.CollectorId
                'Collector' = $item.Collector
                'Status'    = $item.Status
                'Aantal'    = $item.ItemCount
                'Duur (ms)' = $item.DurationMs
                'Melding'   = $item.Message
            }
        }
        $statusTabel = ConvertTo-SpoorHtmlTable -InputObject $statusRijen -Property 'Id', 'Collector', 'Status', 'Aantal', 'Duur (ms)', 'Melding'
        # Pas NA het coderen een kleur toevoegen, en enkel voor deze vaste woorden. Zo komt er
        # nooit tekst van een doel-pc in de opmaak terecht.
        foreach ($woord in @('OK', 'Fout', 'Overgeslagen')) {
            $statusTabel = $statusTabel.Replace("<td>$woord</td>", "<td class=""$($woord.ToLowerInvariant())"">$woord</td>")
        }
        $body.Add($statusTabel)
    }
    $body.Add('</section>')

    # De Content-Security-Policy is een tweede verdedigingslinie: zelfs als er ergens een
    # waarde niet gecodeerd zou zijn, weigert de browser scripts en externe bestanden. De
    # script-hash hieronder laat ENKEL het tijdlijn-scriptje toe (zie de WHY in de DESCRIPTION).
    $scriptHash = [System.Convert]::ToBase64String([System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes($tijdlijnHtml.ScriptText)))
    $csp = "default-src 'none'; style-src 'unsafe-inline'; script-src 'sha256-$scriptHash'"
    $body.Add("<script>$($tijdlijnHtml.ScriptText)</script>")

    $head = @"
<meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="$csp">
<title>Spoor - rapport</title>
<style>
/* ==================================================================================
   Kleur-/afmetingstokens. Licht is de standaard; @media (prefers-color-scheme: dark)
   herdefinieert enkel de tokens, nooit de regels die ze gebruiken (zie deel 12, "Rapport:
   vormgeving"). @media print zet ze aan het eind terug naar licht: een afdruk/PDF mag niet
   afhangen van het besturingssysteem van wie het rapport ooit afdrukt.
   ================================================================================== */
:root {
  --spoor-bg: #f2f4f7;
  --spoor-surface: #ffffff;
  --spoor-surface-2: #eef1f5;
  --spoor-border: #d7dce3;
  --spoor-text: #1b1f24;
  --spoor-text-muted: #5b6472;
  --spoor-accent: #1f4e79;
  --spoor-radius: 10px;
  --spoor-sans: system-ui, -apple-system, 'Segoe UI', Roboto, sans-serif;
  --spoor-mono: 'Cascadia Mono', Consolas, 'SFMono-Regular', Menlo, monospace;
  /* Ernst/status: elke kleur ALTIJD samen met haar eigen tekstkleur gedefinieerd (nooit
     losse achtergrond + geërfde tekst), zodat het contrast (WCAG AA) niet per ongeluk kan
     verslechteren als de omliggende tekstkleur ooit verandert. */
  --spoor-kritiek-bg: #b00020; --spoor-kritiek-fg: #ffffff; --spoor-kritiek-tint: #f9d7d7;
  --spoor-waarschuwing-bg: #8a4b00; --spoor-waarschuwing-fg: #ffffff; --spoor-waarschuwing-tint: #fbe4b8;
  --spoor-info-bg: #2c4a6e; --spoor-info-fg: #ffffff; --spoor-info-tint: #dbe6f0;
  --spoor-ok-bg: #1b7a3d; --spoor-ok-fg: #ffffff; --spoor-ok-tint: #d4efd9;
  --spoor-overgeslagen-bg: #5b6472; --spoor-overgeslagen-fg: #ffffff;
}
@media (prefers-color-scheme: dark) {
  :root {
    --spoor-bg: #15181c;
    --spoor-surface: #1d2127;
    --spoor-surface-2: #22262d;
    --spoor-border: #343a42;
    --spoor-text: #e7eaee;
    --spoor-text-muted: #9aa4b2;
    --spoor-accent: #7fb0e0;
    --spoor-kritiek-bg: #e5707b; --spoor-kritiek-fg: #230608; --spoor-kritiek-tint: #3a2024;
    --spoor-waarschuwing-bg: #e4ac4c; --spoor-waarschuwing-fg: #261600; --spoor-waarschuwing-tint: #3a2f16;
    --spoor-info-bg: #7fb0e0; --spoor-info-fg: #0b1420; --spoor-info-tint: #1f2c3c;
    --spoor-ok-bg: #57c17e; --spoor-ok-fg: #052910; --spoor-ok-tint: #1b3322;
    --spoor-overgeslagen-bg: #9aa4b2; --spoor-overgeslagen-fg: #11151a;
  }
}

/* ==================================================================================
   Basis: één kolom, max. ~1100px, veel witruimte, systeemlettertype. Monospace is voor
   tabelgegevens (paden/hashes/ID's/tijdstippen: verreweg het meeste van wat een collector
   verzamelt), <code> en de run-id; lopende tekst (p/li/labels/koppen) blijft sans-serif.
   ================================================================================== */
* { box-sizing: border-box; }
body {
  font-family: var(--spoor-sans);
  background: var(--spoor-bg);
  color: var(--spoor-text);
  line-height: 1.55;
  margin: 0 auto;
  max-width: 1100px;
  padding: 0 1.5rem 5rem;
}
h1 { font-size: 1.4rem; margin: 2rem 0 0.5rem; }
h2 { font-size: 1.25rem; border-bottom: 2px solid var(--spoor-accent); padding-bottom: 0.4rem; margin: 0 0 1rem; }
h3 { font-size: 1.02rem; color: var(--spoor-text-muted); font-weight: 600; margin: 1.75rem 0 0.75rem; }
section { margin: 2.75rem 0; }
p { margin: 0.6em 0; overflow-wrap: anywhere; }
code { font-family: var(--spoor-mono); background: var(--spoor-surface-2); padding: 0.1em 0.4em; border-radius: 5px; font-size: 0.9em; }
a { color: var(--spoor-accent); }

/* -------------------------------------------------------------- Vaste kop + inhoudstafel */
.spoor-kop {
  position: sticky; top: 0; z-index: 20;
  background: var(--spoor-surface);
  border-bottom: 1px solid var(--spoor-border);
  margin: 0 -1.5rem; padding: 0.75rem 1.5rem 0.6rem;
}
.spoor-kop-rij { display: flex; flex-wrap: wrap; align-items: baseline; gap: 0.5rem 1rem; }
.spoor-merk { font-weight: 800; font-size: 1.15rem; color: var(--spoor-accent); letter-spacing: 0.02em; }
.spoor-kop-meta { color: var(--spoor-text-muted); font-size: 0.85rem; }
.spoor-toc { display: flex; flex-wrap: wrap; gap: 0.2rem 0.3rem; margin-top: 0.5rem; font-size: 0.82rem; }
.spoor-toc a { text-decoration: none; padding: 0.25rem 0.6rem; border-radius: 999px; color: var(--spoor-text); }
.spoor-toc a:hover, .spoor-toc a:focus-visible { background: var(--spoor-surface-2); color: var(--spoor-accent); }

/* -------------------------------------------------------------- Samenvatting: kaarten per pc */
.spoor-kop-tabel table { font-size: 0.85rem; }
.spoor-kop-tabel th { background: var(--spoor-surface-2); color: var(--spoor-text-muted); font-family: var(--spoor-sans); font-weight: 600; text-transform: none; }
.spoor-kop-tabel td:nth-child(1) { font-family: var(--spoor-mono); }
.spoor-kaarten { display: grid; grid-template-columns: repeat(auto-fit, minmax(230px, 1fr)); gap: 1rem; margin: 1rem 0; }
.spoor-kaart { background: var(--spoor-surface); border: 1px solid var(--spoor-border); border-radius: var(--spoor-radius); padding: 1rem 1.1rem; }
.spoor-kaart-kop { display: flex; justify-content: space-between; align-items: center; gap: 0.5rem; margin-bottom: 0.7rem; }
.spoor-kaart-naam { font-family: var(--spoor-mono); font-weight: 700; font-size: 1.05rem; }
.spoor-cijfers { display: flex; gap: 0.5rem; margin-bottom: 0.7rem; }
.spoor-cijfer { flex: 1; text-align: center; border-radius: 8px; padding: 0.5rem 0.25rem; background: var(--spoor-surface-2); }
.spoor-cijfer-getal { display: block; font-family: var(--spoor-sans); font-size: 1.6rem; font-weight: 800; line-height: 1.1; }
.spoor-cijfer-label { display: block; font-size: 0.68rem; text-transform: uppercase; letter-spacing: 0.03em; margin-top: 0.2rem; }
.spoor-kaart-zin { font-weight: 500; }
.spoor-kaart-quarantaine { font-size: 0.82rem; color: var(--spoor-text-muted); margin-top: 0.2rem; }
.spoor-status { display: inline-block; font-weight: 700; font-size: 0.72rem; padding: 0.2rem 0.6rem; border-radius: 999px; text-transform: uppercase; letter-spacing: 0.02em; }
.spoor-status.ok { background: var(--spoor-ok-bg); color: var(--spoor-ok-fg); }
.spoor-status.fout { background: var(--spoor-kritiek-bg); color: var(--spoor-kritiek-fg); }
.spoor-status.overgeslagen { background: var(--spoor-overgeslagen-bg); color: var(--spoor-overgeslagen-fg); }

/* -------------------------------------------------------------- Tabellen (algemeen) */
table { border-collapse: separate; border-spacing: 0; width: 100%; margin: 0.5em 0 1.5em; font-size: 0.85em; border: 1px solid var(--spoor-border); border-radius: var(--spoor-radius); overflow: hidden; }
th, td { padding: 0.5em 0.75em; text-align: left; vertical-align: top; overflow-wrap: anywhere; min-width: 3em; border-bottom: 1px solid var(--spoor-border); }
th { background: var(--spoor-surface-2); color: var(--spoor-text); font-family: var(--spoor-sans); font-weight: 600; font-size: 0.82em; }
td { font-family: var(--spoor-mono); }
tr:last-child td { border-bottom: none; }
tr:nth-child(even) { background: var(--spoor-surface-2); }

/* -------------------------------------------------------------- Ernst: altijd kleur + tekstlabel */
.risico, .ernst { display: inline-block; font-family: var(--spoor-sans); font-weight: 700; border-radius: 999px; }
.risico { font-size: 0.95rem; padding: 0.35rem 1rem; margin-bottom: 0.6rem; }
.ernst { font-size: 0.72rem; padding: 0.15rem 0.6rem; text-transform: uppercase; letter-spacing: 0.02em; }
.ok, .fout, .nieuw, .overgeslagen, .gewijzigd, .verdwenen, .kritiek { border-radius: 4px; }
.ok { background: var(--spoor-ok-tint); }
.fout, .nieuw, .kritiek { background: var(--spoor-kritiek-tint); }
.overgeslagen, .gewijzigd { background: var(--spoor-waarschuwing-tint); }
.verdwenen { background: var(--spoor-info-tint); }
.risico.kritiek, .ernst.kritiek, .spoor-cijfer.kritiek { background: var(--spoor-kritiek-bg); color: var(--spoor-kritiek-fg); }
.risico.gewijzigd, .ernst.gewijzigd, .spoor-cijfer.gewijzigd { background: var(--spoor-waarschuwing-bg); color: var(--spoor-waarschuwing-fg); }
.risico.verdwenen, .ernst.verdwenen, .spoor-cijfer.verdwenen { background: var(--spoor-info-bg); color: var(--spoor-info-fg); }
.risico.ok, .ernst.ok, .spoor-cijfer.ok { background: var(--spoor-ok-bg); color: var(--spoor-ok-fg); }
.risico.overgeslagen, .ernst.overgeslagen, .spoor-cijfer.overgeslagen { background: var(--spoor-overgeslagen-bg); color: var(--spoor-overgeslagen-fg); }

/* -------------------------------------------------------------- Bevindingen: kaarten */
.bevinding { background: var(--spoor-surface); border: 1px solid var(--spoor-border); border-left: 5px solid var(--spoor-accent); border-radius: var(--spoor-radius); padding: 0.9rem 1.1rem; margin: 1rem 0; overflow-wrap: anywhere; }
.spoor-bevinding-kop { margin: 0 0 0.5rem; font-size: 1.02rem; }
.spoor-bevinding-meta { font-family: var(--spoor-sans); font-size: 0.85rem; color: var(--spoor-text-muted); margin: 0 0 0.6rem; }
.spoor-vt { background: var(--spoor-surface-2); border-left: 4px solid var(--spoor-accent); border-radius: 6px; padding: 0.5rem 0.8rem; font-family: var(--spoor-sans); }
/* MITRE ATT&CK- en VirusTotal-links krijgen hun badge-uiterlijk via het href-voorvoegsel:
   zo verandert er niets aan de link zelf (zie New-SpoorReport.ps1/ConvertTo-SpoorAnalysisHtml.ps1
   voor de WHY achter het exacte, ongewijzigde <a>-formaat). */
a[href^="https://attack.mitre.org/"], a[href^="https://www.virustotal.com/"] {
  display: inline-block; font-family: var(--spoor-mono); font-size: 0.78rem;
  background: var(--spoor-surface-2); border: 1px solid var(--spoor-border); border-radius: 999px;
  padding: 0.1rem 0.6rem; text-decoration: none;
}
a[href^="https://attack.mitre.org/"]:hover, a[href^="https://www.virustotal.com/"]:hover { text-decoration: underline; }
details.spoor-bewijs { background: var(--spoor-surface-2); }
p.spoor-leeg { font-style: italic; color: var(--spoor-text-muted); background: var(--spoor-surface-2); border: 1px dashed var(--spoor-border); border-radius: 8px; padding: 0.6rem 1rem; }

/* -------------------------------------------------------------- Meldingen, details */
p.melding, p.fout, p.waarschuwing { padding: 0.6rem 0.9rem; border-radius: 8px; }
.waarschuwing { background: var(--spoor-waarschuwing-tint); border-left: 5px solid var(--spoor-waarschuwing-bg); font-weight: 700; }
p.fout { border-left: 5px solid var(--spoor-kritiek-bg); }
details { background: var(--spoor-surface); border: 1px solid var(--spoor-border); border-radius: var(--spoor-radius); padding: 0.5em 0.9em; margin: 0.6em 0; }
details summary { cursor: pointer; font-weight: 700; color: var(--spoor-accent); font-family: var(--spoor-sans); }

/* -------------------------------------------------------------- Tijdlijn: verticale lijn */
.tijdlijn-filters { display: flex; flex-wrap: wrap; gap: 1em; align-items: center; margin: 0.6em 0; padding: 0.7em 1em; background: var(--spoor-surface-2); border-radius: var(--spoor-radius); font-family: var(--spoor-sans); }
.tijdlijn-filters input, .tijdlijn-filters select { font-family: inherit; }
/* De tabel blijft een ECHTE <table> (het filterscriptje leest tabel.tBodies[0].rows en
   data-computer/data-source/data-marked, zie ConvertTo-SpoorTimelineHtml.ps1): enkel de
   OPMAAK verandert, via display, naar een verticale tijdlijn met een lijn + stip per regel. */
#spoor-tijdlijn { width: 100%; border: none; margin: 0 0 0 0.3rem; }
#spoor-tijdlijn thead { position: absolute; width: 1px; height: 1px; overflow: hidden; clip: rect(0 0 0 0); white-space: nowrap; border: 0; padding: 0; margin: -1px; }
#spoor-tijdlijn tbody { display: block; border-left: 2px solid var(--spoor-border); padding-left: 1.1rem; }
#spoor-tijdlijn tr { display: flex; flex-wrap: wrap; align-items: baseline; column-gap: 0.6rem; row-gap: 0.3rem; position: relative; padding: 0.55em 0; border-bottom: 1px dashed var(--spoor-border); }
#spoor-tijdlijn tr:last-child { border-bottom: none; }
#spoor-tijdlijn tr::before { content: ''; position: absolute; left: -1.5rem; top: 0.85em; width: 0.6rem; height: 0.6rem; border-radius: 50%; background: var(--spoor-border); border: 2px solid var(--spoor-bg); }
#spoor-tijdlijn tr.kritiek::before { background: var(--spoor-kritiek-bg); }
#spoor-tijdlijn tr.gewijzigd::before { background: var(--spoor-waarschuwing-bg); }
#spoor-tijdlijn tr.verdwenen::before { background: var(--spoor-info-bg); }
#spoor-tijdlijn td { display: block; border: none; padding: 0; background: none; font-family: var(--spoor-mono); font-size: 0.82rem; }
#spoor-tijdlijn td:nth-of-type(1) { order: 1; font-weight: 700; white-space: nowrap; }
#spoor-tijdlijn td:nth-of-type(2) { order: 2; color: var(--spoor-text-muted); font-size: 0.72rem; }
#spoor-tijdlijn td:nth-of-type(2):not(:empty)::before { content: '(oorspr. '; }
#spoor-tijdlijn td:nth-of-type(2):not(:empty)::after { content: ')'; }
#spoor-tijdlijn td:nth-of-type(7) { order: 3; }
#spoor-tijdlijn td:nth-of-type(7):empty { display: none; }
#spoor-tijdlijn td:nth-of-type(7):not(:empty) { display: inline-block; font-family: var(--spoor-sans); font-weight: 700; font-size: 0.66rem; text-transform: uppercase; letter-spacing: 0.02em; padding: 0.1rem 0.5rem; border-radius: 999px; background: var(--spoor-overgeslagen-bg); color: var(--spoor-overgeslagen-fg); }
#spoor-tijdlijn tr.kritiek td:nth-of-type(7):not(:empty) { background: var(--spoor-kritiek-bg); color: var(--spoor-kritiek-fg); }
#spoor-tijdlijn tr.gewijzigd td:nth-of-type(7):not(:empty) { background: var(--spoor-waarschuwing-bg); color: var(--spoor-waarschuwing-fg); }
#spoor-tijdlijn tr.verdwenen td:nth-of-type(7):not(:empty) { background: var(--spoor-info-bg); color: var(--spoor-info-fg); }
#spoor-tijdlijn td:nth-of-type(5) { order: 4; font-family: var(--spoor-sans); font-weight: 600; }
#spoor-tijdlijn td:nth-of-type(6) { order: 5; flex-basis: 100%; font-family: var(--spoor-sans); color: var(--spoor-text); }
#spoor-tijdlijn td:nth-of-type(3), #spoor-tijdlijn td:nth-of-type(4) {
  display: inline-block; font-family: var(--spoor-sans); font-size: 0.72rem; color: var(--spoor-text-muted);
  background: var(--spoor-surface-2); border: 1px solid var(--spoor-border); border-radius: 999px; padding: 0.05rem 0.55rem;
}
#spoor-tijdlijn td:nth-of-type(3) { order: 6; }
#spoor-tijdlijn td:nth-of-type(4) { order: 7; }
#spoor-tijdlijn td:nth-of-type(8) { order: 8; color: var(--spoor-text-muted); font-size: 0.72rem; }
#spoor-tijdlijn td:nth-of-type(8):empty { display: none; }

@media print {
  /* Een afdruk/PDF mag niet afhangen van het besturingssysteem van wie afdrukt: altijd het
     lichte kleurenschema, ongeacht @media (prefers-color-scheme: dark) hierboven. */
  :root {
    --spoor-bg: #ffffff; --spoor-surface: #ffffff; --spoor-surface-2: #f2f4f7; --spoor-border: #c7cdd6;
    --spoor-text: #1b1f24; --spoor-text-muted: #444c57; --spoor-accent: #1f4e79;
    --spoor-kritiek-bg: #b00020; --spoor-kritiek-fg: #ffffff; --spoor-kritiek-tint: #f9d7d7;
    --spoor-waarschuwing-bg: #8a4b00; --spoor-waarschuwing-fg: #ffffff; --spoor-waarschuwing-tint: #fbe4b8;
    --spoor-info-bg: #2c4a6e; --spoor-info-fg: #ffffff; --spoor-info-tint: #dbe6f0;
    --spoor-ok-bg: #1b7a3d; --spoor-ok-fg: #ffffff; --spoor-ok-tint: #d4efd9;
  }
  body { max-width: none; }
  /* Filters en de inhoudstafel hebben op papier geen zin (je kan er niet meer op klikken),
     en <details> is zonder JavaScript gewoon pure HTML/CSS: dit forceert de UA-stijl die de
     inhoud van een niet-opengeklapte <details> verbergt, zodat een afdruk/PDF altijd ALLES
     toont (point B3), ook de tijdlijn (die anders enkel via scrollen te zien is). */
  .tijdlijn-filters, .spoor-toc { display: none !important; }
  .spoor-kop { position: static; }
  details:not([open]) > *:not(summary) { display: block !important; }
  details summary { display: none; }
}
</style>
"@
    ConvertTo-Html -Head $head -Body $body | Set-Content -LiteralPath $rapportPad -Encoding utf8 -Confirm:$false -ErrorAction Stop
    Write-SpoorLog -Message "Rapport gemaakt: $rapportPad" -Level Info -Component 'Report'

    Get-Item -LiteralPath $rapportPad
}
