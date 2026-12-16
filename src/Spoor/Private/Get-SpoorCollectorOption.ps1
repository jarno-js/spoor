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

    $sectie = @{}
    if ($Config.Contains('Collectors')) {
        $sectie = $Config.Collectors
    }
    return Merge-SpoorOption -Default $Collector.DefaultOptions -Section $sectie -Name $Collector.Name
}
