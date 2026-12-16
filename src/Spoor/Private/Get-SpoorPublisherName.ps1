function Get-SpoorPublisherName {
    <#
    .SYNOPSIS
        Haalt de naam van de uitgever (CN en O) uit het veld Signer.

    .DESCRIPTION
        Signer is ofwel een volledige naam uit het certificaat (CN="Anthropic, PBC", O=...), ofwel
        enkel de naam zelf. Beide komen voor, afhankelijk van de collector.

    .PARAMETER Signer
        De waarde van het veld Signer.

    .EXAMPLE
        Get-SpoorPublisherName -Signer 'CN=Microsoft Windows, O=Microsoft Corporation, C=US'

        Geeft 'Microsoft Windows' en 'Microsoft Corporation' terug.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter()]
        [AllowNull()]
        [AllowEmptyString()]
        [string]
        $Signer
    )

    if ([string]::IsNullOrWhiteSpace($Signer)) {
        return
    }
    if ($Signer -notmatch '^[A-Za-z0-9.]+=') {
        $Signer
        return
    }
    # Elk onderdeel na elkaar lezen (\G), aanhalingstekens inbegrepen. Gewoon zoeken naar 'O=' zou
    # ook tekst BINNEN een ander veld vinden: OU="x, O=Microsoft Corporation".
    foreach ($deel in [regex]::Matches($Signer, '\G(?:^|,\s*)([A-Za-z0-9.]+)=(?:"((?:[^"]|"")*)"|([^,"]*))')) {
        if ($deel.Groups[1].Value -in @('CN', 'O')) {
            ($deel.Groups[2].Value + $deel.Groups[3].Value).Replace('""', '"').Trim()
        }
    }
}
