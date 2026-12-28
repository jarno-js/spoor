function Get-SpoorAccountName {
    <#
    .SYNOPSIS
        Geeft de naam van het lokale Spoor-account terug.

    .DESCRIPTION
        Initialize-SpoorClient.ps1 maakt op elke doel-pc een lokaal account aan (standaard
        'spoor-admin') om op af te stand te werken. Zijn aanmelding laat zelf ook sporen na
        (bv. zijn eigen profielmap, een OneDrive-autostart die erbij hoort): R1 en R2
        onderdrukken die EIGEN voetafdruk apart (zie Invoke-SpoorComputerAnalysis). De naam komt
        van de omgevingsvariabele SPOOR_ACCOUNT_NAME (gaat voor), anders SpoorAccount.Name uit de
        configuratie, en anders 'spoor-admin'.

    .PARAMETER Config
        De Spoor-configuratie (hashtable), bv. via Get-SpoorConfig.

    .EXAMPLE
        Get-SpoorAccountName -Config $config

        Geeft 'spoor-admin' terug, tenzij de configuratie of de omgeving iets anders opgeeft.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $Config
    )

    if ($env:SPOOR_ACCOUNT_NAME) {
        return $env:SPOOR_ACCOUNT_NAME
    }
    if ($Config.Contains('SpoorAccount') -and $Config.SpoorAccount.Contains('Name') -and $Config.SpoorAccount.Name) {
        return $Config.SpoorAccount.Name
    }
    return 'spoor-admin'
}
