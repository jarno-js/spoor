function ConvertTo-SpoorIPv4RangeExcluding {
    <#
    .SYNOPSIS
        Zet "alle IPv4-adressen BEHALVE X" om naar één of twee aaneengesloten bereiken.

    .DESCRIPTION
        Pure functie (geen systeemwijziging, geen I/O): enkel rekenwerk. Gebruikt door de
        netwerkisolatie (deel 11) om een firewallregel te maken die alle IPv4-verkeer blokkeert
        BEHALVE van/naar het IP-adres van de beheer-pc. Windows Firewall kent geen "alle
        adressen behalve dit ene"; -RemoteAddress aanvaardt wel bereiken in de vorm
        '<start>-<einde>', dus het uitgesloten adres splitst het volledige IPv4-bereik
        (0.0.0.0 t/m 255.255.255.255) in twee stukken: alles ervoor en alles erna.

        Werkt met het adres als 32-bits geheel getal (big-endian, zoals IPv4 altijd genoteerd
        wordt): zo is "één minder dan X" of "één meer dan X" gewoon een optelling, in plaats van
        met octetten en overdracht tussen octetten te moeten jongleren.

        Ligt het uitgesloten adres op een van de twee uiterste grenzen (0.0.0.0 of
        255.255.255.255), dan is er maar één kant over en geeft deze functie maar één bereik
        terug.

    .PARAMETER ExcludedAddress
        Het IPv4-adres dat NIET in de teruggegeven bereiken mag voorkomen (bv. het IP-adres van
        de beheer-pc).

    .EXAMPLE
        ConvertTo-SpoorIPv4RangeExcluding -ExcludedAddress '192.168.0.210'

        Geeft '0.0.0.0-192.168.0.209' en '192.168.0.211-255.255.255.255' terug.

    .EXAMPLE
        ConvertTo-SpoorIPv4RangeExcluding -ExcludedAddress '0.0.0.0'

        Geeft enkel '0.0.0.1-255.255.255.255' terug: er is niets vóór 0.0.0.0.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $ExcludedAddress
    )

    if (-not (Test-SpoorIPv4Address -Address $ExcludedAddress)) {
        throw "Spoor: '$ExcludedAddress' is geen geldig IPv4-adres."
    }

    # [int64] in plaats van [uint32]: zo kan "éen meer/minder dan X" nooit over- of onderlopen,
    # ook niet rond de uiterste grenzen (0.0.0.0 en 255.255.255.255) van het bereik.
    function ConvertTo-SpoorIPv4Int64 {
        param([string]$Address)
        [int64]$waarde = 0
        foreach ($byte in ([System.Net.IPAddress]::Parse($Address).GetAddressBytes())) {
            $waarde = ($waarde * 256) + [int64]$byte
        }
        return $waarde
    }

    function ConvertFrom-SpoorIPv4Int64 {
        param([int64]$Value)
        $octetten = for ($i = 3; $i -ge 0; $i--) {
            [byte](($Value -shr ($i * 8)) -band 0xFF)
        }
        return ($octetten -join '.')
    }

    $minimum = 0
    $maximum = 4294967295  # 255.255.255.255
    $uitgesloten = ConvertTo-SpoorIPv4Int64 -Address $ExcludedAddress

    $bereiken = [System.Collections.Generic.List[string]]::new()
    if ($uitgesloten -gt $minimum) {
        $bereiken.Add("$(ConvertFrom-SpoorIPv4Int64 -Value $minimum)-$(ConvertFrom-SpoorIPv4Int64 -Value ($uitgesloten - 1))")
    }
    if ($uitgesloten -lt $maximum) {
        $bereiken.Add("$(ConvertFrom-SpoorIPv4Int64 -Value ($uitgesloten + 1))-$(ConvertFrom-SpoorIPv4Int64 -Value $maximum)")
    }

    return $bereiken.ToArray()
}
