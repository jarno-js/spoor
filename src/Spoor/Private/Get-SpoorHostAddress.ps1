function Get-SpoorHostAddress {
    <#
    .SYNOPSIS
        Zoekt de IPv4-adressen van een computernaam op.

    .DESCRIPTION
        Dunne laag rond [System.Net.Dns]::GetHostAddresses, want een statische .NET-methode kan
        Pester niet mocken. Een onbekende naam geeft geen fout maar een lege lijst.

        Enkel IPv4: de firewallregel op de doel-pc's laat enkel het IPv4-adres van de beheer-pc toe.

    .PARAMETER ComputerName
        De computernaam.

    .EXAMPLE
        Get-SpoorHostAddress -ComputerName 'PC-01'

        Geeft bv. '192.168.1.21' terug, of niets als de naam onbekend is.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $ComputerName
    )

    try {
        [System.Net.Dns]::GetHostAddresses($ComputerName) |
            Where-Object { $_.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork } |
            ForEach-Object { $_.IPAddressToString }
    } catch {
        Write-Verbose "De naam '$ComputerName' kon niet omgezet worden naar een adres: $($_.Exception.Message)"
    }
}
