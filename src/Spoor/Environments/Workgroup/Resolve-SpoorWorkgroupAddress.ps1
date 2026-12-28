function Resolve-SpoorWorkgroupAddress {
    <#
    .SYNOPSIS
        Bepaalt het IPv4-adres waarmee met een doel-pc verbonden wordt.

    .DESCRIPTION
        Verbindt ALTIJD op een IPv4-ADRES uit de registratie (Clients\<PC>.json), nooit op de
        computernaam en nooit op IPv6. Twee onafhankelijke redenen leggen dat allebei op:
          - de firewallregel op de doel-pc (Set-SpoorClientFirewall) laat enkel het IPv4-adres
            van de beheer-pc toe, niet de naam en niet IPv6;
          - het WinRM-certificaat van de doel-pc (New-SpoorClientCertificate) heeft enkel de
            computernaam en haar IPv4-adressen in de Subject Alternative Name, geen IPv6.
        Verbinden op naam laat Windows zelf de naam oplossen (bv. via New-PSSession), en dat
        geeft op een gewoon thuis-/kantoornetwerk vaak EERST een IPv6-adres (fe80::...,
        2a02:...) terug. Die verbinding hangt dan gewoon: geen fout, geen tijdige timeout, want
        de firewallregel blokkeert IPv6 stil in plaats van het meteen te weigeren.

        Volgorde:
          1. IPv4-adressen waarnaar de computernaam resolvet EN die ook in de registratie
             staan (de naam is immers correct als ze naar een GEREGISTREERD adres wijst);
          2. anders de geregistreerde IPv4-adressen, in de volgorde van de registratie, de
             eerste die antwoordt op de WinRM-poort (bv. na een DHCP-verlenging is de naam nog
             niet bijgewerkt, maar is het oude adres mogelijk nog aanwezig op een andere NIC,
             of antwoordt een later adres in de lijst wel).
        Antwoordt geen enkel geregistreerd adres, dan volgt een duidelijke fout: het IP-adres
        van de doel-pc is wellicht gewijzigd (nieuwe DHCP-lease, ander netwerk) en moet opnieuw
        geregistreerd worden.

    .PARAMETER ComputerName
        De naam van de doel-pc.

    .PARAMETER IPv4Address
        De geregistreerde IPv4-adressen van de pc (Clients\<PC>.json), in volgorde van
        voorkeur.

    .PARAMETER Port
        De WinRM-HTTPS-poort, om de geregistreerde adressen te testen als de naam niet naar een
        geregistreerd adres resolvet.

    .EXAMPLE
        Resolve-SpoorWorkgroupAddress -ComputerName 'PC-01' -IPv4Address '192.168.1.21' -Port 5986

        Geeft '192.168.1.21' terug als PC-01 daarnaar resolvet of als dat adres op poort 5986
        antwoordt.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $ComputerName,

        [Parameter()]
        [AllowEmptyCollection()]
        [string[]]
        $IPv4Address = @(),

        [Parameter(Mandatory)]
        [ValidateRange(1, 65535)]
        [int]
        $Port
    )

    if ($IPv4Address.Count -eq 0) {
        throw "Spoor: voor $ComputerName zijn er geen geregistreerde IPv4-adressen. Voer Register-SpoorClient opnieuw uit."
    }

    $opgelosteAdressen = @(Get-SpoorHostAddress -ComputerName $ComputerName)
    $overeenkomst = @($IPv4Address | Where-Object { $_ -in $opgelosteAdressen })
    if ($overeenkomst.Count -gt 0) {
        return $overeenkomst[0]
    }

    Write-SpoorLog -Message "De naam $ComputerName resolvet niet naar een geregistreerd IPv4-adres; de geregistreerde adressen ($($IPv4Address -join ', ')) worden na elkaar getest op poort $Port." -Level Info -ComputerName $ComputerName -Component 'Environment:Workgroup'
    foreach ($adres in $IPv4Address) {
        if (Test-SpoorTcpPort -ComputerName $adres -Port $Port -TimeoutMilliseconds 3000) {
            return $adres
        }
    }

    throw "Spoor: geen van de geregistreerde IPv4-adressen van $ComputerName ($($IPv4Address -join ', ')) antwoordt op poort $Port. Is het IP-adres gewijzigd? Voer Initialize-SpoorClient.ps1 opnieuw uit op $ComputerName en registreer de pc opnieuw met Register-SpoorClient."
}
