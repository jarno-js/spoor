function New-SpoorClientPackage {
    <#
    .SYNOPSIS
        Maakt het installatiepakket voor de doel-pc's van de geconfigureerde omgeving.

    .DESCRIPTION
        Generieke, omgeving-onafhankelijke functie: haalt de configuratie op (via
        -ConfigPath, of de normale zoekvolgorde van Get-SpoorConfig) en zoekt via
        Get-SpoorEnvironmentCommand de functie op die de operatie 'NewClientPackage'
        aanbiedt voor de geconfigureerde omgeving (bv. New-SpoorWorkgroupClientPackage
        voor de omgeving 'Workgroup'), en roept die aan. De kern van Spoor kent zo nooit
        de details van een specifieke omgeving.

    .PARAMETER ConfigPath
        Optioneel pad naar het configuratiebestand. Zie Get-SpoorConfig voor de
        standaard-zoekvolgorde wanneer dit niet opgegeven is.

    .PARAMETER Destination
        De map waarin het clientpakket aangemaakt wordt (bv. een USB-stick).

    .PARAMETER Force
        Overschrijft een bestaand clientpakket (eerdere onboardingresultaten blijven behouden).

    .EXAMPLE
        New-SpoorClientPackage -Destination 'D:\'

        Maakt het clientpakket van de geconfigureerde omgeving aan op 'D:\'.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([void])]
    param(
        [Parameter()]
        [string]
        $ConfigPath,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $Destination,

        [Parameter()]
        [switch]
        $Force
    )

    # Zodat de gebruiker de Info-berichten van Write-SpoorLog over het verloop ziet,
    # zonder de voorkeur van de rest van de sessie te beïnvloeden ($InformationPreference
    # wordt hier enkel lokaal in deze functie gewijzigd).
    $InformationPreference = 'Continue'

    $config = Get-SpoorConfig -Path $ConfigPath

    $environmentCommand = Get-SpoorEnvironmentCommand -Environment $config.Environment -Operation 'NewClientPackage'

    if (-not $PSCmdlet.ShouldProcess($Destination, 'Clientpakket van de geconfigureerde omgeving aanmaken')) {
        return
    }

    & $environmentCommand -Config $config -Destination $Destination -Force:$Force -Confirm:$false
}
