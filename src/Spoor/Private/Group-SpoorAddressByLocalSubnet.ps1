function Group-SpoorAddressByLocalSubnet {
    <#
    .SYNOPSIS
        Zet adressen in hetzelfde subnet als een lokale netwerkkaart van deze pc vooraan.

    .DESCRIPTION
        Op een pc met meerdere netwerkkaarten (bv. een VM met zowel een NAT- als een
        host-only-kaart voor een demo-beheernetwerk) kan een doel-pc op MEERDERE adressen
        geregistreerd staan, waarvan er maar één echt bereikbaar is vanaf DEZE pc - de rest
        hoort bij een ander, onbereikbaar netwerk (bv. 10.0.2.15, hetzelfde NAT-adres op
        ELKE VM). Resolve-SpoorWorkgroupAddress zou zo'n onbereikbaar adres kunnen proberen
        VOOR het juiste, en dan de volledige verbindingstimeout uitzitten voor ze het
        volgende adres probeert. Deze functie herschikt de adressen daarom zo dat elk adres
        dat in hetzelfde subnet ligt als een lokale netwerkkaart van deze pc EERST komt (in
        hun oorspronkelijke onderlinge volgorde), en de rest pas daarna - zonder adressen te
        VERWIJDEREN: een adres dat niet lokaal lijkt, kan nog altijd het juiste zijn (bv. via
        een router tussen subnetten), en moet dus wel geprobeerd blijven worden, enkel niet
        als eerste.

        Gebruikt de ECHTE prefixlengte van elke lokale interface (Get-NetIPAddress), niet een
        vaste aanname zoals /24: een host-only-netwerk gebruikt soms een ander voorvoegsel, en
        een verkeerde aanname zou een werkend adres net kunnen uitsluiten, of een onbereikbaar
        adres toch als "lokaal" aanzien.

    .PARAMETER Address
        De te herschikken adressen, in hun oorspronkelijke volgorde. Die volgorde blijft bewaard
        BINNEN elke groep (lokaal/niet-lokaal): enkel of een adres in een lokaal subnet valt
        bepaalt de nieuwe volgorde, niets anders.

    .PARAMETER LocalInterface
        Optioneel: de lokale netwerkinterfaces om tegen te vergelijken (object(en) met de
        eigenschappen IPAddress en PrefixLength, zoals Get-NetIPAddress teruggeeft). Enkel als
        parameter zodat dit zonder een echte Get-NetIPAddress-aanroep te testen is; zonder
        deze parameter wordt Get-NetIPAddress hier zelf aangeroepen.

    .EXAMPLE
        Group-SpoorAddressByLocalSubnet -Address '10.0.2.15', '192.168.56.21'

        Geeft '192.168.56.21', '10.0.2.15' terug als deze pc zelf een adres in het subnet
        192.168.56.0/24 heeft.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)]
        [string[]]
        $Address,

        [Parameter()]
        [AllowNull()]
        [object[]]
        $LocalInterface
    )

    if ($null -eq $LocalInterface) {
        # Dezelfde uitsluiting als Get-SpoorClientIPv4Address (clientzijde, zie
        # SpoorClient.Functions.ps1): loopback en APIPA-adressen horen bij geen enkel echt
        # netwerk en zijn hier nutteloos als vergelijkingspunt.
        $LocalInterface = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                Where-Object { $_.IPAddress -ne '127.0.0.1' -and $_.IPAddress -notlike '169.254.*' })
    }

    # [uint32] in plaats van met octetten jongleren: zo is "zit X in hetzelfde /P-subnet als
    # Y" gewoon ÉÉN bitmasker en -eq, net als ConvertTo-SpoorIPv4RangeExcluding hierboven
    # [int64] gebruikt voor zijn eigen rekenwerk.
    function ConvertTo-SpoorIPv4UInt32 {
        param([string]$Adres)
        [uint32]$waarde = 0
        foreach ($byte in ([System.Net.IPAddress]::Parse($Adres).GetAddressBytes())) {
            $waarde = ($waarde * 256) + [uint32]$byte
        }
        return $waarde
    }

    function Test-SpoorAddressLocal {
        param([string]$Adres)

        $adresWaarde = $null
        try {
            $adresWaarde = ConvertTo-SpoorIPv4UInt32 -Adres $Adres
        } catch {
            # Geen geldig IPv4-adres: kan niet in een subnet vallen, maar de aanroeper (die dit
            # adres uit een registratie haalde) moet het toch kunnen proberen - niet hier al
            # verwijderen, enkel niet als "lokaal" behandelen.
            return $false
        }

        foreach ($interface in $LocalInterface) {
            try {
                $lokaalWaarde = ConvertTo-SpoorIPv4UInt32 -Adres "$($interface.IPAddress)"
            } catch {
                continue
            }
            $prefix = [int]$interface.PrefixLength
            if ($prefix -ge 32) {
                $masker = [uint32]::MaxValue
            } elseif ($prefix -le 0) {
                $masker = [uint32]0
            } else {
                $masker = [uint32]([uint32]::MaxValue -shl (32 - $prefix))
            }
            if (($adresWaarde -band $masker) -eq ($lokaalWaarde -band $masker)) {
                return $true
            }
        }
        return $false
    }

    $lokaal = @($Address | Where-Object { Test-SpoorAddressLocal -Adres $_ })
    $overig = @($Address | Where-Object { -not (Test-SpoorAddressLocal -Adres $_) })
    return [string[]]@($lokaal + $overig)
}
