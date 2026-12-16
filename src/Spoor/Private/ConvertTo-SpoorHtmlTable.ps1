function ConvertTo-SpoorHtmlTable {
    <#
    .SYNOPSIS
        Zet objecten om naar een veilige HTML-tabel.

    .DESCRIPTION
        Alle tekst wordt HTML-encoded: < wordt &lt; enz. De gegevens komen van pc's die
        misschien gehackt zijn. Een aanvaller kiest zelf hoe zijn proces heet en welke command
        line het heeft. Staat daar <script>...</script> in, dan zou de browser van de
        onderzoeker die code anders UITVOEREN in plaats van tonen.

        ConvertTo-Html codeert de waarden zelf, maar NIET de kolomkoppen. Ook de namen van
        eigenschappen komen van de doel-pc, dus die codeert deze functie.

    .PARAMETER InputObject
        De objecten, één per rij.

    .PARAMETER Property
        Welke eigenschappen als kolommen getoond worden, in deze volgorde. Een eigenschap die
        niet bestaat, geeft lege cellen.

    .EXAMPLE
        ConvertTo-SpoorHtmlTable -InputObject $processen -Property 'ProcessId', 'Name'

        Geeft één tekenreeks met <table>...</table> terug.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [object[]]
        $InputObject,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string[]]
        $Property
    )

    $rijen = foreach ($item in $InputObject) {
        $rij = [ordered]@{}
        foreach ($naam in $Property) {
            $waarde = $null
            $eigenschap = $item.PSObject.Properties[$naam]
            if ($null -ne $eigenschap) {
                $waarde = $eigenschap.Value
            }

            $tekst = "$waarde"
            if ($waarde -is [datetime]) {
                # ConvertFrom-Json maakt van ISO-datums een DateTime. Altijd hetzelfde formaat
                # tonen, los van de landinstelling van de beheer-pc.
                $tekst = $waarde.ToUniversalTime().ToString('yyyy-MM-dd HH:mm:ss', [System.Globalization.CultureInfo]::InvariantCulture) + ' UTC'
            } elseif ($waarde -is [array] -or $waarde -is [System.Management.Automation.PSCustomObject]) {
                $tekst = $waarde | ConvertTo-Json -Depth 4 -Compress
            }
            $rij[[System.Net.WebUtility]::HtmlEncode($naam)] = $tekst
        }
        [PSCustomObject]$rij
    }

    return (($rijen | ConvertTo-Html -Fragment) -join "`n")
}
