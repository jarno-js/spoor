function Get-SpoorVirusTotalApiKey {
    <#
    .SYNOPSIS
        Leest de VirusTotal-API-sleutel uit haar omgevingsvariabele.

    .DESCRIPTION
        De sleutel staat bewust NOOIT in het configuratiebestand (dat kan in Git belanden of
        gedeeld worden): enkel de NAAM van de omgevingsvariabele (VirusTotal.ApiKeyEnvVar) staat
        in de configuratie. Deze functie geeft de waarde terug aan de aanroeper en logt ze zelf
        nergens; de aanroeper mag dat ook niet doen (zie Rules/README.md-achtige afspraak:
        geen geheimen in logs of foutmeldingen).

    .PARAMETER Config
        De Spoor-configuratie.

    .EXAMPLE
        Get-SpoorVirusTotalApiKey -Config $config

        Geeft de sleutel terug, of $null als de omgevingsvariabele ontbreekt of leeg is.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $Config
    )

    $naam = 'SPOOR_VT_APIKEY'
    if ($Config.Contains('VirusTotal') -and $null -ne $Config.VirusTotal -and $Config.VirusTotal.Contains('ApiKeyEnvVar') -and $Config.VirusTotal.ApiKeyEnvVar) {
        $naam = $Config.VirusTotal.ApiKeyEnvVar
    }

    $waarde = [System.Environment]::GetEnvironmentVariable($naam)
    if ([string]::IsNullOrWhiteSpace($waarde)) {
        return $null
    }
    return $waarde
}
