function Add-SpoorCustodyEntry {
    <#
    .SYNOPSIS
        Voegt een regel toe aan de bewijsketen (chain of custody) van een run-map.

    .DESCRIPTION
        custody.jsonl legt vast wie wanneer wat met het bewijs deed. Eén JSON-object per regel
        (JSON Lines): zo kan er een regel bijkomen zonder de vorige te herschrijven.

        Dit bestand moet na het verzegelen nog kunnen groeien, want ook elke controle hoort
        erin. Daarom staat het NIET in manifest.json: anders zou de eerste controle het pakket
        al als gewijzigd laten lijken. Het gevolg is dat custody.jsonl zelf niet door een hash
        beschermd is; het is een logboek, geen bewijs.

    .PARAMETER Path
        De run-map.

    .PARAMETER Action
        Wat er gebeurde, bv. 'Verzegeld' of 'Gecontroleerd'.

    .PARAMETER ManifestSha256
        De hash van manifest.json op dat moment. Zo is achteraf te zien over welke versie van
        het manifest de regel gaat.

    .PARAMETER Comment
        Extra uitleg, bv. het resultaat van een controle.

    .EXAMPLE
        Add-SpoorCustodyEntry -Path $runMap -Action 'Verzegeld' -ManifestSha256 $hash

        Voegt een regel toe aan custody.jsonl.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $Path,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $Action,

        [Parameter()]
        [string]
        $ManifestSha256,

        [Parameter()]
        [string]
        $Comment
    )

    [PSCustomObject]@{
        Timestamp      = [datetime]::UtcNow.ToString('o')
        Action         = $Action
        Examiner       = Get-SpoorExaminer
        ManagementHost = $env:COMPUTERNAME
        ManifestSha256 = $ManifestSha256
        Comment        = $Comment
    } | ConvertTo-Json -Compress | Add-Content -LiteralPath (Join-Path -Path $Path -ChildPath 'custody.jsonl') -Encoding utf8 -ErrorAction Stop
}
