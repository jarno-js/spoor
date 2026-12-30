#Requires -Version 5.1

<#
.SYNOPSIS
    Isoleert deze pc van het netwerk (of draait dat terug, of leest enkel de status), via de
    Windows Firewall.

.DESCRIPTION
    Draait op de DOEL-pc: via de sessie (Invoke-Command, Enable-/Disable-/Get-SpoorWorkgroup
    Isolation.ps1) of, bij het veiligheidsnet, door Windows zelf (als geplande taak, SYSTEM).
    Staat daarom hier, NIET rechtstreeks in Environments/Workgroup/: zie de WHY-uitleg in
    Remote/SpoorWorkgroupLoggingAction.ps1 (hetzelfde geldt hier). Standalone: geen functies van
    Spoor, geen $PSScriptRoot, geen PowerShell 7-syntax.

    WAAROM BLOKKEERregels, en niet gewoon de standaardactie (DefaultInboundAction/
    DefaultOutboundAction) op 'Block' zetten? Windows Firewall past EERST alle blokkeerregels
    toe, dan pas toestaanregels, en pas als niets van beide matcht de standaardactie. Een pc
    heeft na jaren gebruik allerlei bestaande toestaanregels (programma's, Windows zelf, ...);
    die zouden een gewijzigde standaardactie gewoon omzeilen en de isolatie nutteloos maken. Een
    EXPLICIETE blokkeerregel (groep 'Spoor Isolatie') wint wél altijd van zo'n toestaanregel.

    WAAROM een veiligheidsnet (de geplande taak)? Een fout in de regels (bv. een verkeerd
    IP-adres voor de beheer-pc) mag een pc op afstand niet ONBEREIKBAAR maken: er is dan geen
    enkele manier meer om dat van op afstand recht te zetten. Daarom maakt Enable EERST het
    script op schijf en de eenmalige geplande taak (als SYSTEM, dus ook zonder aangemelde
    gebruiker) aan, en CONTROLEERT dat die taak er ook echt staat, VOOR er ook maar één
    firewallregel gemaakt wordt: zonder bevestigd veiligheidsnet wordt er niets geïsoleerd. Gaat
    het daarna, bij het maken van de regels zelf, toch nog mis, dan draait Enable de isolatie
    METEEN zelf terug (Disable) in plaats van een halve, onbeschermde isolatie te laten staan.
    De taak draait de isolatie na ConfirmSeconds automatisch terug; lukt het de beheer-pc om
    nadien een NIEUWE sessie te openen (zie Enable-SpoorWorkgroupIsolation), dan annuleert ze die
    taak (Confirm); lukt dat niet, dan herstelt de doel-pc zichzelf, zonder dat daar nog een
    opdracht van de beheer-pc voor nodig is.

    WAAROM blijft DHCP toegelaten (AllowDhcp)? Zonder een geldige DHCP-lease verliest de
    geïsoleerde pc na verloop van tijd haar eigen IP-adres, en daarmee ALSNOG haar
    bereikbaarheid voor de beheer-pc (die verbindt op het IP-adres uit de registratie). DHCP
    gebruikt UDP-poorten 67 (server) en 68 (client); de UDP-blokkeerregels sluiten die twee
    poorten daarom uit (zie Get-SpoorIsolationFirewallRuleSpec hieronder). Een losse
    TOESTAANregel voor DHCP zou NIET werken: zie de WHY hierboven, een blokkeerregel wint altijd,
    dus de blokkeerregel zelf mag DHCP-verkeer gewoon niet als doelwit hebben.

    WAAROM geen aparte regel voor loopback (127.0.0.1)? Windows Firewall filtert loopback-verkeer
    sowieso nooit (het verlaat de netwerkkaart niet); er is dus niets om een uitzondering voor te
    maken.

    WELKE PROTOCOLLEN WEL, EN WELKE (nog) NIET geblokkeerd worden: TCP, UDP (behalve DHCP) en
    ICMPv4/ICMPv6 (behalve Neighbor Discovery, zie Get-SpoorIsolationFirewallRuleSpec) krijgen
    elk hun EIGEN blokkeerregel, per protocol apart. Dat is nodig voor de DHCP-uitzondering
    hierboven: zodra één regel met -Protocol Any alles blokkeert, kan geen enkele latere regel
    daar nog een uitzondering op maken (een blokkeerregel wint altijd). Andere IP-protocollen dan
    TCP/UDP/ICMP (bv. GRE, ESP/AH van IPsec, IGMP, ...) worden door deze regels NIET geblokkeerd:
    ze realistisch allemaal opsommen zou deze lijst eindeloos maken, en ze zijn voor
    lateraal bewegen of command-and-control veel minder gebruikelijk dan TCP/UDP/ICMP. Wie dat
    toch volledig wil afsluiten, kan AllowDhcp op $false zetten: dan geldt wél één brede
    -Protocol Any-regel (met als gevolg dat de geïsoleerde pc haar IP-adres verliest zodra de
    DHCP-lease verloopt).

.PARAMETER Action
    'Enable', 'Disable', 'Confirm' of 'GetStatus'.

.PARAMETER ManagementHostIPv4
    Het IPv4-adres van de beheer-pc: het enige adres dat niet geblokkeerd wordt. Enkel nodig bij
    'Enable' (louter informatief, voor de status-/back-upgegevens).

.PARAMETER BlockedIPv4Ranges
    De IPv4-bereiken die geblokkeerd moeten worden (zie ConvertTo-SpoorIPv4RangeExcluding in de
    module: dat rekenwerk gebeurt op de BEHEER-pc, niet hier, want het heeft niets met DEZE pc te
    maken). Enkel nodig bij 'Enable'.

.PARAMETER AllowDhcp
    Of de UDP-poorten 67/68 (DHCP) van de blokkade uitgesloten worden. Enkel nodig bij 'Enable'.

.PARAMETER ConfirmSeconds
    Na hoeveel seconden de geplande taak (veiligheidsnet) de isolatie automatisch terugdraait.
    Enkel nodig bij 'Enable'.

.PARAMETER Examiner
    Wie de isolatie aanvroeg (voor de back-up/status). Enkel nodig bij 'Enable'.

.PARAMETER Reason
    Waarom de isolatie aangevraagd is (voor de back-up/status). Enkel nodig bij 'Enable'.

.PARAMETER ScriptText
    De volledige tekst van DIT bestand, om op schijf te zetten zodat de geplande taak zichzelf
    (met -Action Disable) kan aanroepen zonder dat daarvoor een sessie naar de beheer-pc nodig is.
    Enkel nodig bij 'Enable'.

.EXAMPLE
    .\SpoorWorkgroupIsolationAction.ps1 -Action GetStatus
#>
[CmdletBinding()]
param(
    [string]
    $Action,

    [string]
    $ManagementHostIPv4,

    [string[]]
    $BlockedIPv4Ranges,

    [bool]
    $AllowDhcp = $true,

    [int]
    $ConfirmSeconds = 120,

    [string]
    $Examiner,

    [string]
    $Reason,

    [string]
    $ScriptText
)

$spoorIsolationMap = 'C:\ProgramData\Spoor\Isolation'
$spoorIsolationScriptPad = Join-Path -Path $spoorIsolationMap -ChildPath 'SpoorWorkgroupIsolationAction.ps1'
$spoorStatePad = 'HKLM:\SOFTWARE\Spoor\Isolation'
$firewallGroep = 'Spoor Isolatie'
$taakNaam = 'Spoor Isolatie Veiligheidsnet'
$firewallProfielen = @('Domain', 'Private', 'Public')

# ---------------------------------------------------------------- Firewallregels samenstellen

function Get-SpoorIsolationFirewallRuleSpec {
    <#
    .SYNOPSIS
        Bouwt de lijst blokkeerregels die Enable moet aanmaken (zonder ze aan te maken).
    #>
    param([bool]$AllowDhcp)

    if ($AllowDhcp) {
        # UDP: alle poorten BEHALVE 67 en 68 (DHCP-server/client): zie de WHY hierboven.
        return @(
            @{ Name = 'Spoor-Isolatie-TCP-In'; Direction = 'Inbound'; Protocol = 'TCP' }
            @{ Name = 'Spoor-Isolatie-TCP-Uit'; Direction = 'Outbound'; Protocol = 'TCP' }
            @{ Name = 'Spoor-Isolatie-UDP-In'; Direction = 'Inbound'; Protocol = 'UDP'; LocalPort = @('1-66', '69-65535') }
            @{ Name = 'Spoor-Isolatie-UDP-Uit'; Direction = 'Outbound'; Protocol = 'UDP'; LocalPort = @('1-66', '69-65535') }
            # ICMPv4 volledig blokkeren is veilig: in tegenstelling tot ICMPv6 draagt het geen
            # taken (zoals adresresolutie) die de eigen netwerkstack van deze pc nodig heeft om
            # te functioneren (dat doet ARP, een apart, niet-IP-protocol dat de firewall sowieso
            # nooit filtert).
            @{ Name = 'Spoor-Isolatie-ICMPv4-In'; Direction = 'Inbound'; Protocol = 'ICMPv4' }
            @{ Name = 'Spoor-Isolatie-ICMPv4-Uit'; Direction = 'Outbound'; Protocol = 'ICMPv4' }
            # ICMPv6: ENKEL Echo Request/Reply (128/129, "ping") blokkeren, niet elk ICMPv6-type.
            # Neighbor Discovery (Router/Neighbor Solicitation/Advertisement, Redirect: 133-137)
            # blijft daardoor bewust WERKEN: dat is link-local adresresolutie die de eigen
            # IPv6-stack van deze pc nodig heeft om normaal te blijven functioneren op haar eigen
            # netwerk, los van de isolatie. De beheer-pc heeft dat sowieso niet nodig (haar
            # IP-adres, ManagementHost.IPAddress, is altijd IPv4 - zie Test-SpoorIPv4Address), en
            # Neighbor Discovery is link-local/niet-routeerbaar: een aanvaller op afstand kan er
            # toch niets mee, dus blokkeren voegt voor de isolatie zelf niets toe, enkel risico op
            # een kapotte lokale IPv6-stack.
            @{ Name = 'Spoor-Isolatie-ICMPv6-In'; Direction = 'Inbound'; Protocol = 'ICMPv6'; IcmpType = @('128', '129') }
            @{ Name = 'Spoor-Isolatie-ICMPv6-Uit'; Direction = 'Outbound'; Protocol = 'ICMPv6'; IcmpType = @('128', '129') }
        )
    }

    return @(
        @{ Name = 'Spoor-Isolatie-Any-In'; Direction = 'Inbound'; Protocol = 'Any' }
        @{ Name = 'Spoor-Isolatie-Any-Uit'; Direction = 'Outbound'; Protocol = 'Any' }
    )
}

# ---------------------------------------------------------------- Back-up (enkel de eerste keer)

function Backup-SpoorIsolationStateIfNeeded {
    <#
    .DESCRIPTION
        Zoals Backup-SpoorLoggingStateIfNeeded (Remote/SpoorWorkgroupLoggingAction.ps1): enkel bij
        de EERSTE uitvoering bewaard, zodat een latere (overbodige) Enable-aanroep niet de AL
        gewijzigde firewallstaat als "oorspronkelijk" zou bewaren. Bewaart ook WIE en WAAROM: dat
        is de enige plaats waar die gegevens op de doel-pc zelf staan (GetStatus leest ze
        rechtstreeks terug, ook als de beheer-pc haar eigen registratie ooit kwijt zou raken).
    #>
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'De aanroeper (Enable-SpoorWorkgroupIsolation) heeft al ShouldProcess per pc aangeroepen; dit is enkel de uitvoering.')]
    param([string]$ManagementHostIPv4, [string]$Examiner, [string]$Reason)

    if (Test-Path -Path $spoorStatePad) {
        return
    }

    New-Item -Path $spoorStatePad -Force | Out-Null

    foreach ($profielNaam in $firewallProfielen) {
        $profiel = Get-NetFirewallProfile -Profile $profielNaam
        New-ItemProperty -Path $spoorStatePad -Name "$($profielNaam)_Enabled" -Value ([int][bool]$profiel.Enabled) -PropertyType DWord -Force | Out-Null
        New-ItemProperty -Path $spoorStatePad -Name "$($profielNaam)_DefaultInboundAction" -Value "$($profiel.DefaultInboundAction)" -PropertyType String -Force | Out-Null
        New-ItemProperty -Path $spoorStatePad -Name "$($profielNaam)_DefaultOutboundAction" -Value "$($profiel.DefaultOutboundAction)" -PropertyType String -Force | Out-Null
    }

    # ManagementHostIPv4 bewaard voor GetStatus: zo blijft zichtbaar welk adres NIET geblokkeerd
    # werd, ook als ManagementHost.IPAddress in de configuratie nadien zou wijzigen.
    New-ItemProperty -Path $spoorStatePad -Name 'ManagementHostIPv4' -Value "$ManagementHostIPv4" -PropertyType String -Force | Out-Null
    New-ItemProperty -Path $spoorStatePad -Name 'IsolatedAtUtc' -Value ([datetime]::UtcNow.ToString('o')) -PropertyType String -Force | Out-Null
    New-ItemProperty -Path $spoorStatePad -Name 'Examiner' -Value "$Examiner" -PropertyType String -Force | Out-Null
    New-ItemProperty -Path $spoorStatePad -Name 'Reason' -Value "$Reason" -PropertyType String -Force | Out-Null
}

