function Resolve-SpoorWorkgroupAddress {
    <#
    .SYNOPSIS
        Bepaalt of een doel-pc op naam of op IP-adres aangesproken wordt.

    .DESCRIPTION
        De computernaam heeft voorrang, want een IP-adres van een DHCP-server kan wijzigen. In
        een werkgroep is er echter geen DNS-server die de pc's kent, dus naamresolutie kan
        falen. Dan wordt het eerste IPv4-adres uit de registratie gebruikt. Dat werkt ook met
        HTTPS, omdat de IP-adressen in de Subject Alternative Name van het certificaat staan.

    .PARAMETER ComputerName
        De naam van de doel-pc.

    .PARAMETER IPv4Address
        De IPv4-adressen uit de registratie van de pc.

    .EXAMPLE
        Resolve-SpoorWorkgroupAddress -ComputerName 'PC-01' -IPv4Address '192.168.1.21'

        Geeft 'PC-01' terug als die naam gevonden wordt, en anders '192.168.1.21'.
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
        $IPv4Address = @()
    )

    if (@(Get-SpoorHostAddress -ComputerName $ComputerName).Count -gt 0 -or $IPv4Address.Count -eq 0) {
        return $ComputerName
    }

    Write-SpoorLog -Message "De naam $ComputerName wordt niet gevonden op het netwerk; IP-adres $($IPv4Address[0]) uit de registratie wordt gebruikt." -Level Info -ComputerName $ComputerName -Component 'Environment:Workgroup'
    return $IPv4Address[0]
}
