function Get-SpoorLoggingStatus {
    <#
    .SYNOPSIS
        Leest of de logging-instellingen van Enable-SpoorLogging aanstaan op de doel-pc's (of lokaal).

    .DESCRIPTION
        Generieke, omgeving-onafhankelijke functie: zoekt via Get-SpoorEnvironmentCommand de
        functie van de geconfigureerde omgeving op en geeft de resultaten terug. Elk resultaat
        krijgt het type 'Spoor.LoggingStatusResult' (zie Spoor.Format.ps1xml): een kale aanroep
        toont daardoor een nette tabel, zonder dat deze functie zelf iets naar het scherm moet
        schrijven (zie Fix 8). Wijzigt niets.

    .PARAMETER ConfigPath
        Optioneel pad naar het configuratiebestand. Zie Get-SpoorConfig voor de zoekvolgorde.

    .PARAMETER ComputerName
        Enkel deze pc's. Standaard alle pc's uit de configuratie.

    .PARAMETER Local
        Leest de logging-status van DEZE pc, zonder remoting.

    .EXAMPLE
        Get-SpoorLoggingStatus -Local

        Leest de logging-status van deze pc.
    #>
    [CmdletBinding(DefaultParameterSetName = 'Remote')]
    [OutputType([PSCustomObject])]
    param(
        [Parameter()]
        [string]
        $ConfigPath,

        [Parameter(ParameterSetName = 'Remote')]
        [ValidatePattern('^[A-Za-z0-9-]{1,15}$')]
        [string[]]
        $ComputerName,

        [Parameter(Mandatory, ParameterSetName = 'Local')]
        [switch]
        $Local
    )

    $InformationPreference = 'Continue'

    $config = Get-SpoorConfig -Path $ConfigPath
    Initialize-SpoorLog -Path $config.Logging.Path -Level $config.Logging.Level -RetentionDays $config.Logging.RetentionDays
    $command = Get-SpoorEnvironmentCommand -Environment $config.Environment -Operation 'GetLoggingStatus'

    $parameters = @{ Config = $config }
    if ($Local) {
        $parameters.Local = $true
    } elseif ($ComputerName) {
        $parameters.ComputerName = $ComputerName
    }

    $resultaten = & $command @parameters
    foreach ($resultaat in @($resultaten)) {
        $resultaat.PSObject.TypeNames.Insert(0, 'Spoor.LoggingStatusResult')
    }
    $resultaten
}
