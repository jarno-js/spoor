function Test-SpoorConnection {
    <#
    .SYNOPSIS
        Test de verbinding met de doel-pc's.

    .DESCRIPTION
        Generieke, omgeving-onafhankelijke functie: zoekt via Get-SpoorEnvironmentCommand de
        functie van de geconfigureerde omgeving op en geeft de resultaten terug. Elk resultaat
        krijgt het type 'Spoor.ConnectionResult' (zie Spoor.Format.ps1xml): een kale aanroep
        toont daardoor een nette tabel, zonder dat deze functie zelf iets naar het scherm moet
        schrijven (en dus zonder dat het resultaat TWEE keer getoond wordt, zie Fix 8).

    .PARAMETER ConfigPath
        Optioneel pad naar het configuratiebestand. Zie Get-SpoorConfig voor de zoekvolgorde.

    .PARAMETER ComputerName
        Enkel deze pc's testen. Standaard alle pc's uit de configuratie.

    .EXAMPLE
        Test-SpoorConnection

        Test alle pc's uit de configuratie.

    .EXAMPLE
        Test-SpoorConnection -ComputerName 'PC-01' | Where-Object Status -eq 'Fout'

        Test enkel PC-01 en toont het resultaat enkel als er iets mis is.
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

    $config = Get-SpoorConfig -Path $ConfigPath
    Initialize-SpoorLog -Path $config.Logging.Path -Level $config.Logging.Level -RetentionDays $config.Logging.RetentionDays
    $environmentCommand = Get-SpoorEnvironmentCommand -Environment $config.Environment -Operation 'TestConnection'

    $parameters = @{ Config = $config }
    if ($ComputerName) {
        $parameters.ComputerName = $ComputerName
    }
    $resultaten = & $environmentCommand @parameters
    foreach ($resultaat in @($resultaten)) {
        $resultaat.PSObject.TypeNames.Insert(0, 'Spoor.ConnectionResult')
    }
    $resultaten
}
