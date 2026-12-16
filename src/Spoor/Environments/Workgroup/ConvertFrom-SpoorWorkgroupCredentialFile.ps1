function ConvertFrom-SpoorWorkgroupCredentialFile {
    <#
    .SYNOPSIS
        Ontsleutelt credential.cms van een doel-pc tot een PSCredential.

    .DESCRIPTION
        Unprotect-CmsMessage zoekt zelf de bijhorende private sleutel in Cert:\CurrentUser\My
        (het certificaat 'Spoor Management Encryption'). Dat lukt dus enkel op de beheer-pc, en
        enkel met het Windows-account waarmee het clientpakket gemaakt is.

        Het wachtwoord is hier heel even leesbaar in het geheugen. Het gaat meteen naar een
        SecureString en komt nooit in een log, foutmelding of als tekst in de uitvoer.

    .PARAMETER Path
        Pad naar credential.cms.

    .PARAMETER ComputerName
        De naam van de doel-pc.

    .EXAMPLE
        ConvertFrom-SpoorWorkgroupCredentialFile -Path 'E:\SpoorClient\Registrations\PC-01\credential.cms' -ComputerName 'PC-01'

        Geeft de PSCredential van PC-01\spoor-admin terug.
    #>
    [CmdletBinding()]
    [OutputType([System.Management.Automation.PSCredential])]
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '', Justification = 'Het wachtwoord komt ontsleuteld uit credential.cms en wordt net hier omgezet naar een SecureString; het is geen hardcoded wachtwoord.')]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $Path,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $ComputerName
    )

    $leesbareTekst = $null
    $gegevens = $null
    try {
        try {
            $leesbareTekst = Unprotect-CmsMessage -LiteralPath $Path -ErrorAction Stop
        } catch {
            throw "credential.cms kon niet ontsleuteld worden: $($_.Exception.Message) Dit lukt enkel op de beheer-pc en met het Windows-account waarmee New-SpoorClientPackage uitgevoerd werd."
        }

        # De oorspronkelijke fout bewust NIET doorgeven: ConvertFrom-Json zet stukken van de
        # invoer in zijn foutmelding, en die invoer bevat hier het wachtwoord.
        try {
            $gegevens = $leesbareTekst | ConvertFrom-Json -ErrorAction Stop
            $gebruikersnaam = [string]$gegevens.UserName
            $isVolledig = -not [string]::IsNullOrEmpty($gebruikersnaam) -and -not [string]::IsNullOrEmpty($gegevens.Password)
        } catch {
            $isVolledig = $false
        }
        if (-not $isVolledig) {
            throw "credential.cms heeft niet de verwachte inhoud. Voer Initialize-SpoorClient.ps1 -ResetPassword uit op $ComputerName en registreer opnieuw."
        }
        if (-not $gebruikersnaam.StartsWith("$ComputerName\", [System.StringComparison]::OrdinalIgnoreCase)) {
            throw "credential.cms hoort niet bij $ComputerName. Mogelijk zijn de bestanden van twee pc's verwisseld."
        }

        $veiligWachtwoord = ConvertTo-SecureString -String $gegevens.Password -AsPlainText -Force
        return [System.Management.Automation.PSCredential]::new($gebruikersnaam, $veiligWachtwoord)
    } finally {
        # Verwijzingen meteen loslaten, zodat de leesbare tekst niet langer dan nodig bereikbaar blijft
        $leesbareTekst = $null
        $gegevens = $null
    }
}
