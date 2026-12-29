function ConvertTo-SpoorBaselineHtml {
    <#
    .SYNOPSIS
        Maakt het stuk 'Verschillen met de baseline' van het rapport, voor één pc.

    .DESCRIPTION
        Leest baseline-diff.json. Ontbreekt dat bestand, dan is er niet vergeleken. Alle waarden
        worden HTML-encoded, want ze komen van de doel-pc (zie ConvertTo-SpoorHtmlTable).

    .PARAMETER Path
        De map van de pc in de run.

    .EXAMPLE
        ConvertTo-SpoorBaselineHtml -Path "$runMap\PC-01"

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

    $maxRijen = 200
    '<h3>Verschillen met de baseline</h3>'

    $bestand = Join-Path -Path $Path -ChildPath 'baseline-diff.json'
    if (-not (Test-Path -LiteralPath $bestand -PathType Leaf)) {
        '<p>Geen baseline: er is niet vergeleken.</p>'
        return
    }
    try {
        $vergelijking = Get-Content -LiteralPath $bestand -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        if ($vergelijking.Status -ne 'OK') {
            throw $vergelijking.Message
        }
    } catch {
        "<p class=""fout"">$([System.Net.WebUtility]::HtmlEncode($_.Exception.Message))</p>"
        return
    }

    $verschillen = @($vergelijking.Changes)
    $aantallen = foreach ($soort in @('Nieuw', 'Gewijzigd', 'Verdwenen')) {
        "${soort}: $(@($verschillen | Where-Object { $_.ChangeType -eq $soort }).Count)"
    }
    "<p>$($aantallen -join ', ').</p>"
    foreach ($item in $vergelijking.Skipped) {
        "<p class=""fout"">$([System.Net.WebUtility]::HtmlEncode("$($item.CollectorName) is niet vergeleken: $($item.Reason)."))</p>"
    }
    if ($verschillen.Count -eq 0) {
        '<p class="spoor-leeg">Geen baselineverschillen gevonden.</p>'
        return
    }
    if ($verschillen.Count -gt $maxRijen) {
        "<p>Enkel de eerste $maxRijen worden getoond. Alles staat in baseline-diff.json.</p>"
    }

    # Nieuw staat al bovenaan: zo sorteert Get-SpoorBaselineComparison
    $rijen = foreach ($verschil in ($verschillen | Select-Object -First $maxRijen)) {
        [PSCustomObject]@{
            'Verschil'  = $verschil.ChangeType
            'Collector' = $verschil.CollectorName
            'Item'      = $verschil.Summary
            'Wijziging' = @($verschil.Changes | ForEach-Object { "$($_.Property): '$($_.Before)' -> '$($_.After)'" }) -join '; '
        }
    }
    $tabel = ConvertTo-SpoorHtmlTable -InputObject $rijen -Property 'Verschil', 'Collector', 'Item', 'Wijziging'
    foreach ($woord in @('Nieuw', 'Gewijzigd', 'Verdwenen')) {
        $tabel = $tabel.Replace("<td>$woord</td>", "<td class=""$($woord.ToLowerInvariant())"">$woord</td>")
    }
    $tabel
}
