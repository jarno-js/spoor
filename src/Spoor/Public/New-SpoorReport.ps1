function New-SpoorReport {
    <#
    .SYNOPSIS
        Maakt een eenvoudig HTML-rapport van een verzamelrun.

    .DESCRIPTION
        Leest de JSON-bestanden in de run-map en maakt report.html: per pc de status van elke
        collector en de klokafwijking, en per collector een tabel met de gegevens. Alles staat
        in één bestand, zonder JavaScript en zonder externe bestanden: het rapport is ook op een
        pc zonder internet te lezen en verraadt niemand dat het geopend wordt.

        Bovenaan per pc staan het risiconiveau en de bevindingen uit analysis.json.

        De kern kent geen enkele collector bij naam. Welke kolommen er getoond worden, staat in
        de Collector.psd1 van elke collector (ReportProperties en ReportMaxRows).

        Het rapport moet gemaakt worden VOOR het verzegelen, zodat het mee in het manifest komt.

    .PARAMETER Path
        De run-map, bv. '.\Output\Collections\20261216-104800_596f5d1d'.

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
        $Path
    )

    $run = Get-SpoorRunInfo -Path $Path
    if (Test-Path -LiteralPath (Join-Path -Path $run.Path -ChildPath 'manifest.json')) {
        throw "Spoor: '$($run.Path)' is al verzegeld. Een nieuw rapport zou het bewijspakket wijzigen."
    }
    $rapportPad = Join-Path -Path $run.Path -ChildPath 'report.html'
    if (-not $PSCmdlet.ShouldProcess($rapportPad, 'Rapport maken')) {
        return
    }

    $collectors = @(Get-SpoorCollector)
    $body = [System.Collections.Generic.List[string]]::new()
    # Kort, omdat ELKE waarde die niet via ConvertTo-SpoorHtmlTable gaat, hierdoor moet
    $codeer = { param($Waarde) [System.Net.WebUtility]::HtmlEncode("$Waarde") }

    $body.Add('<h1>Spoor - rapport van een verzamelrun</h1>')
    $body.Add('<p class="waarschuwing">Dit rapport kan gevoelige gegevens bevatten (bv. wachtwoorden in command lines). Deel het enkel met bevoegde personen.</p>')

    $kop = [PSCustomObject]@{
        'Run'         = $run.RunId
        'Gestart'     = @($run.Computers.StartedAt | Sort-Object)[0]
        'Onderzoeker' = Get-SpoorExaminer
        'Beheer-pc'   = $run.Computers[0].ManagementHost.ComputerName
        "Aantal pc's" = $run.Computers.Count
    }
    $body.Add((ConvertTo-SpoorHtmlTable -InputObject $kop -Property @($kop.PSObject.Properties.Name)))

    foreach ($computer in $run.Computers) {
        $body.Add("<h2>$(& $codeer $computer.ComputerName)</h2>")

        $klok = 'onbekend (geen collector gaf de tijd door)'
        if ($null -ne $computer.ClockOffsetSeconds) {
            $seconden = ([double]$computer.ClockOffsetSeconds).ToString('0.0', [System.Globalization.CultureInfo]::InvariantCulture)
            $klok = "$seconden seconden (positief = deze pc loopt voor op de beheer-pc)"
        }
        $body.Add("<p>Status: <strong>$(& $codeer $computer.Status)</strong>. Klokafwijking: $(& $codeer $klok).</p>")
        if ($computer.Message) {
            $body.Add("<p class=""fout"">$(& $codeer $computer.Message)</p>")
        }

        foreach ($deel in (ConvertTo-SpoorAnalysisHtml -Path (Join-Path -Path $run.Path -ChildPath $computer.ComputerName))) {
            $body.Add($deel)
        }
        foreach ($deel in (ConvertTo-SpoorBaselineHtml -Path (Join-Path -Path $run.Path -ChildPath $computer.ComputerName))) {
            $body.Add($deel)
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
        $body.Add('<h3>Verzamelde sporen</h3>')
        $body.Add($statusTabel)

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
            $body.Add("<h3>$(& $codeer "$($item.CollectorId) - $titel")</h3>")

            try {
                $bestand = Join-Path -Path (Join-Path -Path $run.Path -ChildPath $computer.ComputerName) -ChildPath $bestandsnaam
                $data = @((Get-Content -LiteralPath $bestand -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop).Data | Where-Object { $null -ne $_ })
            } catch {
                # Eén onleesbaar bestand mag niet het hele rapport tegenhouden
                $body.Add("<p class=""fout"">$(& $codeer "$bestandsnaam kon niet gelezen worden: $($_.Exception.Message)")</p>")
                continue
            }

            if ($data.Count -eq 0) {
                $body.Add('<p>Geen gegevens.</p>')
                continue
            }
            if ($kolommen.Count -eq 0) {
                $kolommen = @($data[0].PSObject.Properties.Name | Select-Object -First 8)
            }
            $getoond = @($data | Select-Object -First $maxRijen)
            $body.Add("<p>$($getoond.Count) van de $($data.Count) rij(en) getoond. Alle gegevens staan in $(& $codeer "$($computer.ComputerName)/$bestandsnaam").</p>")
            $body.Add((ConvertTo-SpoorHtmlTable -InputObject $getoond -Property $kolommen))
        }
    }

    # De Content-Security-Policy is een tweede verdedigingslinie: zelfs als er ergens een
    # waarde niet gecodeerd zou zijn, weigert de browser scripts en externe bestanden.
    $head = @"
<meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
<title>Spoor - rapport</title>
<style>
body { font-family: 'Segoe UI', sans-serif; margin: 2em; color: #222; }
h2 { border-bottom: 2px solid #1f4e79; margin-top: 2em; }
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
</style>
"@
    ConvertTo-Html -Head $head -Body $body | Set-Content -LiteralPath $rapportPad -Encoding utf8 -Confirm:$false -ErrorAction Stop
    Write-SpoorLog -Message "Rapport gemaakt: $rapportPad" -Level Info -Component 'Report'

    Get-Item -LiteralPath $rapportPad
}
