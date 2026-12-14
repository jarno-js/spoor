function Get-SpoorWorkgroupManagementCertificate {
    <#
    .SYNOPSIS
        Geeft het versleutelingscertificaat van de beheer-pc terug, en maakt het indien nodig aan.

    .DESCRIPTION
        Zoekt in Cert:\CurrentUser\My naar een certificaat met FriendlyName
        'Spoor Management Encryption'. Bestaat het niet, of verloopt het binnen 30 dagen,
        dan wordt een nieuw certificaat aangemaakt.

        Het certificaat is van het type DocumentEncryptionCert: dat is het certificaattype
        dat Protect-CmsMessage (en Unprotect-CmsMessage) vereisen om berichten — zoals het
        wachtwoord van spoor-admin dat in deel 3 ontsleuteld wordt — te versleutelen. De
        private sleutel wordt aangemaakt met -KeyExportPolicy NonExportable: die sleutel
        kan dus nooit van deze beheer-pc gehaald worden, ook niet per ongeluk. Dat is net
        de garantie achter het ontwerp: enkel DEZE beheer-pc kan een met dit certificaat
        versleuteld wachtwoord ooit weer leesbaar maken.

    .EXAMPLE
        Get-SpoorWorkgroupManagementCertificate

        Geeft het bestaande (of nieuw aangemaakte) beheercertificaat terug.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([System.Security.Cryptography.X509Certificates.X509Certificate2])]
    param()

    $friendlyName = 'Spoor Management Encryption'

    $certificaat = Get-ChildItem -Path 'Cert:\CurrentUser\My' |
        Where-Object { $_.FriendlyName -eq $friendlyName } |
        Sort-Object -Property NotAfter -Descending |
        Select-Object -First 1

    $verlooptBinnenkort = $null -ne $certificaat -and $certificaat.NotAfter -lt (Get-Date).AddDays(30)

    if ($null -eq $certificaat -or $verlooptBinnenkort) {
        if ($PSCmdlet.ShouldProcess('Cert:\CurrentUser\My', "Nieuw beheercertificaat '$friendlyName' aanmaken")) {
            $certificaatParameters = @{
                Type              = 'DocumentEncryptionCert'
                Subject           = 'CN=Spoor Management'
                FriendlyName      = $friendlyName
                KeyExportPolicy   = 'NonExportable'
                KeyLength         = 3072
                NotAfter          = (Get-Date).AddYears(3)
                CertStoreLocation = 'Cert:\CurrentUser\My'
            }
            $certificaat = New-SelfSignedCertificate @certificaatParameters
            Write-SpoorLog -Message "Nieuw beheercertificaat '$friendlyName' aangemaakt, geldig tot $($certificaat.NotAfter)." -Level Info -Component 'Environment:Workgroup'
        }
    }

    return $certificaat
}
