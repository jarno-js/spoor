function Unregister-SpoorClient {
    <#
    .SYNOPSIS
        Verwijdert de registratie van een doel-pc van de beheer-pc.

    .DESCRIPTION
        Generieke, omgeving-onafhankelijke functie: zoekt via Get-SpoorEnvironmentCommand de
        functie van de geconfigureerde omgeving op en roept die aan. Vraagt standaard om een
        bevestiging. De doel-pc zelf wordt niet gewijzigd; voer daar nog Uninstall-SpoorClient.ps1 uit.

    .PARAMETER ConfigPath
        Optioneel pad naar het configuratiebestand. Zie Get-SpoorConfig voor de zoekvolgorde.

    .PARAMETER ComputerName
        De naam van de doel-pc.

    .EXAMPLE
        Unregister-SpoorClient -ComputerName 'PC-01'

        Verwijdert na bevestiging de registratie van PC-01.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    [OutputType([void])]
    param(
        [Parameter()]
        [string]
        $ConfigPath,

        [Parameter(Mandatory)]
        [ValidatePattern('^[A-Za-z0-9-]{1,15}$')]
        [string]
        $ComputerName
    )

    $InformationPreference = 'Continue'

    $config = Get-SpoorConfig -Path $ConfigPath
    Initialize-SpoorLog -Path $config.Logging.Path -Level $config.Logging.Level -RetentionDays $config.Logging.RetentionDays
    $environmentCommand = Get-SpoorEnvironmentCommand -Environment $config.Environment -Operation 'Unregister'

    if (-not $PSCmdlet.ShouldProcess($ComputerName, 'Registratie, credential en vertrouwd certificaat verwijderen')) {
        return
    }

    & $environmentCommand -Config $config -ComputerName $ComputerName -Confirm:$false
}
