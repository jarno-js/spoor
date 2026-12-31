function Test-SpoorGuiRequiredText {
    <#
    .SYNOPSIS
        Zegt of een verplicht tekstveld van de GUI echt ingevuld is.

    .DESCRIPTION
        Hulpfunctie voor velden die niet leeg mogen blijven (bv. de verplichte reden bij
        Invoke-SpoorContainment -Isolate): wit-ruimte-only telt NIET als ingevuld, zodat een
        gebruiker een paar spaties niet als geldige reden kan doorklikken.

    .PARAMETER Value
        De ingevoerde tekst.

    .EXAMPLE
        Test-SpoorGuiRequiredText -Value '   '

        Geeft $false terug.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter()]
        [AllowNull()]
        [AllowEmptyString()]
        [string]
        $Value
    )

    return (-not [string]::IsNullOrWhiteSpace($Value))
}
