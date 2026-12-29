function ConvertTo-SpoorCustodyHtml {
    <#
    .SYNOPSIS
        Maakt het stuk 'Bewijsketen en integriteit' van het rapport (deel 12).

    .DESCRIPTION
        Leest manifest.json en custody.jsonl als ze al bestaan. Bij een gewone run (via
        Invoke-SpoorCollection) bestaat geen van beide nog: dit rapport wordt net gemaakt VOOR
        het verzegelen (zie New-SpoorReport). Dat is geen fout, en wordt ook zo gemeld: enkel
        daarna, bij een latere controle (Test-SpoorEvidencePackage) of een handmatig nieuw
        rapport op een reeds verzegelde run (wat New-SpoorReport zelf weigert), zou hier al iets
        staan.

    .PARAMETER Path
        De run-map.

    .EXAMPLE
        ConvertTo-SpoorCustodyHtml -Path $run.Path
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $Path
    )

    $codeer = { param($Waarde) [System.Net.WebUtility]::HtmlEncode("$Waarde") }
    '<h2>Bewijsketen en integriteit</h2>'

    $manifestPad = Join-Path -Path $Path -ChildPath 'manifest.json'
    if (-not (Test-Path -LiteralPath $manifestPad -PathType Leaf)) {
        '<p>Deze run is nog niet verzegeld: er is nog geen manifest en geen bewijsketen. Dat gebeurt automatisch na dit rapport.</p>'
        return
    }

    try {
        $hash = (Get-FileHash -LiteralPath $manifestPad -Algorithm SHA256 -ErrorAction Stop).Hash
        "<p>Verzegeld. Hash van manifest.json: <code>$(& $codeer $hash)</code>. Vergelijk deze met de apart genoteerde hash om te bewijzen dat er sindsdien niets gewijzigd is.</p>"
    } catch {
        "<p class=""fout"">manifest.json kon niet gelezen worden: $(& $codeer $_.Exception.Message)</p>"
    }

    $custodyPad = Join-Path -Path $Path -ChildPath 'custody.jsonl'
    if (-not (Test-Path -LiteralPath $custodyPad -PathType Leaf)) {
        '<p>Nog geen regels in de bewijsketen.</p>'
        return
    }

    $regels = @(
        Get-Content -LiteralPath $custodyPad -ErrorAction SilentlyContinue | ForEach-Object {
            try { $_ | ConvertFrom-Json -ErrorAction Stop } catch { $null }
        } | Where-Object { $null -ne $_ }
    )
    if ($regels.Count -eq 0) {
        '<p>Nog geen (leesbare) regels in de bewijsketen.</p>'
        return
    }

    $rijen = foreach ($regel in $regels) {
        [PSCustomObject]@{
            'Tijdstip (UTC)' = $regel.Timestamp
            'Actie'          = $regel.Action
            'Onderzoeker'    = $regel.Examiner
            'Beheer-pc'      = $regel.ManagementHost
            'Hash manifest'  = $regel.ManifestSha256
            'Opmerking'      = $regel.Comment
        }
    }
    ConvertTo-SpoorHtmlTable -InputObject $rijen -Property 'Tijdstip (UTC)', 'Actie', 'Onderzoeker', 'Beheer-pc', 'Hash manifest', 'Opmerking'
}
