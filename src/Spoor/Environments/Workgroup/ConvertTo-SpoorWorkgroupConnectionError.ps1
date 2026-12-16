function ConvertTo-SpoorWorkgroupConnectionError {
    <#
    .SYNOPSIS
        Vertaalt een fout van New-PSSession naar een duidelijke Nederlandse melding.

    .DESCRIPTION
        WinRM-fouten zijn technisch, en hun tekst hangt af van de taal van Windows. Daarom kijkt
        deze functie eerst naar de foutcode (in FullyQualifiedErrorId en ErrorCode), die in elke
        taal dezelfde is. Enkel als die onbekend is, wordt er in de tekst gezocht.

        Elke melding zegt wat er mis is EN wat de gebruiker kan doen.

    .PARAMETER ErrorRecord
        De fout die New-PSSession gaf.

    .PARAMETER ComputerName
        De naam van de doel-pc, voor in de melding.

    .EXAMPLE
        try { New-PSSession ... } catch { ConvertTo-SpoorWorkgroupConnectionError -ErrorRecord $_ -ComputerName 'PC-01' }

        Geeft bv. 'PC-01 is niet bereikbaar. Staat de pc aan...' terug.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [System.Management.Automation.ErrorRecord]
        $ErrorRecord,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $ComputerName
    )

    $tekst = $ErrorRecord.Exception.Message

    # FullyQualifiedErrorId ziet eruit als 'AccessDenied,PSSessionOpenFailed' of '12175,PSSessionOpenFailed'
    $codes = @(($ErrorRecord.FullyQualifiedErrorId -split ',')[0])
    if ($ErrorRecord.Exception -is [System.Management.Automation.Remoting.PSRemotingTransportException]) {
        $nummer = $ErrorRecord.Exception.ErrorCode
        $codes += "$nummer"
        # Windows verpakt sommige codes als 0x8007xxxx; de laatste 16 bits zijn dan de eigenlijke code
        if (($nummer -shr 16) -eq (0x80070000 -shr 16)) {
            $codes += "$($nummer -band 0xFFFF)"
        }
    }

    # 5 = toegang geweigerd, 1326 = verkeerde gebruikersnaam of wachtwoord
    $toegangCodes = @('AccessDenied', 'LogonFailure', 'AuthenticationFailed', '5', '1326')
    # 12175 = algemene TLS-fout; de andere zijn de WinHTTP-codes voor vervallen (12037),
    # verkeerde naam (12038), onbekende uitgever (12045) en ongeldig certificaat (12169)
    $certificaatCodes = @('12175', '12037', '12038', '12045', '12169')
    # Getallen: 12002 = timeout, 12007 = naam onbekend, 12029 = geen verbinding; de negatieve
    # zijn de WSMan-codes voor geen verbinding, onbekende computer en timeout
    $bereikbaarheidCodes = @('CannotConnect', 'ComputerNotFound', 'NetworkPathNotFound', 'WinRMOperationTimeout', '12002', '12007', '12029', '-2144108526', '-2144108103', '-2144108250')

    $soort = 'Onbekend'
    if ($codes | Where-Object { $_ -in $toegangCodes }) {
        $soort = 'Toegang'
    } elseif ($codes | Where-Object { $_ -in $certificaatCodes }) {
        $soort = 'Certificaat'
    } elseif ($codes | Where-Object { $_ -in $bereikbaarheidCodes }) {
        $soort = 'Bereikbaarheid'
    } elseif ($tekst -match 'access is denied|toegang geweigerd|password is incorrect|wachtwoord is onjuist') {
        $soort = 'Toegang'
    } elseif ($tekst -match 'certifica') {
        $soort = 'Certificaat'
    } elseif ($tekst -match 'timed out|time-out|cannot connect|geen verbinding') {
        $soort = 'Bereikbaarheid'
    }

    switch ($soort) {
        'Toegang' {
            return "Toegang geweigerd op $ComputerName. Is het wachtwoord van spoor-admin gewijzigd? Voer op die pc Initialize-SpoorClient.ps1 -ResetPassword uit en registreer opnieuw met Register-SpoorClient."
        }
        'Certificaat' {
            return "Het certificaat van $ComputerName wordt niet vertrouwd of de naam komt niet overeen. Is het certificaat vernieuwd of de pc hernoemd? Voer op die pc Initialize-SpoorClient.ps1 uit en registreer opnieuw met Register-SpoorClient."
        }
        'Bereikbaarheid' {
            return "$ComputerName is niet bereikbaar. Staat de pc aan, zit hij in hetzelfde netwerk, en laat de firewallregel op die pc het juiste IP-adres van de beheer-pc toe (ManagementHost.IPAddress)?"
        }
        default {
            # Een onbekende fout niet verbergen: de technische tekst is hier de enige aanwijzing
            return "Verbinden met $ComputerName is mislukt ($($codes[0])): $tekst"
        }
    }
}
