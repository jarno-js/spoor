function Get-SpoorCollectorOption {
    <#
    .SYNOPSIS
        Bepaalt de opties waarmee een collector uitgevoerd wordt.

    .DESCRIPTION
        Vertrekt van de DefaultOptions van de collector en overschrijft per sleutel met
        Collectors.Options.<Naam> uit de configuratie. Wie één optie wijzigt, moet de andere
        dus niet herhalen.

    .PARAMETER Collector
        Een collector van Get-SpoorCollector.

    .PARAMETER Config
        De Spoor-configuratie (hashtable), bv. via Get-SpoorConfig.

    .EXAMPLE
        Get-SpoorCollectorOption -Collector $collector -Config $config

        Geeft bv. @{ IncludeHashes = $false; IncludeOwner = $true } terug.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [PSCustomObject]
        $Collector,

        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $Config
    )

    # Een kopie: anders zouden de standaardwaarden van de collector zelf mee wijzigen
    $opties = $Collector.DefaultOptions.Clone()

    if ($Config.Contains('Collectors') -and $Config.Collectors.Contains('Options') -and $Config.Collectors.Options.Contains($Collector.Name)) {
        $eigenOpties = $Config.Collectors.Options[$Collector.Name]
        foreach ($sleutel in $eigenOpties.Keys) {
            $opties[$sleutel] = $eigenOpties[$sleutel]
        }
    }

    return $opties
}
