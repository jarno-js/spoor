function Get-SpoorClockOffset {
    <#
    .SYNOPSIS
        Berekent hoeveel de klok van een doel-pc afwijkt van die van de beheer-pc.

    .DESCRIPTION
        Zoekt in een envelop naar het afgesproken veld CurrentTimeUtc (zie Collectors/README.md)
        en vergelijkt het met het moment waarop de collector klaar was volgens de beheer-pc.
        Door naar een veld te kijken en niet naar een bepaalde collector, blijft de kern
        onafhankelijk van welke collectors er bestaan.

        WAAROM is dit nodig? De tijdlijn (een later deel) zet gebeurtenissen van meerdere pc's
        achter elkaar. Loopt de klok van PC-01 vijf minuten voor, dan lijkt wat daar gebeurde
        later dan het was, en kan het lijken alsof de aanval op een andere pc begon. Met de
        afwijking erbij kan dat gecorrigeerd worden.

    .PARAMETER Envelope
        Een resultaat van Invoke-SpoorCollectorRun.

    .EXAMPLE
        Get-SpoorClockOffset -Envelope $envelop

        Geeft bv. 75.2 terug: de doel-pc loopt 75 seconden voor. Geeft $null terug als de
        envelop geen CurrentTimeUtc bevat.
    #>
    [CmdletBinding()]
    [OutputType([double])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [PSCustomObject]
        $Envelope
    )

    # Expliciet InvariantCulture: zonder zou de landinstelling van Windows mee bepalen hoe de
    # tekst gelezen wordt.
    $cultuur = [System.Globalization.CultureInfo]::InvariantCulture

    foreach ($item in $Envelope.Data) {
        $veld = $item.PSObject.Properties['CurrentTimeUtc']
        if ($null -ne $veld -and $veld.Value) {
            $tijdDoelPc = [datetimeoffset]::Parse($veld.Value, $cultuur)
            $tijdBeheerPc = [datetimeoffset]::Parse($Envelope.EndedAt, $cultuur)
            # + 0.0 maakt van een afgeronde -0 een gewone 0
            return [math]::Round(($tijdDoelPc - $tijdBeheerPc).TotalSeconds, 1) + 0.0
        }
    }

    return $null
}
