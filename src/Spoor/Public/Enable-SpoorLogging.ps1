function Enable-SpoorLogging {
    <#
    .SYNOPSIS
        Zet logging aan op de doel-pc's (of lokaal), via lokaal beleid.

    .DESCRIPTION
        Generieke, omgeving-onafhankelijke functie: zoekt via Get-SpoorEnvironmentCommand de
        functie van de geconfigureerde omgeving op en geeft de resultaten terug. Elk resultaat
        krijgt het type 'Spoor.LoggingResult' (zie Spoor.Format.ps1xml): een kale aanroep
        toont daardoor een nette tabel, zonder dat deze functie zelf iets naar het scherm moet
        schrijven (zie Fix 8).

        -WhatIf en -Confirm worden doorgegeven aan de omgevingsfunctie, die PER INSTELLING
        vraagt/toont (audit-subcategorie, opdrachtregel, Script Block Logging, loggrootte): zo
        zie je op elke pc precies wat er zou wijzigen, in plaats van één algemene bevestiging.

    .PARAMETER ConfigPath
        Optioneel pad naar het configuratiebestand. Zie Get-SpoorConfig voor de zoekvolgorde.

    .PARAMETER ComputerName
        Enkel deze pc's. Standaard alle pc's uit de configuratie.

    .PARAMETER Local
        Zet logging aan op DEZE pc, zonder remoting.

    .EXAMPLE
        Enable-SpoorLogging

        Zet logging aan op alle pc's uit de configuratie.

    .EXAMPLE
        Enable-SpoorLogging -Local -WhatIf

        Toont wat er lokaal zou wijzigen, zonder iets aan te passen.
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Remote')]
    [OutputType([PSCustomObject])]
    # SupportsShouldProcess staat hier enkel om -WhatIf/-Confirm als parameter te aanvaarden en
    # door te geven; de ECHTE ShouldProcess (per instelling) gebeurt in de omgevingsfunctie die
    # hieronder via Get-SpoorEnvironmentCommand aangeroepen wordt (zie Enable-SpoorWorkgroupLogging).
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSShouldProcess', '', Justification = 'Pure doorgeef-functie; roept zelf geen systeemwijziging aan. De omgevingsfunctie die ze aanroept ondersteunt ShouldProcess wel degelijk, per instelling.')]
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
    $command = Get-SpoorEnvironmentCommand -Environment $config.Environment -Operation 'EnableLogging'

    $parameters = @{ Config = $config }
    if ($Local) {
        $parameters.Local = $true
    } elseif ($ComputerName) {
        $parameters.ComputerName = $ComputerName
    }
    # Enkel doorgeven als de gebruiker het expliciet opgaf: zo blijft de eigen (per instelling,
    # resp. ConfirmImpact High) standaardwerking van de omgevingsfunctie ongemoeid.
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
