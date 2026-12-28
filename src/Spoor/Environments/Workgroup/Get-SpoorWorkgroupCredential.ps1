function Get-SpoorWorkgroupCredential {
    <#
    .SYNOPSIS
        Haalt de credentials van meerdere doel-pc's in één keer uit de kluis.

    .DESCRIPTION
        Bestaat specifiek voor parallel verzamelen (deel 9, Invoke-SpoorCollection): ALLE
        credentials worden hier, in de HOOFDTHREAD, in één keer opgehaald, zodat
        SecretStore hoogstens één keer om het kluiswachtwoord vraagt (bij elke losse
        Get-Secret-aanroep zou dat kunnen gebeuren). De credentials worden daarna aan elke
        thread meegegeven (New-SpoorWorkgroupSession -Credential); een thread zelf roept
        NOOIT Get-Secret aan. Een prompt van SecretStore in een achtergrondthread zou
        onzichtbaar blijven hangen: er is daar niemand om op te antwoorden.

        Een pc die niet geregistreerd is of waarvan de credential niet in de kluis staat,
        krijgt Status 'Fout' en Credential $null; dat houdt de andere pc's niet tegen.

    .PARAMETER Config
        De Spoor-configuratie (hashtable), bv. via Get-SpoorConfig.

    .PARAMETER ComputerName
        De namen van de doel-pc's.

    .EXAMPLE
        Get-SpoorWorkgroupCredential -Config $config -ComputerName 'PC-01', 'PC-02'

        Geeft per pc de ComputerName, Credential, Status en Message terug.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $Config,

        [Parameter(Mandatory)]
        [ValidatePattern('^[A-Za-z0-9-]{1,15}$')]
        [string[]]
        $ComputerName
    )

    $kluisNaam = Get-SpoorWorkgroupVaultName -Config $Config

    foreach ($naam in $ComputerName) {
        $credential = $null
        $status = 'OK'
        $melding = ''
        try {
            $registratie = Get-SpoorWorkgroupClientRegistration -Config $Config -ComputerName $naam
            if ($null -eq $registratie -or -not (Test-SpoorWorkgroupSecret -VaultName $kluisNaam -ComputerName $naam)) {
                throw "$naam is niet geregistreerd, voer Register-SpoorClient uit."
            }
            $credential = Get-Secret -Name "Spoor-$naam" -Vault $kluisNaam -ErrorAction Stop
        } catch {
            $status = 'Fout'
            $melding = $_.Exception.Message
            Write-SpoorLog -Message "Credential voor $naam kon niet opgehaald worden: $melding" -Level Warning -ComputerName $naam -Component 'Environment:Workgroup'
        }

        [PSCustomObject]@{
            ComputerName = $naam
            Credential   = $credential
            Status       = $status
            Message      = $melding
        }
    }
}
