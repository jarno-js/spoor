function Get-SpoorWorkgroupClientPath {
    <#
    .SYNOPSIS
        Geeft het pad van het registratiebestand van een doel-pc terug.

    .DESCRIPTION
        Legt op één plaats vast dat registraties bewaard worden als
        '<Output.Path>\Clients\<COMPUTERNAAM>.json'. Controleert niet of het bestand bestaat.

    .PARAMETER Config
        De Spoor-configuratie (hashtable), bv. via Get-SpoorConfig.

    .PARAMETER ComputerName
        De naam van de doel-pc.

    .EXAMPLE
        Get-SpoorWorkgroupClientPath -Config $config -ComputerName 'PC-01'

        Geeft bv. 'C:\Spoor\Output\Clients\PC-01.json' terug.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $Config,

        # Het patroon voorkomt ook dat een naam als '..\iets' buiten de map Clients\ zou wijzen
        [Parameter(Mandatory)]
        [ValidatePattern('^[A-Za-z0-9-]{1,15}$')]
        [string]
        $ComputerName
    )

    $clientsPad = Join-Path -Path $Config.Output.Path -ChildPath 'Clients'
    return (Join-Path -Path $clientsPad -ChildPath "$($ComputerName.ToUpperInvariant()).json")
}
