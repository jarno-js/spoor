function Test-SpoorGuiSubnet {
    <#
    .SYNOPSIS
        Zegt of een tekst een geldig IPv4-subnet in CIDR-notatie is (bv. '192.168.56.0/24').

    .DESCRIPTION
        Hulpfunctie voor de Netwerk-tab van Show-SpoorConsole: valideert de invoer VOOR die
        doorgegeven wordt aan -ManagementSubnet (Initialize-SpoorClient.ps1) of getoond wordt in
        de heronboarding-wizard. Geeft gewoon $false terug bij ongeldige invoer (geen throw):
        dit is bedoeld om rechtstreeks in een WPF-validatieregel of if-controle te gebruiken,
        niet om een fout te laten crashen terwijl de gebruiker nog aan het typen is.

    .PARAMETER Subnet
        De te controleren tekst.

    .EXAMPLE
        Test-SpoorGuiSubnet -Subnet '192.168.56.0/24'

        Geeft $true terug.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]
        $Subnet
    )

    if ($Subnet -notmatch '^(?<netwerk>\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})/(?<prefix>\d{1,2})$') {
        return $false
    }
    if (-not (Test-SpoorIPv4Address -Address $Matches['netwerk'])) {
        return $false
    }
    return ([int]$Matches['prefix'] -ge 0 -and [int]$Matches['prefix'] -le 32)
}
