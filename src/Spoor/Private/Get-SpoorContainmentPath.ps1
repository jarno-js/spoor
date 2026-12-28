function Get-SpoorContainmentPath {
    <#
    .SYNOPSIS
        Geeft het pad van het quarantaine-registratiebestand van een pc terug.

    .DESCRIPTION
        Legt op één plaats vast dat quarantaineregistraties bewaard worden als
        '<Output.Path>\Containment\<COMPUTERNAAM>.json'. Generiek (geen omgeving): in
        tegenstelling tot Get-SpoorWorkgroupClientPath hoort dit bij de kern, want
        Invoke-SpoorContainment/Undo-SpoorContainment/Get-SpoorContainmentStatus kennen zelf
        geen specifieke omgeving. Controleert niet of het bestand bestaat.

    .PARAMETER Config
        De Spoor-configuratie (hashtable), bv. via Get-SpoorConfig.

    .PARAMETER ComputerName
        De naam van de pc.

    .EXAMPLE
        Get-SpoorContainmentPath -Config $config -ComputerName 'PC-01'

        Geeft bv. 'C:\Spoor\Output\Containment\PC-01.json' terug.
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

    $containmentPad = Join-Path -Path $Config.Output.Path -ChildPath 'Containment'
    return (Join-Path -Path $containmentPad -ChildPath "$($ComputerName.ToUpperInvariant()).json")
}
