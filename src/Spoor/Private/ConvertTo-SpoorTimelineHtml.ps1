function ConvertTo-SpoorTimelineHtml {
    <#
    .SYNOPSIS
        Maakt het tijdlijn-stuk van het rapport (deel 12), met filters en zoeken.

    .DESCRIPTION
        Geeft TWEE dingen terug: de HTML (Html) en de tekst van het ene inline scriptje dat de
        filters laat werken (ScriptText). New-SpoorReport neemt ScriptText letterlijk op in een
        <script>-element EN berekent er de SHA-256-hash van voor de Content-Security-Policy (zie
        New-SpoorReport voor de volledige WHY-uitleg). Daarom geeft deze functie de scripttekst
        apart terug in plaats van ze er zelf al in te zetten: zo kan de hash nooit per ongeluk
        over een ANDERE tekst berekend worden dan wat uiteindelijk in de pagina staat.

        Zonder JavaScript (CSP-weigering, of uitgezet in de browser) blijft gewoon de VOLLEDIGE,
        ongefilterde tabel zichtbaar: de filters zijn <select>/<input>-elementen die zonder
        scriptje niets doen, maar de tabel zelf staat er altijd, helemaal.

        Elke rij krijgt data-computer/data-source/data-marked-attributen: het scriptje filtert
        daarop, in plaats van op de (HTML-encoded, dus niet woordelijk vergelijkbare) celtekst.

    .PARAMETER Timeline
        Het resultaat van Get-SpoorTimeline.

    .EXAMPLE
        ConvertTo-SpoorTimelineHtml -Timeline (Get-SpoorTimeline -RunPath $run.Path)
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [PSCustomObject]
        $Timeline
    )

    $codeer = { param($Waarde) [System.Net.WebUtility]::HtmlEncode("$Waarde") }
    $html = [System.Collections.Generic.List[string]]::new()

    $html.Add('<h2>Tijdlijn</h2>')
    $vensterTekst = "Venster: de laatste $($Timeline.TimelineDays) dag(en)."
    if ($Timeline.FindingsOnly) {
        $vensterTekst += ' Enkel items die bij een bevinding horen.'
    }
    if ($Timeline.Truncated) {
        $vensterTekst += " Enkel de $($Timeline.Items.Count) meest recente van de $($Timeline.TotalCount) regels worden getoond (maximum bereikt)."
    }
    $html.Add("<p>$(& $codeer $vensterTekst)</p>")

    # Het scriptje moet ALTIJD meekomen, ook als er niets te tonen is: het staat los van de
    # inhoud (CSP-hash blijft dan gewoon kloppen, het doet enkel niets op een lege tabel).
    $scriptText = @'
