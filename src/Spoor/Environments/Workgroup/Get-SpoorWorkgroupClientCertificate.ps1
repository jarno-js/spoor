function Get-SpoorWorkgroupClientCertificate {
    <#
    .SYNOPSIS
        Leest winrm.cer van een doel-pc en controleert of het vertrouwd mag worden.

    .DESCRIPTION
        Het certificaat komt straks in de vertrouwde basiscertificaten van de beheer-pc. Dat
        is een gevoelige plaats, dus wordt het eerst gecontroleerd: de thumbprint moet
        overeenkomen met client-info.json, het mag niet vervallen zijn, de Subject moet de
        computernaam zijn, en het mag geen certificaat zijn waarmee ANDERE certificaten
        uitgegeven kunnen worden (een certificaatautoriteit).

        De thumbprintcontrole ontdekt een beschadigd of los vervangen bestand. Wie de hele
        USB-stick in handen heeft, kan beide bestanden aanpassen: bewaar die dus zorgvuldig.

    .PARAMETER Path
        Pad naar winrm.cer.

    .PARAMETER ComputerName
        De naam van de doel-pc.

    .PARAMETER ExpectedThumbprint
        De thumbprint uit client-info.json.

    .EXAMPLE
        Get-SpoorWorkgroupClientCertificate -Path 'E:\SpoorClient\Registrations\PC-01\winrm.cer' -ComputerName 'PC-01' -ExpectedThumbprint $info.Thumbprint

        Geeft het gecontroleerde certificaat terug, of gooit een fout met de reden van de weigering.
    #>
    [CmdletBinding()]
    [OutputType([System.Security.Cryptography.X509Certificates.X509Certificate2])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $Path,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $ComputerName,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $ExpectedThumbprint
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "winrm.cer ontbreekt in de registratiemap. Voer Initialize-SpoorClient.ps1 opnieuw uit op $ComputerName."
    }

    try {
        # Convert-Path: .NET kent de huidige map van PowerShell niet en heeft een volledig pad nodig
        $certificaat = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new((Convert-Path -LiteralPath $Path))
    } catch {
        throw "winrm.cer is geen leesbaar certificaat: $($_.Exception.Message)"
    }

    if ($certificaat.Thumbprint -ne $ExpectedThumbprint) {
        throw "Geweigerd: de thumbprint van winrm.cer ($($certificaat.Thumbprint)) is niet dezelfde als in client-info.json ($ExpectedThumbprint). Mogelijk is er met de bestanden geknoeid. Voer Initialize-SpoorClient.ps1 opnieuw uit op $ComputerName."
    }
    if ($certificaat.NotAfter -le (Get-Date)) {
        throw "Geweigerd: het certificaat van $ComputerName is vervallen op $($certificaat.NotAfter.ToString('yyyy-MM-dd')). Voer Initialize-SpoorClient.ps1 opnieuw uit op die pc."
    }
    if ($certificaat.Subject -ne "CN=$ComputerName") {
        throw "Geweigerd: het certificaat is uitgegeven voor '$($certificaat.Subject)' in plaats van 'CN=$ComputerName'."
    }

    # Mag dit certificaat enkel voor TLS-authenticatie dienen, en niet als uitgever van andere
    # certificaten? Een vervalst CA-certificaat in de vertrouwde basiscertificaten zou een
    # aanvaller toelaten zich als eender welke website of pc voor te doen.
    # Client Authentication is ook toegelaten: Windows voegt dat zelf toe bij
    # New-SelfSignedCertificate -Type SSLServerAuthentication.
    $serverAuthenticatie = '1.3.6.1.5.5.7.3.1'
    $clientAuthenticatie = '1.3.6.1.5.5.7.3.2'
    $doeleinden = @()
    $isUitgever = $false
    foreach ($extensie in $certificaat.Extensions) {
        if ($extensie -is [System.Security.Cryptography.X509Certificates.X509EnhancedKeyUsageExtension]) {
            $doeleinden = @($extensie.EnhancedKeyUsages | ForEach-Object { $_.Value })
        } elseif ($extensie -is [System.Security.Cryptography.X509Certificates.X509BasicConstraintsExtension]) {
            $isUitgever = $isUitgever -or $extensie.CertificateAuthority
        } elseif ($extensie -is [System.Security.Cryptography.X509Certificates.X509KeyUsageExtension]) {
            $isUitgever = $isUitgever -or $extensie.KeyUsages.HasFlag([System.Security.Cryptography.X509Certificates.X509KeyUsageFlags]::KeyCertSign)
        }
    }
    $andereDoeleinden = @($doeleinden | Where-Object { $_ -notin @($serverAuthenticatie, $clientAuthenticatie) })
    if ($isUitgever -or $serverAuthenticatie -notin $doeleinden -or $andereDoeleinden.Count -gt 0) {
        throw "Geweigerd: het certificaat van $ComputerName mag voor meer dienen dan een beveiligde verbinding (TLS), of net niet voor Server Authentication. Dit is niet het certificaat dat Initialize-SpoorClient.ps1 aanmaakt."
    }

    return $certificaat
}
