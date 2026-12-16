function Get-SpoorWorkgroupClientRegistration {
    <#
    .SYNOPSIS
        Leest de bewaarde registratie van een doel-pc.

    .DESCRIPTION
        Leest '<Output.Path>\Clients\<PC>.json', geschreven door Register-SpoorWorkgroupClient.
        Geeft $null terug als de pc niet geregistreerd is. Het bestand bevat geen geheimen:
        het wachtwoord staat enkel in de kluis.

    .PARAMETER Config
        De Spoor-configuratie (hashtable), bv. via Get-SpoorConfig.

    .PARAMETER ComputerName
        De naam van de doel-pc.

    .EXAMPLE
        Get-SpoorWorkgroupClientRegistration -Config $config -ComputerName 'PC-01'

        Geeft de poort, IP-adressen en certificaatgegevens van PC-01 terug.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $Config,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $ComputerName
    )

    $pad = Get-SpoorWorkgroupClientPath -Config $Config -ComputerName $ComputerName
    if (-not (Test-Path -LiteralPath $pad -PathType Leaf)) {
        return $null
    }

    try {
        return (Get-Content -LiteralPath $pad -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop)
    } catch {
        throw "Spoor: het registratiebestand '$pad' kon niet gelezen worden: $($_.Exception.Message) Registreer $ComputerName opnieuw met Register-SpoorClient."
    }
}
