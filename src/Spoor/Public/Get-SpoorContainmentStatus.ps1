function Get-SpoorContainmentStatus {
    <#
    .SYNOPSIS
        Leest of één of meerdere pc's geïsoleerd zijn.

    .DESCRIPTION
        Generieke, omgeving-onafhankelijke functie: zoekt via Get-SpoorEnvironmentCommand de
        functie van de geconfigureerde omgeving op (operatie 'GetIsolationStatus') en geeft de
        resultaten terug. Wijzigt niets.

        Een fout bij één pc (bv. niet bereikbaar) houdt de andere pc's niet tegen.

    .PARAMETER ConfigPath
        Optioneel pad naar het configuratiebestand. Zie Get-SpoorConfig voor de zoekvolgorde.

    .PARAMETER ComputerName
        Enkel deze pc's. Standaard alle pc's uit de configuratie.

    .EXAMPLE
        Get-SpoorContainmentStatus

        Toont de isolatiestatus van alle pc's uit de configuratie.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter()]
        [string]
        $ConfigPath,

        [Parameter()]
        [ValidatePattern('^[A-Za-z0-9-]{1,15}$')]
        [string[]]
        $ComputerName
    )

    $InformationPreference = 'Continue'

    $config = Get-SpoorConfig -Path $ConfigPath
    Initialize-SpoorLog -Path $config.Logging.Path -Level $config.Logging.Level -RetentionDays $config.Logging.RetentionDays
    $command = Get-SpoorEnvironmentCommand -Environment $config.Environment -Operation 'GetIsolationStatus'

    $parameters = @{ Config = $config }
    if ($ComputerName) {
        $parameters.ComputerName = $ComputerName
    }

    $resultaten = & $command @parameters
    foreach ($resultaat in @($resultaten)) {
        $resultaat.PSObject.TypeNames.Insert(0, 'Spoor.ContainmentStatusResult')
        $resultaat
    }
}
