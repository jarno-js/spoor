function Get-SpoorLatestRunPath {
    <#
    .SYNOPSIS
        Zoekt de meest recente verzamelrun die een bepaalde pc bevat.

    .DESCRIPTION
        Doorzoekt '<Output.Path>\Collections\' (de mapnamen beginnen met een tijdstip,
        'yyyyMMdd-HHmmss_...') op volgorde, nieuwste eerst, en geeft de eerste run terug die een
        submap '<PC>\collection.json' heeft. Geeft $null terug als er geen enkele run met die pc
        bestaat (bv. nog nooit verzameld), zodat de aanroeper dat stil kan overslaan in plaats
        van te crashen.

    .PARAMETER Config
        De Spoor-configuratie (hashtable), bv. via Get-SpoorConfig.

    .PARAMETER ComputerName
        De naam van de pc.

    .EXAMPLE
        Get-SpoorLatestRunPath -Config $config -ComputerName 'PC-01'
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $Config,

        [Parameter(Mandatory)]
        [ValidatePattern('^[A-Za-z0-9-]{1,15}$')]
        [string]
        $ComputerName
    )

    $collectionsPad = Join-Path -Path $Config.Output.Path -ChildPath 'Collections'
    if (-not (Test-Path -LiteralPath $collectionsPad -PathType Container)) {
        return $null
    }

    $runMappen = Get-ChildItem -LiteralPath $collectionsPad -Directory -ErrorAction SilentlyContinue | Sort-Object -Property Name -Descending
    foreach ($runMap in $runMappen) {
        $collectionBestand = Join-Path -Path (Join-Path -Path $runMap.FullName -ChildPath $ComputerName) -ChildPath 'collection.json'
        if (Test-Path -LiteralPath $collectionBestand -PathType Leaf) {
            return $runMap.FullName
        }
    }
    return $null
}
