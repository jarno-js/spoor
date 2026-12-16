function Get-SpoorWorkgroupVaultName {
    <#
    .SYNOPSIS
        Geeft de naam van de SecretManagement-kluis uit de configuratie terug.

    .DESCRIPTION
        De sleutel Secrets.VaultName is optioneel. Deze functie legt de standaardwaarde
        ('Spoor') op één plaats vast, zodat alle functies gegarandeerd dezelfde kluis gebruiken.

    .PARAMETER Config
        De Spoor-configuratie (hashtable), bv. via Get-SpoorConfig.

    .EXAMPLE
        Get-SpoorWorkgroupVaultName -Config $config

        Geeft 'Spoor' terug als de configuratie geen Secrets.VaultName bevat.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $Config
    )

    if ($Config.Contains('Secrets') -and $Config.Secrets.Contains('VaultName')) {
        return $Config.Secrets.VaultName
    }
    return 'Spoor'
}
