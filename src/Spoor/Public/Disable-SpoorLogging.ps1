function Disable-SpoorLogging {
    <#
    .SYNOPSIS
        Draait Enable-SpoorLogging exact terug op de doel-pc's (of lokaal).

    .DESCRIPTION
        Generieke, omgeving-onafhankelijke functie: zoekt via Get-SpoorEnvironmentCommand de
        functie van de geconfigureerde omgeving op en geeft de resultaten terug. Elk resultaat
        krijgt het type 'Spoor.LoggingResult' (zie Spoor.Format.ps1xml): een kale aanroep
        toont daardoor een nette tabel, zonder dat deze functie zelf iets naar het scherm moet
        schrijven (zie Fix 8).

        -WhatIf en -Confirm worden doorgegeven aan de omgevingsfunctie (ConfirmImpact High: één
        duidelijke bevestiging per pc, dit is een alles-of-niets-bewerking).

    .PARAMETER ConfigPath
        Optioneel pad naar het configuratiebestand. Zie Get-SpoorConfig voor de zoekvolgorde.

    .PARAMETER ComputerName
        Enkel deze pc's. Standaard alle pc's uit de configuratie.

    .PARAMETER Local
        Draait logging op DEZE pc terug, zonder remoting.

    .EXAMPLE
        Disable-SpoorLogging -Local

        Draait de logging-instellingen van deze pc terug (vraagt bevestiging).
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High', DefaultParameterSetName = 'Remote')]
    [OutputType([PSCustomObject])]
    # Zie de uitleg bij Enable-SpoorLogging: pure doorgeef-functie, de echte ShouldProcess zit
    # in de omgevingsfunctie (Disable-SpoorWorkgroupLogging).
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSShouldProcess', '', Justification = 'Pure doorgeef-functie; roept zelf geen systeemwijziging aan. De omgevingsfunctie die ze aanroept ondersteunt ShouldProcess wel degelijk.')]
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
    $command = Get-SpoorEnvironmentCommand -Environment $config.Environment -Operation 'DisableLogging'

    $parameters = @{ Config = $config }
    if ($Local) {
        $parameters.Local = $true
    } elseif ($ComputerName) {
        $parameters.ComputerName = $ComputerName
    }
    if ($PSBoundParameters.ContainsKey('WhatIf')) {
        $parameters.WhatIf = $WhatIfPreference
    }
    if ($PSBoundParameters.ContainsKey('Confirm')) {
        $parameters.Confirm = $ConfirmPreference
    }

    $resultaten = & $command @parameters
    foreach ($resultaat in @($resultaten)) {
        $resultaat.PSObject.TypeNames.Insert(0, 'Spoor.LoggingResult')
    }
    $resultaten
}
