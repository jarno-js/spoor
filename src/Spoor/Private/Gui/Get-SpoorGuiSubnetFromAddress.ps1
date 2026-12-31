function Get-SpoorGuiSubnetFromAddress {
    <#
    .SYNOPSIS
        Leidt een CIDR-subnet af uit een IPv4-adres en een prefixlengte.

    .DESCRIPTION
        Hulpfunctie voor de Netwerk-tab van Show-SpoorConsole (de heronboarding-wizard): een
        doel-pc opnieuw onboarden met -ManagementSubnet (zie Initialize-SpoorClient.ps1) heeft
        het subnet van de BEHEER-pc nodig, niet enkel haar IP-adres. Die prefixlengte komt van
        de ECHTE lokale netwerkkaart (Get-NetIPAddress), niet van een vaste aanname zoals /24:
        zie dezelfde WHY in Group-SpoorAddressByLocalSubnet.ps1.

    .PARAMETER IPAddress
        Het lokale IPv4-adres van de beheer-pc op de netwerkkaart die het beheernetwerk
        bereikt (bv. '192.168.56.1').

    .PARAMETER PrefixLength
        De prefixlengte van die netwerkkaart (0-32), bv. 24.

    .EXAMPLE
        Get-SpoorGuiSubnetFromAddress -IPAddress '192.168.56.1' -PrefixLength 24

        Geeft '192.168.56.0/24' terug.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]
        $IPAddress,

        [Parameter(Mandatory)]
        [ValidateRange(0, 32)]
        [int]
        $PrefixLength
    )

    if (-not (Test-SpoorIPv4Address -Address $IPAddress)) {
        throw "Spoor: '$IPAddress' is geen geldig IPv4-adres."
    }

    # [uint32] bitmasker, net als Group-SpoorAddressByLocalSubnet.ps1: zo is "het NETWERKadres
    # van X/P" gewoon ÉÉN AND-bewerking, zonder met octetten te moeten jongleren.
    function ConvertTo-SpoorIPv4UInt32 {
        param([string]$Adres)
        [uint32]$waarde = 0
        foreach ($byte in ([System.Net.IPAddress]::Parse($Adres).GetAddressBytes())) {
            $waarde = ($waarde * 256) + [uint32]$byte
        }
        return $waarde
    }

    function ConvertFrom-SpoorIPv4UInt32 {
        param([uint32]$Waarde)
        $octetten = for ($i = 3; $i -ge 0; $i--) {
            [byte](($Waarde -shr ($i * 8)) -band 0xFF)
        }
        return ($octetten -join '.')
    }

    if ($PrefixLength -eq 0) {
        $masker = [uint32]0
    } elseif ($PrefixLength -ge 32) {
        $masker = [uint32]::MaxValue
    } else {
        $masker = [uint32]([uint32]::MaxValue -shl (32 - $PrefixLength))
    }

    $adresWaarde = ConvertTo-SpoorIPv4UInt32 -Adres $IPAddress
    $netwerkWaarde = $adresWaarde -band $masker
    return "$(ConvertFrom-SpoorIPv4UInt32 -Waarde $netwerkWaarde)/$PrefixLength"
}