(function () {
    var tabel = document.getElementById('spoor-tijdlijn');
    if (!tabel || !tabel.tBodies.length) { return; }
    var rijen = Array.prototype.slice.call(tabel.tBodies[0].rows);
    var pcSelect = document.getElementById('spoor-tl-pc');
    var bronSelect = document.getElementById('spoor-tl-bron');
    var enkelBevindingen = document.getElementById('spoor-tl-bevindingen');
    var zoekVeld = document.getElementById('spoor-tl-zoek');
    var telling = document.getElementById('spoor-tl-telling');

    function filterRijen() {
        var pc = pcSelect ? pcSelect.value : '';
        var bron = bronSelect ? bronSelect.value : '';
        var enkel = enkelBevindingen ? enkelBevindingen.checked : false;
        var zoek = zoekVeld ? zoekVeld.value.toLowerCase() : '';
        var zichtbaarAantal = 0;
        for (var i = 0; i < rijen.length; i++) {
            var rij = rijen[i];
            var zichtbaar = true;
            if (pc && rij.getAttribute('data-computer') !== pc) { zichtbaar = false; }
            if (zichtbaar && bron && rij.getAttribute('data-source') !== bron) { zichtbaar = false; }
            if (zichtbaar && enkel && rij.getAttribute('data-marked') !== '1') { zichtbaar = false; }
            if (zichtbaar && zoek && rij.textContent.toLowerCase().indexOf(zoek) === -1) { zichtbaar = false; }
            rij.style.display = zichtbaar ? '' : 'none';
            if (zichtbaar) { zichtbaarAantal++; }
        }
        if (telling) { telling.textContent = zichtbaarAantal + ' van ' + rijen.length + ' regel(s) getoond.'; }
    }

    if (pcSelect) { pcSelect.addEventListener('change', filterRijen); }
    if (bronSelect) { bronSelect.addEventListener('change', filterRijen); }
    if (enkelBevindingen) { enkelBevindingen.addEventListener('change', filterRijen); }
    if (zoekVeld) { zoekVeld.addEventListener('input', filterRijen); }
    filterRijen();
})();
'@

    if ($Timeline.Items.Count -eq 0) {
        $html.Add('<p>Geen tijdlijnregels binnen dit venster.</p>')
        return [PSCustomObject]@{ Html = ($html -join "`n"); ScriptText = $scriptText }
    }

    $computers = @($Timeline.Items.ComputerName | Sort-Object -Unique)
    $bronnen = @($Timeline.Items.Source | Sort-Object -Unique)

    $html.Add('<div class="tijdlijn-filters">')
    $html.Add('<label>Pc: <select id="spoor-tl-pc"><option value="">Alle pc''s</option>' + (($computers | ForEach-Object { "<option value=""$(& $codeer $_)"">$(& $codeer $_)</option>" }) -join '') + '</select></label>')
    $html.Add('<label>Bron: <select id="spoor-tl-bron"><option value="">Alle bronnen</option>' + (($bronnen | ForEach-Object { "<option value=""$(& $codeer $_)"">$(& $codeer $_)</option>" }) -join '') + '</select></label>')
    $html.Add('<label><input type="checkbox" id="spoor-tl-bevindingen"> Enkel bevindingen</label>')
    $html.Add('<label>Zoeken: <input type="text" id="spoor-tl-zoek" placeholder="zoeken in de tijdlijn..."></label>')
    $html.Add('<span id="spoor-tl-telling"></span>')
    $html.Add('</div>')

    $html.Add('<table id="spoor-tijdlijn"><thead><tr><th>Tijd (UTC, gecorrigeerd)</th><th>Oorspronkelijke tijd</th><th>Pc</th><th>Bron</th><th>Label</th><th>Omschrijving</th><th>Ernst</th><th>Regels</th></tr></thead><tbody>')
    foreach ($item in $Timeline.Items) {
        $ernstKlasse = ''
        switch ("$($item.Severity)") {
            'Kritiek' { $ernstKlasse = ' kritiek' }
            'Waarschuwing' { $ernstKlasse = ' gewijzigd' }
            'Info' { $ernstKlasse = ' verdwenen' }
        }
        $gemarkeerd = $(if ($item.Marked) { '1' } else { '0' })
        $html.Add("<tr class=""tijdlijnregel$ernstKlasse"" data-computer=""$(& $codeer $item.ComputerName)"" data-source=""$(& $codeer $item.Source)"" data-marked=""$gemarkeerd"">")
        $html.Add("<td>$(& $codeer $item.TimeUtc)</td>")
        $html.Add("<td>$(& $codeer $item.OriginalTime)</td>")
        $html.Add("<td>$(& $codeer $item.ComputerName)</td>")
        $html.Add("<td>$(& $codeer $item.Source)</td>")
        $html.Add("<td>$(& $codeer $item.Label)</td>")
        $html.Add("<td>$(& $codeer $item.Summary)</td>")
        $html.Add("<td>$(& $codeer $item.Severity)</td>")
        $html.Add("<td>$(& $codeer (($item.RuleIds) -join ', '))</td>")
        $html.Add('</tr>')
    }
    $html.Add('</tbody></table>')

    return [PSCustomObject]@{ Html = ($html -join "`n"); ScriptText = $scriptText }
}
