function Test-SpoorIPv4Address {
    <#
    .SYNOPSIS
        Controleert of een tekenreeks een geldig IPv4-adres is.

    .DESCRIPTION
        [System.Net.IPAddress]::TryParse aanvaarden ook vormen zoals '192' of '192.168'
        als geldig IP-adres (het vult ontbrekende octetten automatisch aan). Daarom wordt
        hier eerst een striktere regex gebruikt die exact vier octetten vereist, voor er
        aan TryParse gevraagd wordt om de waardebereik (0-255) te bevestigen.

    .PARAMETER Address
        De tekenreeks die gecontroleerd moet worden.

    .EXAMPLE
        Test-SpoorIPv4Address -Address '192.168.1.10'

        Geeft $true terug.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]
        $Address
    )

    if ($Address -notmatch '^\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}$') {
        return $false
    }

    [System.Net.IPAddress]$geparsed = $null
    if (-not [System.Net.IPAddress]::TryParse($Address, [ref]$geparsed)) {
        return $false
    }

    return $geparsed.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork
}
