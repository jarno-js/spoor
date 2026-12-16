function New-SpoorSession {
    <#
    .SYNOPSIS
        Opent een PowerShell-sessie naar één of meerdere geregistreerde doel-pc's.

    .DESCRIPTION
        Generieke, omgeving-onafhankelijke functie: zoekt via Get-SpoorEnvironmentCommand de
        functie van de geconfigureerde omgeving op en geeft de geopende PSSession-objecten
        terug. Een pc die niet lukt, geeft een niet-stoppende fout; de andere gaan door.
        Sluit sessies na gebruik met Remove-PSSession.

    .PARAMETER ConfigPath
        Optioneel pad naar het configuratiebestand. Zie Get-SpoorConfig voor de zoekvolgorde.

    .PARAMETER ComputerName
        Eén of meerdere namen van geregistreerde pc's.

    .EXAMPLE
        $sessie = New-SpoorSession -ComputerName 'PC-01'
        Enter-PSSession -Session $sessie

        Opent een sessie naar PC-01 en werkt er interactief in.
    #>
    [CmdletBinding()]
    [OutputType([System.Management.Automation.Runspaces.PSSession])]
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Een sessie openen wijzigt niets blijvend, net zoals New-PSSession zelf geen -WhatIf kent.')]
    param(
        [Parameter()]
        [string]
        $ConfigPath,

        [Parameter(Mandatory)]
        [ValidatePattern('^[A-Za-z0-9-]{1,15}$')]
        [string[]]
        $ComputerName
    )

    $InformationPreference = 'Continue'

    $config = Get-SpoorConfig -Path $ConfigPath
    Initialize-SpoorLog -Path $config.Logging.Path -Level $config.Logging.Level -RetentionDays $config.Logging.RetentionDays
    $environmentCommand = Get-SpoorEnvironmentCommand -Environment $config.Environment -Operation 'NewSession'

    & $environmentCommand -Config $config -ComputerName $ComputerName
}
