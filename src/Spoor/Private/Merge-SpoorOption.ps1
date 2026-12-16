function Merge-SpoorOption {
    <#
    .SYNOPSIS
        Voegt de standaardopties van een bouwsteen samen met de configuratie.

    .DESCRIPTION
        Overschrijft per sleutel: wie één optie wijzigt, moet de andere niet herhalen. Werkt voor
        collectors (Collectors.Options) en voor regels (Rules.Options).

    .PARAMETER Default
        De DefaultOptions van de collector of regel.

    .PARAMETER Section
        Het deel van de configuratie (Collectors of Rules), met een optionele sleutel Options.

    .PARAMETER Name
        De naam van de collector of regel.

    .EXAMPLE
        Merge-SpoorOption -Default $regel.DefaultOptions -Section $config.Rules -Name $regel.Name

        Geeft de opties voor deze regel terug.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $Default,

        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $Section,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $Name
    )

    # Een kopie: anders zouden de standaardwaarden zelf mee wijzigen
    $opties = $Default.Clone()
    if ($Section.Contains('Options') -and $Section.Options.Contains($Name)) {
        $eigenOpties = $Section.Options[$Name]
        foreach ($sleutel in $eigenOpties.Keys) {
            $opties[$sleutel] = $eigenOpties[$sleutel]
        }
    }
    return $opties
}
