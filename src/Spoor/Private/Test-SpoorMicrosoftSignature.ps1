function Test-SpoorMicrosoftSignature {
    <#
    .SYNOPSIS
        Controleert of een programma een geldige handtekening van Microsoft heeft.

    .DESCRIPTION
        Spoor voert externe tools als administrator uit, ook op andere pc's. Daarom moet vaststaan
        dat het bestand echt van Microsoft komt en sindsdien niet gewijzigd is. Status 'Valid'
        alleen is niet genoeg: ook malware is soms geldig ondertekend, maar dan door iemand anders.

    .PARAMETER Path
        Het bestand.

    .EXAMPLE
        Test-SpoorMicrosoftSignature -Path '.\Tools\autorunsc64.exe'

        Geeft $true of $false terug.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $Path
    )

    $handtekening = Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction Stop
    if ("$($handtekening.Status)" -ne 'Valid' -or $null -eq $handtekening.SignerCertificate) {
        return $false
    }
    # De volledige naam vergelijken en niet zoeken in de tekst van het onderwerp: anders zou
    # ook 'Niet Microsoft Corporation BV' goedgekeurd worden
    return $handtekening.SignerCertificate.GetNameInfo([System.Security.Cryptography.X509Certificates.X509NameType]::SimpleName, $false) -ceq 'Microsoft Corporation'
}
