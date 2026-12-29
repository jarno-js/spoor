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

    $body.Add('<h1>Spoor - rapport van een verzamelrun</h1>')
    $body.Add('<p class="waarschuwing">Dit rapport kan gevoelige gegevens bevatten (bv. wachtwoorden in command lines). Deel het enkel met bevoegde personen.</p>')

    # --------------------------------------------------------------- 1. Samenvatting
    $body.Add((ConvertTo-SpoorSummaryHtml -Run $run -OutputPath $outputPath))

    # --------------------------------------------------------------- 2. Bevindingen per pc
    $body.Add('<h2>Bevindingen</h2>')
    foreach ($computer in $run.Computers) {
        $body.Add("<h3>$(& $codeer $computer.ComputerName)</h3>")
        foreach ($deel in (ConvertTo-SpoorAnalysisHtml -Path (Join-Path -Path $run.Path -ChildPath $computer.ComputerName))) {
            $body.Add($deel)
        }
    }

    # --------------------------------------------------------------- 3. Baselineverschillen
    $body.Add('<h2>Verschillen met de baseline</h2>')
    foreach ($computer in $run.Computers) {
        $body.Add("<h3>$(& $codeer $computer.ComputerName)</h3>")
        foreach ($deel in (ConvertTo-SpoorBaselineHtml -Path (Join-Path -Path $run.Path -ChildPath $computer.ComputerName))) {
            $body.Add($deel)
        }
    }

    # --------------------------------------------------------------- 4. Tijdlijn
    $tijdlijn = Get-SpoorTimeline -RunPath $run.Path -TimelineDays $TimelineDays -TimelineFindingsOnly:$TimelineFindingsOnly
    $tijdlijnHtml = ConvertTo-SpoorTimelineHtml -Timeline $tijdlijn
    $body.Add($tijdlijnHtml.Html)

    # --------------------------------------------------------------- 5. Ruwe gegevens per collector (ingeklapt)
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

    # --------------------------------------------------------------- 6. Bewijsketen en integriteit
    $body.Add((ConvertTo-SpoorCustodyHtml -Path $run.Path))

    # --------------------------------------------------------------- 7. Verzamelfouten/overgeslagen collectors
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
body { font-family: 'Segoe UI', sans-serif; margin: 2em; color: #222; }
h2 { border-bottom: 2px solid #1f4e79; margin-top: 2em; }
h3 { margin-top: 1.5em; }
table { border-collapse: collapse; margin: 0.5em 0 1.5em; font-size: 0.85em; }
th, td { border: 1px solid #ccc; padding: 4px 8px; text-align: left; vertical-align: top; overflow-wrap: anywhere; min-width: 3em; }
th { background: #1f4e79; color: #fff; }
tr:nth-child(even) { background: #f5f5f5; }
.ok { background: #d5f0d5; }
.fout { background: #f8d0d0; }
.overgeslagen, .gewijzigd { background: #fde9c0; }
.nieuw { background: #f8d0d0; }
.verdwenen { background: #dde6f0; }
.kritiek { background: #b00020; color: #fff; }
.risico { font-size: 1.2em; font-weight: bold; padding: 8px 12px; }
.bevinding { border: 1px solid #ccc; border-left: 5px solid #1f4e79; padding: 4px 12px; margin: 0.8em 0; overflow-wrap: anywhere; }
.ernst { padding: 2px 8px; font-weight: bold; }
p.melding, p.fout, p.waarschuwing { padding: 8px 12px; }
.waarschuwing { background: #fff3cd; border-left: 5px solid #d39e00; font-weight: bold; }
details { border: 1px solid #ccc; border-radius: 4px; padding: 0.4em 0.8em; margin: 0.6em 0; }
details summary { cursor: pointer; font-weight: bold; color: #1f4e79; }
.tijdlijn-filters { display: flex; flex-wrap: wrap; gap: 1em; align-items: center; margin: 0.6em 0; padding: 0.6em; background: #f0f4f8; border-radius: 4px; }
.tijdlijnregel.kritiek td { background: #f8d0d0; }
.tijdlijnregel.gewijzigd td { background: #fde9c0; }
@media print {
  /* Filters hebben op papier geen zin (je kan er niet meer op klikken), en <details> is
     zonder JavaScript gewoon pure HTML/CSS: dit forceert de UA-stijl die de inhoud van een
     niet-opengeklapte <details> verbergt, zodat een afdruk/PDF altijd ALLES toont (point B3). */
  .tijdlijn-filters { display: none !important; }
  details:not([open]) > *:not(summary) { display: block !important; }
  details summary { display: none; }
}
</style>
"@
    ConvertTo-Html -Head $head -Body $body | Set-Content -LiteralPath $rapportPad -Encoding utf8 -Confirm:$false -ErrorAction Stop
    Write-SpoorLog -Message "Rapport gemaakt: $rapportPad" -Level Info -Component 'Report'

    Get-Item -LiteralPath $rapportPad
}
