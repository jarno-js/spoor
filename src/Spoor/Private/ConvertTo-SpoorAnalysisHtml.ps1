function ConvertTo-SpoorAnalysisHtml {
    <#
    .SYNOPSIS
        Maakt het risiconiveau en de stukken 'Bevindingen', 'Onderdrukte meldingen' en 'Regels' van
        het rapport, voor één pc.

    .DESCRIPTION
        Leest analysis.json. Ontbreekt dat bestand, dan is er niet geanalyseerd en staat dat er ook.
        Alle waarden worden HTML-encoded: een aanvaller kiest zelf de naam van zijn bestand, en
        die naam komt in dit rapport terecht.

    .PARAMETER Path
        De map van de pc in de run.

    .EXAMPLE
        ConvertTo-SpoorAnalysisHtml -Path "$runMap\PC-01"

        Geeft de HTML terug, in stukken.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $Path
    )

    $maxBevindingen = 200
    $codeer = { param($Waarde) [System.Net.WebUtility]::HtmlEncode("$Waarde") }
    # De opmaak komt enkel uit deze vaste lijst, nooit rechtstreeks uit het bestand
    $klassen = @{ 'Kritiek' = 'kritiek'; 'Waarschuwing' = 'gewijzigd'; 'Info' = 'verdwenen'; 'Geen bevindingen' = 'ok' }
    $klasse = { param($Ernst) if ($klassen.ContainsKey("$Ernst")) { $klassen["$Ernst"] } else { 'overgeslagen' } }

    $bestand = Join-Path -Path $Path -ChildPath 'analysis.json'
    if (-not (Test-Path -LiteralPath $bestand -PathType Leaf)) {
        '<p>Niet geanalyseerd: er is geen analysis.json voor deze pc.</p>'
        return
    }
    try {
        $analyse = Get-Content -LiteralPath $bestand -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
    } catch {
        "<p class=""fout"">$(& $codeer "analysis.json kon niet gelezen worden: $($_.Exception.Message)")</p>"
        return
    }

    "<p class=""risico $(& $klasse $analyse.Severity)"">Risiconiveau: $(& $codeer $analyse.Severity)</p>"

    '<h3>Bevindingen</h3>'
    $bevindingen = @($analyse.Findings)
    if ($bevindingen.Count -eq 0) {
        '<p>Geen bevindingen. Kijk bij Regels na of alle regels uitgevoerd zijn.</p>'
    }
    if ($bevindingen.Count -gt $maxBevindingen) {
        "<p>Enkel de eerste $maxBevindingen van de $($bevindingen.Count) worden getoond. Alles staat in analysis.json.</p>"
    }
    $regelNamen = @{}
    foreach ($regel in $analyse.RuleResults) {
        $regelNamen[$regel.Id] = "$($regel.Id) $($regel.DisplayName)"
    }

    # Deel 10: per bevinding (via SubjectKey) het VirusTotal-rapport tonen, ook als dat geen
    # signaal opleverde (bv. 0 detecties): de onderzoeker mag dat gewoon te zien krijgen.
    $vtRapportPerSleutel = @{}
    if ($null -ne $analyse.PSObject.Properties['VirusTotal'] -and $null -ne $analyse.VirusTotal) {
        foreach ($rapport in @($analyse.VirusTotal.Reports)) {
            $vtRapportPerSleutel["$($rapport.SubjectKey)"] = $rapport
        }
    }

    # Kritiek staat al bovenaan: zo sorteert Merge-SpoorSignal
    foreach ($bevinding in ($bevindingen | Select-Object -First $maxBevindingen)) {
        $regels = foreach ($id in $bevinding.Rules) {
            if ($regelNamen.ContainsKey($id)) { $regelNamen[$id] } else { $id }
        }
        $links = foreach ($techniek in $bevinding.MitreAttack) {
            # Enkel een echte techniek-id mag in een link
            if ($techniek -cmatch '^T\d{4}(\.\d{3})?$') {
                "<a href=""https://attack.mitre.org/techniques/$($techniek.Replace('.', '/'))/"">$techniek</a>"
            } else {
                & $codeer $techniek
            }
        }
        '<div class="bevinding">'
        "<p class=""spoor-bevinding-kop""><span class=""ernst $(& $klasse $bevinding.Severity)"">$(& $codeer $bevinding.Severity)</span> <strong>$(& $codeer $bevinding.Subject)</strong></p>"
        "<p class=""spoor-bevinding-meta"">Regels: $(& $codeer ($regels -join ', ')). Score: $(& $codeer $bevinding.Score). ATT&amp;CK: $($links -join ', '). Id: $(& $codeer $bevinding.FindingId).</p>"
        $bevindingSleutel = $(if ($null -ne $bevinding.PSObject.Properties['SubjectKey']) { "$($bevinding.SubjectKey)" } else { $null })
        if ($bevindingSleutel -and $vtRapportPerSleutel.ContainsKey($bevindingSleutel)) {
            $vtRapport = $vtRapportPerSleutel[$bevindingSleutel]
            $vtTekst = switch ("$($vtRapport.Status)") {
                'Gevonden' { "$($vtRapport.Malicious)/$($vtRapport.Malicious + $vtRapport.Suspicious + $vtRapport.Harmless + $vtRapport.Undetected) antivirusprogramma's" }
                'Onbekend' { 'onbekend bij VirusTotal' }
                default { 'kon niet opgevraagd worden' }
            }
            # Enkel een https-link opnemen als href; de link wordt door Spoor zelf opgebouwd
            # (https://www.virustotal.com/gui/file/<hash>), maar wordt hier toch nog gecontroleerd
            # voor het in een href terechtkomt, net als bij de MITRE ATT&CK-links hierboven.
            $vtLink = "$($vtRapport.Link)"
            $vtLinkHtml = if ($vtLink -match '^https://') { "<a href=""$(& $codeer $vtLink)"">$(& $codeer $vtLink)</a>" } else { & $codeer $vtLink }
            "<p class=""spoor-vt"">VirusTotal: $(& $codeer $vtTekst) ($vtLinkHtml)</p>"
        }
        foreach ($advies in $bevinding.Recommendations) {
            "<p>Aanbeveling: $(& $codeer $advies)</p>"
        }
        # Bewijsdetails ingeklapt: de signalen zijn het "waarom" achter een bevinding, nuttig om
        # na te kijken maar niet nodig om in één oogopslag te zien wat er aan de hand is. <details>
        # is pure HTML (zie New-SpoorReport voor de WHY): zonder JavaScript blijft dit gewoon een
        # gewone, opengeklapte lijst, en @media print klapt ze bij het afdrukken altijd open.
        "<details class=""spoor-bewijs""><summary>Bewijs ($($bevinding.Signals.Count) $(if (@($bevinding.Signals).Count -eq 1) { 'signaal' } else { 'signalen' }))</summary><ul>"
        foreach ($signaal in $bevinding.Signals) {
            "<li>$(& $codeer "$($signaal.RuleId) (gewicht $($signaal.Weight)): $($signaal.Title). $($signaal.Detail)")</li>"
        }
        '</ul></details>'
        '</div>'
    }

    # WAAROM tonen wat onderdrukt is? Een te ruime uitzondering kan een echte aanval verbergen.
    # Zo ziet ook iemand die de configuratie niet kent, wat er weggelaten is en waarom.
    '<h3>Onderdrukte meldingen</h3>'
    $onderdrukt = @($analyse.Suppressed)
    "<p>$($onderdrukt.Count) melding(en) onderdrukt door de allowlist.</p>"
    if ($onderdrukt.Count -gt 0) {
        $rijen = foreach ($groep in ($onderdrukt | Group-Object -Property { $_.Allowlist | ConvertTo-Json -Compress })) {
            $uitzondering = $groep.Group[0].Allowlist
            [PSCustomObject]@{
                'Aantal'       = $groep.Count
                'Uitzondering' = @($uitzondering.PSObject.Properties | Where-Object { $_.Name -ne 'Reason' } | Sort-Object -Property Name | ForEach-Object { "$($_.Name): $($_.Value -join ', ')" }) -join '; '
                'Reden'        = $groep.Group[0].Reason
                'Meldingen'    = @($groep.Group | Select-Object -First 20 | ForEach-Object { "$($_.Signal.RuleId) $($_.Signal.SubjectKey)" }) -join '; '
            }
        }
        ConvertTo-SpoorHtmlTable -InputObject $rijen -Property 'Aantal', 'Uitzondering', 'Reden', 'Meldingen'
    }

    '<h3>Regels</h3>'
    $uitslagen = @($analyse.RuleResults)
    if ($uitslagen.Count -eq 0) {
        '<p>Er zijn geen regels ingeschakeld (Rules.Enabled).</p>'
        return
    }
    foreach ($regel in ($uitslagen | Where-Object { $_.Status -eq 'Overgeslagen' })) {
        "<p class=""overgeslagen melding"">$(& $codeer "Regel $($regel.Id) overgeslagen: $($regel.Reason)")</p>"
    }
    $rijen = foreach ($regel in $uitslagen) {
        [PSCustomObject]@{
            'Id' = $regel.Id; 'Regel' = $regel.DisplayName; 'Status' = $regel.Status
            'Signalen' = $regel.SignalCount; 'Duur (ms)' = $regel.DurationMs; 'Opmerking' = $regel.Reason
        }
    }
    $tabel = ConvertTo-SpoorHtmlTable -InputObject $rijen -Property 'Id', 'Regel', 'Status', 'Signalen', 'Duur (ms)', 'Opmerking'
    foreach ($woord in @('OK', 'Fout', 'Overgeslagen')) {
        $tabel = $tabel.Replace("<td>$woord</td>", "<td class=""$($woord.ToLowerInvariant())"">$woord</td>")
    }
    $tabel
}
