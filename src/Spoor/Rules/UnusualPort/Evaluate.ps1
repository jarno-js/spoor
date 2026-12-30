<#
.SYNOPSIS
    Regel R4: een uitgaande verbinding naar, of een luisterende poort op, een poort die niet in
    AllowedPorts staat.

.DESCRIPTION
    AllowedPorts (Global en PerProcess) in de configuratie zegt wat normaal is. Een
    niet-toegelaten UITGAANDE verbinding kan command-and-control zijn; een niet-toegelaten
    LUISTERENDE poort kan een achterdeur zijn die een aanvaller zelf opende. Beide zijn een
    signaal, maar een luisterende poort weegt op zich al zwaarder in gevaar (iemand van buiten
    kan er NAARTOE verbinden) dan één enkele uitgaande verbinding; vandaar aparte gewichten.

    Gebruikt bewust de Direction die de collector zelf al bepaalde (zie Collectors/Network/
    Collect.ps1) in plaats van enkel op State te filteren: Established geldt voor BEIDE
    richtingen (een inkomende verbinding naar bv. de eigen WinRM-poort staat ook in
    Established), en de RemotePort van een INKOMENDE verbinding is toeval (de ephemere poort
    van de andere kant) — die tegen AllowedPorts houden zou vrijwel elke inkomende verbinding
    een vals signaal geven.

    Eén signaal per uniek proces + poort, ook al zijn er meerdere losse verbindingen (bv.
    naar meerdere IP's op dezelfde poort): de betrokken adressen komen samen in Detail.

.PARAMETER Context
    Zie Rules/README.md. Options: zie Rule.psd1. Context.AllowedPorts: Global/PerProcess.

.EXAMPLE
    .\Evaluate.ps1 -Context $context
#>
[CmdletBinding()]
param(
    [hashtable]
    $Context
)

function Test-NetworkItemUitgesloten {
    param($Item, $Options)
    if ($Options.IgnoreLoopback -and $Item.IsLoopback) {
        return $true
    }
    if ($Item.IsSpoorFootprint) {
        return $true
    }
    if ($Item.OwningProcess -in @(0, 4)) {
        # 0 = Idle, 4 = System: geen "programma" waar een onderzoeker iets aan heeft
        return $true
    }
    if ($Item.ProcessPath) {
        foreach ($patroon in $Options.IgnoreProcessPaths) {
            if ($Item.ProcessPath -like $patroon) {
                return $true
            }
        }
    }
    return $false
}

function Test-PortToegelaten {
    param([int]$Port, [string]$ProcessName, [hashtable]$AllowedPorts)
    if ($AllowedPorts.Contains('Global') -and $Port -in @($AllowedPorts.Global)) {
        return $true
    }
    # PowerShell-hashtables zijn niet hoofdlettergevoelig: 'Teams.exe' en 'teams.exe' zijn
    # hier al dezelfde sleutel, zonder extra werk.
    if ($ProcessName -and $AllowedPorts.Contains('PerProcess') -and $AllowedPorts.PerProcess.Contains($ProcessName)) {
        if ($Port -in @($AllowedPorts.PerProcess[$ProcessName])) {
            return $true
        }
    }
    return $false
}

$opties = $Context.Options
$toegelatenPoorten = $Context.AllowedPorts
if ($null -eq $toegelatenPoorten) {
    $toegelatenPoorten = @{}
}

$groepen = [ordered]@{}

foreach ($item in $Context.Collectors.Network) {
    if (Test-NetworkItemUitgesloten -Item $item -Options $opties) {
        continue
    }

    $pad = "$($item.ProcessPath)" -replace '^\\\\\?\\', ''
    $subjectType = 'File'
    $subjectKey = $pad.ToLowerInvariant()
    $subject = $pad
    if (-not $pad) {
        $subjectType = 'Process'
        $subjectKey = "$($item.ProcessName)|$($item.OwningProcess)".ToLowerInvariant()
        $subject = "$($item.ProcessName) (PID $($item.OwningProcess))"
    }

    $soort = $null
    $poort = $null
    $adres = $null
    if ($item.Direction -eq 'Outbound' -and $item.State -in @('Established', 'SynSent')) {
        if (Test-PortToegelaten -Port $item.RemotePort -ProcessName $item.ProcessName -AllowedPorts $toegelatenPoorten) {
            continue
        }
        $soort = 'Outbound'
        $poort = $item.RemotePort
        $adres = $item.RemoteAddress
    } elseif ($item.Direction -eq 'Listen') {
        if (Test-PortToegelaten -Port $item.LocalPort -ProcessName $item.ProcessName -AllowedPorts $toegelatenPoorten) {
            continue
        }
        $soort = 'Listen'
        $poort = $item.LocalPort
        $adres = $item.LocalAddress
    } else {
        continue
    }

    $sleutel = "$soort|$subjectKey|$poort"
    if (-not $groepen.Contains($sleutel)) {
        $groepen[$sleutel] = @{
            Soort           = $soort; SubjectType = $subjectType; SubjectKey = $subjectKey; Subject = $subject; Poort = $poort
            Adressen        = [System.Collections.Generic.List[string]]::new()
            Sleutels        = [System.Collections.Generic.List[string]]::new()
            IsPrivateRemote = $true
        }
    }
    $groep = $groepen[$sleutel]
    if ($adres -and -not $groep.Adressen.Contains($adres)) {
        $groep.Adressen.Add($adres)
    }
    if ($item.Key -and -not $groep.Sleutels.Contains($item.Key)) {
        $groep.Sleutels.Add($item.Key)
    }
    if ($soort -eq 'Outbound' -and $item.IsPrivateRemote -eq $false) {
        $groep.IsPrivateRemote = $false
    }
}

foreach ($sleutel in $groepen.Keys) {
    $groep = $groepen[$sleutel]
    $bewijs = @($groep.Sleutels | ForEach-Object { [PSCustomObject]@{ CollectorId = 'C5'; Key = $_ } })

    if ($groep.SubjectType -eq 'Process') {
        # Het pad van dit proces kon NERGENS bepaald worden (niet via WMI, niet via Get-Process
        # in de collector zelf, zie Collectors/Network/Collect.ps1 - PathSource 'Onbekend'):
        # zonder pad kan IgnoreProcessPaths niet werken, en de procesNAAM alleen bewijst niets
        # (malware kan zich net zo goed "svchost.exe" noemen als het echte systeemproces). Daarom
        # GEEN Waarschuwing op basis van enkel de naam, enkel een informatief signaal (gewicht
        # 0): dat blijft zichtbaar bij de bevinding (telt dus mee als Spoor toch al iets anders
        # over dit proces vond), maar telt zelf niet mee voor Kritiek (zie Merge-SpoorSignal) -
        # exact dezelfde afweging als een VT-signaal "onbekend bij VirusTotal" (zie
        # Get-SpoorVirusTotalSignal en Rules/README.md).
        [PSCustomObject]@{
            RuleId      = 'R4'
            SubjectType = $groep.SubjectType
            SubjectKey  = $groep.SubjectKey
            Subject     = $groep.Subject
            Title       = 'Pad van het proces kon niet bepaald worden'
            Detail      = "$($groep.Subject) gebruikt poort $($groep.Poort) ($($groep.Soort)), maar het volledige pad van het proces kon niet bepaald worden (ook niet via Get-Process): op de naam alleen is dit geen betrouwbare aanwijzing."
            Weight      = 0
            MitreAttack = @()
            Evidence    = $bewijs
            Timestamp   = $null
        }
    } elseif ($groep.Soort -eq 'Outbound') {
        $gewicht = $opties.OutboundWeight
        if (-not $groep.IsPrivateRemote) {
            $gewicht += $opties.PublicRemoteExtraWeight
        }
        [PSCustomObject]@{
            RuleId      = 'R4'
            SubjectType = $groep.SubjectType
            SubjectKey  = $groep.SubjectKey
            Subject     = $groep.Subject
            Title       = "Uitgaande verbinding naar een niet-toegelaten poort ($($groep.Poort))"
            Detail      = "Verbonden met poort $($groep.Poort) op: $($groep.Adressen -join ', ')."
            Weight      = [int]$gewicht
            MitreAttack = @('T1571')
            Evidence    = $bewijs
            Timestamp   = $null
        }
    } else {
        [PSCustomObject]@{
            RuleId      = 'R4'
            SubjectType = $groep.SubjectType
            SubjectKey  = $groep.SubjectKey
            Subject     = $groep.Subject
            Title       = "Luistert op een niet-toegelaten poort ($($groep.Poort)): mogelijke achterdeur"
            Detail      = "Luistert op poort $($groep.Poort) op: $($groep.Adressen -join ', ')."
            Weight      = [int]$opties.ListenWeight
            MitreAttack = @('T1571')
            Evidence    = $bewijs
            Timestamp   = $null
        }
    }
}
