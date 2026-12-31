function Test-SpoorGuiManagementAddressLocal {
    <#
    .SYNOPSIS
        Zegt of ManagementHost.IPAddress op een van de lokale netwerkkaarten van deze pc staat.

    .DESCRIPTION
        Hulpfunctie voor de Netwerk-tab van Show-SpoorConsole: staat het beheer-IP uit de
        configuratie op GEEN ENKELE lokale kaart, dan kan deze pc zelf onmogelijk de beheer-pc
        zijn waarvoor de doel-pc's hun firewallregel/certificaat kregen (zie New-SpoorClient
        Certificate/Set-SpoorClientFirewall) - een duidelijke waarschuwing is dan op zijn plaats
        in plaats van pas bij een mislukte verbinding te ontdekken dat de configuratie niet (meer)
        bij deze pc hoort.

    .PARAMETER ManagementIPAddress
        Het geconfigureerde ManagementHost.IPAddress.

    .PARAMETER LocalAddress
        De lokale IPv4-adressen van deze pc, bv. van Get-NetIPAddress.

    .EXAMPLE
        Test-SpoorGuiManagementAddressLocal -ManagementIPAddress '192.168.56.1' -LocalAddress @('192.168.56.1', '10.0.2.15')

        Geeft $true terug.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]
        $ManagementIPAddress,

        [Parameter()]
        [AllowEmptyCollection()]
        [string[]]
        $LocalAddress = @()
    )

    if (-not $ManagementIPAddress) {
        return $false
    }
    return ($LocalAddress -contains $ManagementIPAddress)
}
