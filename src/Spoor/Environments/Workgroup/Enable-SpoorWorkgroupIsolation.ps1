function Enable-SpoorWorkgroupIsolation {
    <#
    .SYNOPSIS
        Isoleert een doel-pc van het netwerk: enkel de beheer-pc blijft erbij kunnen.

    .DESCRIPTION
        Zet, via de sessie, firewall-blokkeerregels (groep 'Spoor Isolatie') op de doel-pc die
        AL het verkeer blokkeren behalve van/naar het IP-adres van de beheer-pc (zie
        ConvertTo-SpoorIPv4RangeExcluding) en alle IPv6-verkeer. De uitvoering zelf (de
        firewallwijziging) gebeurt op de doel-pc, in Windows PowerShell 5.1: zie
        Remote/SpoorWorkgroupIsolationAction.ps1 voor de volledige uitleg (WAAROM blokkeerregels
        i.p.v. de standaardactie, WAAROM DHCP toegelaten blijft, WAAROM geen regel voor loopback).

        VEILIGHEIDSNET: vóór de doel-pc de firewall effectief wijzigt, maakt ze een eenmalige
        geplande taak (als SYSTEM) die de isolatie na Containment.ConfirmSeconds automatisch
        terugdraait. Een fout in de regels (bv. een verkeerd IP-adres voor de beheer-pc) mag een
        pc op afstand namelijk nooit ONBEREIKBAAR maken: zonder dit net zou zo'n fout enkel nog
        met fysieke toegang tot de doel-pc op te lossen zijn. Deze functie test daarom NA de
        wijziging, via een NIEUWE sessie (niet de sessie die de wijziging zelf deed: die bewijst
        enkel dat de verbinding op het moment van wijzigen nog openstond, niet dat een VOLGENDE,
        volledig nieuwe verbinding nog lukt), of de doel-pc nog normaal bereikbaar is:
          - Lukt dat: de taak wordt verwijderd (Confirm) en de isolatie blijft staan.
          - Lukt dat niet: er is niets meer te doen vanaf de beheer-pc (de sessie die het zou
            moeten doorgeven, lukt juist niet meer); de doel-pc herstelt zichzelf ten laatste na
            ConfirmSeconds, en dat wordt duidelijk gemeld (Status 'Teruggedraaid').

        Heeft BEWUST geen -Local: zie Environments/README.md.

        Een fout bij één pc houdt de andere pc's niet tegen.

    .PARAMETER Config
        De Spoor-configuratie (hashtable), bv. via Get-SpoorConfig.

    .PARAMETER ComputerName
        De doel-pc('s) om te isoleren.

    .PARAMETER Reason
        Waarom deze pc geïsoleerd wordt (voor de back-up op de doel-pc en het rapport).

    .EXAMPLE
        Enable-SpoorWorkgroupIsolation -Config $config -ComputerName 'PC-01' -Reason 'Verdachte C2-verbinding' -Confirm:$false
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $Config,

        [Parameter(Mandatory)]
        [ValidatePattern('^[A-Za-z0-9-]{1,15}$')]
        [string[]]
        $ComputerName,

        [Parameter()]
        [string]
        $Reason = 'Niet opgegeven.'
    )

    $component = 'Environment:Workgroup'
    $mgmtIp = $Config.ManagementHost.IPAddress
    $ipv4Bereiken = ConvertTo-SpoorIPv4RangeExcluding -ExcludedAddress $mgmtIp

    $containment = @{ AllowDhcp = $true; ConfirmSeconds = 120 }
    if ($Config.Contains('Containment') -and $null -ne $Config.Containment) {
        foreach ($sleutel in $Config.Containment.Keys) { $containment[$sleutel] = $Config.Containment[$sleutel] }
    }

    # De TEKST van het bestand wordt zowel als scriptblock doorgestuurd, als (bij Enable) naar
    # schijf gezet op de doel-pc zelf (voor de geplande taak, zie Remote/...Action.ps1).
    $actieTekst = Get-Content -LiteralPath (Join-Path -Path $PSScriptRoot -ChildPath 'Remote\SpoorWorkgroupIsolationAction.ps1') -Raw
    $actieScript = [scriptblock]::Create($actieTekst)
    $examiner = Get-SpoorExaminer

    foreach ($naam in $ComputerName) {
        $status = 'Fout'
        $melding = ''
        $aantalRegels = 0
        $veiligheidsnetBevestigd = $false
        $sessie = $null

        try {
            if (-not $PSCmdlet.ShouldProcess($naam, "Isoleren van het netwerk (enkel $mgmtIp blijft toegelaten, de rest wordt geblokkeerd)")) {
                $status = 'Overgeslagen'
                $melding = 'Niet uitgevoerd (-WhatIf of niet bevestigd).'
                continue
            }

            $enableParameters = @(
                'Enable',
                $mgmtIp,
                $ipv4Bereiken,
                [bool]$containment.AllowDhcp,
                [int]$containment.ConfirmSeconds,
                $examiner,
                $Reason,
                $actieTekst
            )

            $sessie = New-SpoorWorkgroupSession -Config $Config -ComputerName $naam -ErrorAction Stop
            $antwoord = Invoke-Command -Session $sessie -ScriptBlock $actieScript -ArgumentList $enableParameters -ErrorAction Stop
            Remove-PSSession -Session $sessie -ErrorAction SilentlyContinue
            $sessie = $null
            $aantalRegels = $antwoord.RuleCount

            # Het VEILIGHEIDSNET controleren: zie de WHY hierboven. Een NIEUWE sessie, bewust
            # niet de sessie van hierboven (zie DESCRIPTION).
            try {
                $nieuweSessie = New-SpoorWorkgroupSession -Config $Config -ComputerName $naam -ErrorAction Stop
                try {
                    Invoke-Command -Session $nieuweSessie -ScriptBlock $actieScript -ArgumentList @('Confirm') -ErrorAction Stop | Out-Null
                    $veiligheidsnetBevestigd = $true
                } finally {
                    Remove-PSSession -Session $nieuweSessie -ErrorAction SilentlyContinue
                }
            } catch {
                $veiligheidsnetBevestigd = $false
                $bevestigingsFout = $_.Exception.Message
            }

            if ($veiligheidsnetBevestigd) {
                $status = 'OK'
                $melding = "Isolatie actief en bevestigd: $aantalRegels regel(s). Het veiligheidsnet is verwijderd."
                Write-SpoorLog -Message "$naam geïsoleerd en bevestigd ($aantalRegels regel(s))." -Level Warning -ComputerName $naam -Component $component
            } else {
                $status = 'Teruggedraaid'
                $melding = "De isolatie werd toegepast, maar een NIEUWE sessie na de wijziging lukte niet ($bevestigingsFout). De doel-pc draait de isolatie daarom zelf automatisch terug, ten laatste na $($containment.ConfirmSeconds) s (het veiligheidsnet)."
                Write-SpoorLog -Message "${naam}: $melding" -Level Warning -ComputerName $naam -Component $component
            }
        } catch {
            $melding = $_.Exception.Message
            Write-SpoorLog -Message "Isoleren van $naam mislukt: $melding" -Level Warning -ComputerName $naam -Component $component
        } finally {
            if ($null -ne $sessie) {
                Remove-PSSession -Session $sessie -ErrorAction SilentlyContinue
            }
            [PSCustomObject]@{
                ComputerName       = $naam
                Status             = $status
                Message            = $melding
                RuleCount          = $aantalRegels
                SafetyNetConfirmed = $veiligheidsnetBevestigd
            }
        }
    }
}