# ---------------------------------------------------------------- Enable

function Enable-SpoorIsolationResult {
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'De aanroeper (Enable-SpoorWorkgroupIsolation) heeft al ShouldProcess per pc aangeroepen; dit is enkel de uitvoering.')]
    param([string]$ManagementHostIPv4, [string[]]$BlockedIPv4Ranges, [bool]$AllowDhcp, [int]$ConfirmSeconds, [string]$Examiner, [string]$Reason, [string]$ScriptText)

    if (-not $BlockedIPv4Ranges -or $BlockedIPv4Ranges.Count -eq 0) {
        throw 'Spoor: geen BlockedIPv4Ranges meegekregen; de isolatie zou dan ALLES blokkeren, ook de beheer-pc zelf.'
    }

    Backup-SpoorIsolationStateIfNeeded -ManagementHostIPv4 $ManagementHostIPv4 -Examiner $Examiner -Reason $Reason

    # VEILIGHEIDSNET EERST, VOOR er ook maar één firewallregel gemaakt wordt: zie de WHY
    # bovenaan dit bestand. Loopt het mislukken van de regels hieronder zelf mis (bv. een
    # tussentijdse fout), dan staat er anders een halve isolatie zonder dat er ooit een taak was
    # om die automatisch terug te draaien. Daarom: eerst het script op schijf, dan de taak
    # REGISTREREN ÉN CONTROLEREN (Get-ScheduledTask), en pas daarna de firewall wijzigen.
    if (-not (Test-Path -Path $spoorIsolationMap)) {
        New-Item -ItemType Directory -Path $spoorIsolationMap -Force | Out-Null
    }
    Set-Content -LiteralPath $spoorIsolationScriptPad -Value $ScriptText -Encoding utf8 -Force

    Unregister-ScheduledTask -TaskName $taakNaam -Confirm:$false -ErrorAction SilentlyContinue
    $taakActie = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$spoorIsolationScriptPad`" -Action Disable"
    $taakTrigger = New-ScheduledTaskTrigger -Once -At ([datetime]::Now.AddSeconds($ConfirmSeconds))
    $taakPrincipal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    Register-ScheduledTask -TaskName $taakNaam -Action $taakActie -Trigger $taakTrigger -Principal $taakPrincipal -Description 'Spoor: draait een netwerkisolatie automatisch terug als die niet tijdig bevestigd wordt (zie Invoke-SpoorContainment).' -Force | Out-Null

    if ($null -eq (Get-ScheduledTask -TaskName $taakNaam -ErrorAction SilentlyContinue)) {
        # Geen enkele firewallregel gemaakt: zonder bevestigd veiligheidsnet is isoleren te
        # riskant (geen automatisch herstel meer mogelijk bij een fout in de regels).
        throw "Spoor: de veiligheidsnet-taak '$taakNaam' kon niet aangemaakt/geverifieerd worden. De isolatie wordt NIET toegepast: er is geen enkele firewallregel gemaakt."
    }

    try {
        # ALTIJD opnieuw aanzetten: een aanvaller kan de firewall intussen uitgezet hebben, en
        # een uitgeschakelde firewall negeert ALLE regels hieronder.
        Set-NetFirewallProfile -Profile $firewallProfielen -Enabled True

        # Idempotent: eerst een eventuele vorige (onvolledige of verouderde) groep verwijderen.
        Get-NetFirewallRule -Group $firewallGroep -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue

        # '::/0' (ALLE IPv6-adressen in één voorvoegsel) weigert Windows Firewall: "Een of meer
        # adresvoorvoegsels zijn ongeldig" (bevestigd op een echt toestel, zie BUG 5). Een
        # voorvoegsel van lengte 0 is kennelijk geen geldige -RemoteAddress-waarde, ook al is
        # '::/1' (bevestigd WEL geldig) dat op zich ook een extreem breed voorvoegsel is. Daarom
        # in twee helften gesplitst: '::/1' (adressen met het hoogste bit 0, dus 0000:: t/m
        # 7fff:ffff:...) en '8000::/1' (het hoogste bit 1, dus 8000:: t/m ffff:ffff:...) - samen
        # dekken die twee precies de VOLLEDIGE IPv6-ruimte, zonder dat er ook maar één adres
        # tussenuit valt. Een bereikvorm ('::1-ffff:...') is GEEN alternatief: die met '::1' als
        # ondergrens gebruikt is zelf ook ongeldig (een loopback-/onbepaald adres is niet
        # toegelaten als grens van een bereik, bevestigd op hetzelfde toestel).
        $remoteAdressen = @($BlockedIPv4Ranges) + '::/1' + '8000::/1'
        foreach ($spec in (Get-SpoorIsolationFirewallRuleSpec -AllowDhcp $AllowDhcp)) {
            $regelParameters = @{
                Name          = $spec.Name
                DisplayName   = $spec.Name
                Group         = $firewallGroep
                Direction     = $spec.Direction
                Protocol      = $spec.Protocol
                RemoteAddress = $remoteAdressen
                Action        = 'Block'
                Profile       = 'Any'
                Enabled       = 'True'
            }
            if ($spec.ContainsKey('LocalPort')) {
                $regelParameters.LocalPort = $spec.LocalPort
            }
            if ($spec.ContainsKey('IcmpType')) {
                $regelParameters.IcmpType = $spec.IcmpType
            }
            # -ErrorAction Stop is HIER ESSENTIEEL, niet optioneel: NetSecurity-cmdlets zoals
            # New-NetFirewallRule geven bij een ongeldige parameter (bv. een niet-toegelaten
            # RemoteAddress-voorvoegsel) standaard een NIET-stoppende fout. Zonder -Stop zou de
            # catch hieronder (en dus Disable-SpoorIsolationResult: de back-up, de taak, de
            # eventueel al wél aangemaakte regels) nooit draaien: de lus liep dan gewoon door met
            # de volgende regel, en deze pc bleef voorgoed in een halve, inconsistente isolatie
            # staan (sommige protocollen wel geblokkeerd, andere niet) tot het veiligheidsnet dat
            # pas na ConfirmSeconds zou opmerken.
            New-NetFirewallRule @regelParameters -ErrorAction Stop | Out-Null
        }
    } catch {
        # Terugdraaien in plaats van een halve isolatie laten staan: het veiligheidsnet zou dit
        # toch pas na ConfirmSeconds opruimen, en een halve set blokkeerregels (sommige protocollen
        # wel, andere nog niet geblokkeerd) is een onduidelijke, onbedoelde tussentoestand.
        # Disable-SpoorIsolationResult zet de profielen terug, verwijdert de (deels aangemaakte)
        # regelgroep, de taak, het script en de back-up. De oorspronkelijke fout gaat gewoon door.
        Disable-SpoorIsolationResult | Out-Null
        throw
    }

    $aantalRegels = @(Get-NetFirewallRule -Group $firewallGroep -ErrorAction SilentlyContinue).Count

    return [PSCustomObject]@{
        ComputerName = $env:COMPUTERNAME
        RuleCount    = $aantalRegels
    }
}

# ---------------------------------------------------------------- Confirm

function Confirm-SpoorIsolationResult {
    <#
    .DESCRIPTION
        Wordt enkel aangeroepen nadat de beheer-pc, via een NIEUWE sessie, bewezen heeft dat
        deze pc nog normaal bereikbaar is: de isolatie is dan "goedgekeurd" en het veiligheidsnet
        (dat anders alles na ConfirmSeconds zou terugdraaien) is niet langer nodig.
    #>
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'De aanroeper (Enable-SpoorWorkgroupIsolation) heeft al ShouldProcess per pc aangeroepen; dit is enkel de uitvoering.')]
    param()

    Unregister-ScheduledTask -TaskName $taakNaam -Confirm:$false -ErrorAction SilentlyContinue

    return [PSCustomObject]@{
        ComputerName = $env:COMPUTERNAME
    }
}

# ---------------------------------------------------------------- Disable

function Disable-SpoorIsolationResult {
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'De aanroeper (Disable-SpoorWorkgroupIsolation, of de geplande taak als SYSTEM) heeft de bevestiging al gegeven; dit is enkel de uitvoering.')]
    param()

    if (-not (Test-Path -Path $spoorStatePad)) {
        throw "Spoor: er is op deze pc geen bewaarde oorspronkelijke firewallstaat ($spoorStatePad); Enable-SpoorIsolation is hier nooit (succesvol) uitgevoerd."
    }

    $bewaard = Get-ItemProperty -Path $spoorStatePad -ErrorAction Stop

    foreach ($profielNaam in $firewallProfielen) {
        # -Enabled verwacht tekst ('True'/'False'), geen [bool]: dat laatste geeft een
        # ArgumentTransformationException (Set-NetFirewallProfile's -Enabled is intern een
        # GpoBoolean-type, dat geen rechtstreekse cast vanaf System.Boolean aanvaardt).
        $ingeschakeld = "$([bool]([int]$bewaard."$($profielNaam)_Enabled"))"
        Set-NetFirewallProfile -Profile $profielNaam -Enabled $ingeschakeld `
            -DefaultInboundAction $bewaard."$($profielNaam)_DefaultInboundAction" `
            -DefaultOutboundAction $bewaard."$($profielNaam)_DefaultOutboundAction"
    }

    Get-NetFirewallRule -Group $firewallGroep -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskName $taakNaam -Confirm:$false -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $spoorIsolationScriptPad -Force -ErrorAction SilentlyContinue
    Remove-Item -Path $spoorStatePad -Recurse -Force -ErrorAction SilentlyContinue

    return [PSCustomObject]@{
        ComputerName = $env:COMPUTERNAME
    }
}

# ---------------------------------------------------------------- GetStatus

function Get-SpoorIsolationStatusResult {
    param()

    $regels = @(Get-NetFirewallRule -Group $firewallGroep -ErrorAction SilentlyContinue)
    $taak = Get-ScheduledTask -TaskName $taakNaam -ErrorAction SilentlyContinue
    # EERST Test-Path, net als Disable/Backup-SpoorIsolationStateIfNeeded hierboven: zo wordt
    # Get-ItemProperty nooit aangeroepen op een sleutel die niet bestaat.
    $bewaard = $null
    if (Test-Path -Path $spoorStatePad) {
        $bewaard = Get-ItemProperty -Path $spoorStatePad -ErrorAction SilentlyContinue
    }

    $isolatedAtUtc = $null
    $examiner = $null
    $reden = $null
    $managementHostIPv4 = $null
    if ($null -ne $bewaard) {
        $isolatedAtUtc = $bewaard.IsolatedAtUtc
        $examiner = $bewaard.Examiner
        $reden = $bewaard.Reason
        $managementHostIPv4 = $bewaard.ManagementHostIPv4
    }

    return [PSCustomObject]@{
        ComputerName       = $env:COMPUTERNAME
        IsIsolated         = ($regels.Count -gt 0)
        IsolatedAtUtc      = $isolatedAtUtc
        IsolatedBy         = $examiner
        Reason             = $reden
        ManagementHostIPv4 = $managementHostIPv4
        RuleCount          = $regels.Count
        SafetyTaskPresent  = ($null -ne $taak)
    }
}

# ---------------------------------------------------------------- Uitvoeren

switch ($Action) {
    'Enable' { Enable-SpoorIsolationResult -ManagementHostIPv4 $ManagementHostIPv4 -BlockedIPv4Ranges $BlockedIPv4Ranges -AllowDhcp $AllowDhcp -ConfirmSeconds $ConfirmSeconds -Examiner $Examiner -Reason $Reason -ScriptText $ScriptText }
    'Confirm' { Confirm-SpoorIsolationResult }
    'Disable' { Disable-SpoorIsolationResult }
    'GetStatus' { Get-SpoorIsolationStatusResult }
    default { throw "Spoor: onbekende Action '$Action' voor SpoorWorkgroupIsolationAction. Verwacht: Enable, Confirm, Disable of GetStatus." }
}
