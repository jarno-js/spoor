<#
.SYNOPSIS
    Collector C5: TCP- en UDP-verbindingen/luisterpoorten, gekoppeld aan het proces.

.DESCRIPTION
    Draait op de doel-pc in Windows PowerShell 5.1, standalone, en leest enkel. Eén object per
    verbinding of luisterpoort.

.PARAMETER Options
    IncludeListening, IncludeUdp (zie Collector.psd1) en ManagementHostIPAddress (door de kern
    generiek meegegeven, zie Invoke-SpoorComputerCollection): Spoor's eigen WinRM-verbinding
    naar dat IP wordt apart gemarkeerd (IsSpoorFootprint), niet stilzwijgend weggelaten.

.EXAMPLE
    .\Collect.ps1 -Options @{ IncludeUdp = $true }
#>
[CmdletBinding()]
param(
    [hashtable]
    $Options
)

if ($null -eq $Options) {
    $Options = @{}
}
$metLuisterend = $true
if ($Options.Contains('IncludeListening')) {
    $metLuisterend = [bool]$Options['IncludeListening']
}
$metUdp = $true
if ($Options.Contains('IncludeUdp')) {
    $metUdp = [bool]$Options['IncludeUdp']
}
$beheerPcIP = $null
if ($Options.Contains('ManagementHostIPAddress') -and $Options['ManagementHostIPAddress']) {
    $beheerPcIP = $Options['ManagementHostIPAddress']
}

function Test-SpoorLoopbackAddress {
    param([string]$Address)
    if (-not $Address) {
        return $false
    }
    return ($Address -eq '127.0.0.1' -or $Address -eq '::1' -or $Address -like '127.*')
}

function Test-SpoorWildcardAddress {
    # '0.0.0.0'/'::': geen echt adres, enkel "op elke interface" (altijd het geval bij Listen)
    param([string]$Address)
    return ($Address -eq '0.0.0.0' -or $Address -eq '::' -or -not $Address)
}

function Test-SpoorPrivateAddress {
    <#
    .SYNOPSIS
        $true als het adres RFC 1918 (IPv4), link-local, of een IPv6 ULA (fc00::/7) is.
        $null als het adres leeg, jokerteken, of niet te parsen is.
    #>
    param([string]$Address)

    if (Test-SpoorWildcardAddress -Address $Address) {
        return $null
    }
    $ip = $null
    if (-not [System.Net.IPAddress]::TryParse($Address, [ref]$ip)) {
        return $null
    }

    $bytes = $ip.GetAddressBytes()
    if ($ip.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork) {
        if ($bytes[0] -eq 10) { return $true }
        if ($bytes[0] -eq 172 -and $bytes[1] -ge 16 -and $bytes[1] -le 31) { return $true }
        if ($bytes[0] -eq 192 -and $bytes[1] -eq 168) { return $true }
        # 169.254.0.0/16: link-local (APIPA)
        if ($bytes[0] -eq 169 -and $bytes[1] -eq 254) { return $true }
        return $false
    }
    # fe80::/10: byte 0 = 0xFE, de bovenste 2 bits van byte 1 = 10
    if ($bytes[0] -eq 0xFE -and ($bytes[1] -band 0xC0) -eq 0x80) { return $true }
    # fc00::/7: de bovenste 7 bits van byte 0 = 1111 110x (0xFC of 0xFD)
    if ($bytes[0] -eq 0xFC -or $bytes[0] -eq 0xFD) { return $true }
    return $false
}

# Eén CIM-aanroep voor ALLE processen, niet één per verbinding (zelfde reden als in de
# collector Processes: tientallen verbindingen delen vaak hetzelfde proces).
$procesPerPid = @{}
try {
    foreach ($proces in (Get-CimInstance -ClassName Win32_Process -ErrorAction Stop)) {
        $procesPerPid[[int]$proces.ProcessId] = $proces
    }
} catch {
    Write-Verbose "Win32_Process kon niet opgehaald worden, ProcessName/-Path blijven leeg: $($_.Exception.Message)"
}

# WAAROM een apart pad, los van Win32_Process.ExecutablePath? Windows beschermt bepaalde
# processen (PPL: lsass.exe, services.exe, wininit.exe, en bv. svchost.exe zodra het luistert op
# een netwerkpoort) tegen de volledige module-informatie die WMI daarvoor nodig heeft: WMI geeft
# dan gewoon een LEEG ExecutablePath, ook al bestaat het proces wel degelijk. Met een leeg pad
# kan regel R4 (UnusualPort) zijn IgnoreProcessPaths ('C:\Windows\*') niet laten werken, en viel
# zo'n beveiligd proces vroeger ten onrechte terug op enkel de procesnaam (vals alarm: Windows'
# eigen lsass.exe/services.exe/svchost.exe op een dynamische RPC-poort). .NET's Process.Path
# (via Get-Process) haalt het pad onderweg op met QueryFullProcessImageName, een Win32-functie
# die WEL werkt met beperkte rechten (ook voor PPL): dat pad wordt dus enkel geprobeerd als WMI
# niets gaf, en maar ÉÉN keer per uniek PID (zelfde reden als Win32_Process hierboven: tientallen
# verbindingen delen vaak hetzelfde proces). Blijft ook dat leeg, dan blijft het pad gewoon leeg
# (geen fout): PathSource zegt WAAR het pad (niet) vandaan kwam, zodat een onderzoeker en regel
# R4 het verschil kunnen zien tussen "geen pad gevonden" en "pad niet eens geprobeerd".
$padInfoPerPid = @{}
foreach ($procesId in $procesPerPid.Keys) {
    $wmiPad = $procesPerPid[$procesId].ExecutablePath
    if ($wmiPad) {
        $padInfoPerPid[$procesId] = @{ Pad = $wmiPad; Bron = 'WMI' }
        continue
    }
    $procesPad = $null
    try {
        $procesInfo = Get-Process -Id $procesId -ErrorAction Stop
        if ($procesInfo.Path) {
            $procesPad = $procesInfo.Path
        }
    } catch {
        Write-Verbose "Get-Process voor PID ${procesId} gaf geen pad: $($_.Exception.Message)"
    }
    $padInfoPerPid[$procesId] = @{ Pad = $procesPad; Bron = $(if ($procesPad) { 'Proces' } else { 'Onbekend' }) }
}

$relevanteStates = @('Established', 'Listen', 'SynSent', 'CloseWait', 'TimeWait')
$ruw = [System.Collections.Generic.List[hashtable]]::new()

try {
    foreach ($verbinding in (Get-NetTCPConnection -ErrorAction Stop | Where-Object { $_.State -in $relevanteStates })) {
        if ($verbinding.State -eq 'Listen' -and -not $metLuisterend) {
            continue
        }
        $ruw.Add(@{
                Protocol      = 'TCP'
                State         = "$($verbinding.State)"
                LocalAddress  = "$($verbinding.LocalAddress)"
                LocalPort     = [int]$verbinding.LocalPort
                RemoteAddress = "$($verbinding.RemoteAddress)"
                RemotePort    = [int]$verbinding.RemotePort
                OwningProcess = [int]$verbinding.OwningProcess
            })
    }
} catch {
    Write-Error -Message "Get-NetTCPConnection: $($_.Exception.Message)"
}

if ($metUdp) {
    try {
        foreach ($eindpunt in (Get-NetUDPEndpoint -ErrorAction Stop)) {
            $ruw.Add(@{
                    Protocol      = 'UDP'
                    State         = $null
                    LocalAddress  = "$($eindpunt.LocalAddress)"
                    LocalPort     = [int]$eindpunt.LocalPort
                    RemoteAddress = $null
                    RemotePort    = $null
                    OwningProcess = [int]$eindpunt.OwningProcess
                })
        }
    } catch {
        Write-Error -Message "Get-NetUDPEndpoint: $($_.Exception.Message)"
    }
}

# Welke (Protocol, LocalPort) ergens als Listen (TCP) gezien is: nodig om bij een Established-
# verbinding te bepalen of DIT proces de verbinding ontving (op een poort waarop het luistert,
# dus Inbound) of zelf opzette (vanaf een gewone, niet-luisterende poort, dus Outbound). UDP telt
# hier ook mee: een UDP-eindpunt is per definitie altijd "luisterend" op zijn lokale poort.
$luisterendePoorten = [System.Collections.Generic.HashSet[string]]::new()
foreach ($item in $ruw) {
    if ($item.Protocol -eq 'UDP' -or $item.State -eq 'Listen') {
        $luisterendePoorten.Add("$($item.Protocol)|$($item.LocalPort)") | Out-Null
    }
}

foreach ($item in $ruw) {
    $proces = $procesPerPid[$item.OwningProcess]
    $procesGemaakt = $null
    if ($null -ne $proces -and $null -ne $proces.CreationDate) {
        $procesGemaakt = $proces.CreationDate.ToUniversalTime().ToString('o')
    }

    $richting = 'Outbound'
    if ($item.Protocol -eq 'UDP' -or $item.State -eq 'Listen') {
        $richting = 'Listen'
    } elseif ($item.State -eq 'SynSent') {
        # SYN_SENT betekent letterlijk: WIJ proberen een verbinding op te zetten
        $richting = 'Outbound'
    } elseif ($luisterendePoorten.Contains("$($item.Protocol)|$($item.LocalPort)")) {
        # Established/CloseWait/TimeWait op een poort waarop dit proces (ook) luistert: een
        # ander toestel zette de verbinding op, dit proces nam ze aan
        $richting = 'Inbound'
    }

    $isLoopback = (Test-SpoorLoopbackAddress -Address $item.LocalAddress) -or (Test-SpoorLoopbackAddress -Address $item.RemoteAddress)
    $isPrivateRemote = Test-SpoorPrivateAddress -Address $item.RemoteAddress

    $isSpoorVoetafdruk = $false
    if ($beheerPcIP -and $item.LocalPort -eq 5986 -and $item.RemoteAddress -eq $beheerPcIP) {
        $isSpoorVoetafdruk = $true
    }

    $padInfo = $padInfoPerPid[$item.OwningProcess]

    [PSCustomObject]@{
        Protocol         = $item.Protocol
        State            = $item.State
        LocalAddress     = $item.LocalAddress
        LocalPort        = $item.LocalPort
        RemoteAddress    = $item.RemoteAddress
        RemotePort       = $item.RemotePort
        OwningProcess    = $item.OwningProcess
        ProcessName      = $(if ($proces) { $proces.Name })
        ProcessPath      = $(if ($padInfo) { $padInfo.Pad })
        PathSource       = $(if ($padInfo) { $padInfo.Bron } else { 'Onbekend' })
        ProcessCreated   = $procesGemaakt
        IsLoopback       = $isLoopback
        IsPrivateRemote  = $isPrivateRemote
        Direction        = $richting
        IsSpoorFootprint = $isSpoorVoetafdruk
        Key              = "$($item.Protocol)|$($item.LocalAddress)|$($item.LocalPort)|$($item.RemoteAddress)|$($item.RemotePort)|$($item.OwningProcess)".ToLowerInvariant()
    }
}
