function Get-SpoorVirusTotalSignal {
    <#
    .SYNOPSIS
        Verrijkt signalen over bestanden met een VirusTotal-controle (deel 10).

    .DESCRIPTION
        Zoekt de SHA-256-hash van elk ONDERWERP (SubjectType 'File') dat door minstens één
        regel al aangewezen is (via Get-SpoorSignalItem, dezelfde items als de allowlist
        gebruikt), vraagt die hashes op bij VirusTotal (Request-SpoorVirusTotalReport: cache,
        wachtrij, daglimiet) en maakt daar zelf signalen van met RuleId 'VT'. Draait bewust pas
        NA alle regels en VOOR de allowlist en Merge-SpoorSignal: zo kan een VT-signaal net als
        elk ander signaal onderdrukt worden (dezelfde Evidence => hetzelfde bestand) en telt
        VirusTotal als een onafhankelijke 'regel' mee voor Kritiek (bv. R1 + VT over hetzelfde
        bestand).

        Geeft bewust $null terug als VirusTotal niet aan staat (geen VirusTotal-sleutel in de
        configuratie, of VirusTotal.Enabled niet op $true): dan verandert er helemaal niets aan
        de analyse (geen extra rij in RuleResults, geen VT-sectie), voor wie deze functie nooit
        gebruikte configuraties ongemoeid laat.

        0 detecties bij VirusTotal geeft bewust GEEN signaal (een bekend, schoon bestand mag de
        analyse niet verzwaren), maar het rapport blijft wel zichtbaar bij de bevinding. Onbekend
        bij VirusTotal (nooit geziene hash) geeft net wel een signaal, met gewicht 0: louter
        informatief (zie Merge-SpoorSignal), het blijft bij de bevinding staan maar telt NIET mee
        voor Kritiek, want op zich is "nooit gezien" geen aanwijzing van iets fout.

    .PARAMETER Signal
        Alle signalen van de regels voor deze pc, VOOR de allowlist.

    .PARAMETER Data
        Hashtable: CollectorId -> lijst met items (voor Get-SpoorSignalItem).

    .PARAMETER Config
        De Spoor-configuratie.

    .PARAMETER Skip
        Komt overeen met -NoVirusTotal op Invoke-SpoorAnalysis/Invoke-SpoorCollection: slaat de
        controle over, maar blijft (als VirusTotal wél aan staat) zichtbaar in het rapport.

    .PARAMETER SleepCommand
        Doorgegeven aan Request-SpoorVirusTotalReport; zie daar.

    .EXAMPLE
        Get-SpoorVirusTotalSignal -Signal $alleSignalen -Data $perId -Config $config
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [PSCustomObject[]]
        $Signal,

        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $Data,

        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $Config,

        [Parameter()]
        [switch]
        $Skip,

        [Parameter()]
        [scriptblock]
        $SleepCommand
    )

    function Get-SpoorVirusTotalRuleResult {
        param([string]$Status = 'OK', [string]$Reason, [int]$SignalCount = 0, [long]$DurationMs = 0)
        [PSCustomObject]@{
            Id = 'VT'; Name = 'VirusTotal'; DisplayName = 'VirusTotal'; Version = '1.0.0'
            Status = $Status; Reason = $Reason; SignalCount = $SignalCount; DurationMs = $DurationMs
        }
    }

    if (-not $Config.Contains('VirusTotal') -or $null -eq $Config.VirusTotal -or -not $Config.VirusTotal.Contains('Enabled') -or -not $Config.VirusTotal.Enabled) {
        return $null
    }

    if ($Skip) {
        $reden = '-NoVirusTotal is opgegeven.'
        return [PSCustomObject]@{
            Status = 'Overgeslagen'; Reason = $reden; Requested = 0; FromCache = 0; Skipped = 0
            Signals = @(); Reports = @(); RuleResult = (Get-SpoorVirusTotalRuleResult -Status 'Overgeslagen' -Reason $reden)
        }
    }

    $klok = [System.Diagnostics.Stopwatch]::StartNew()

    # Per onderwerp (File) de hash zoeken via dezelfde items als de allowlist: zo hoort de hash
    # gegarandeerd bij HET bestand van dit signaal, en niet toevallig bij een ander item met
    # dezelfde Key (zie Get-SpoorSignalItem).
    $perSleutel = [ordered]@{}
    foreach ($s in ($Signal | Where-Object { $_.SubjectType -eq 'File' })) {
        if ($perSleutel.Contains($s.SubjectKey)) {
            continue
        }
        $items = @(Get-SpoorSignalItem -Signal $s -Data $Data)
        $hash = $items | Where-Object { $_.Sha256 } | Select-Object -First 1 -ExpandProperty Sha256
        if (-not $hash) {
            # Geen hash bekend (bv. Network-collector, of hashes uitgeschakeld): overslaan
            continue
        }
        $perSleutel[$s.SubjectKey] = [PSCustomObject]@{ Sha256 = "$hash".ToLowerInvariant(); Evidence = $s.Evidence; Subject = $s.Subject }
    }

    if ($perSleutel.Count -eq 0) {
        return [PSCustomObject]@{
            Status = 'OK'; Reason = $null; Requested = 0; FromCache = 0; Skipped = 0
            Signals = @(); Reports = @(); RuleResult = (Get-SpoorVirusTotalRuleResult -DurationMs $klok.ElapsedMilliseconds)
        }
    }

    $opties = @{ MaliciousThreshold = 3; MaliciousWeight = 5; LowDetectionWeight = 2 }
    if ($Config.Contains('Analysis') -and $Config.Analysis.Contains('VirusTotal') -and $null -ne $Config.Analysis.VirusTotal) {
        foreach ($sleutel in $Config.Analysis.VirusTotal.Keys) {
            $opties[$sleutel] = $Config.Analysis.VirusTotal[$sleutel]
        }
    }

    $hashes = @($perSleutel.Values.Sha256 | Select-Object -Unique)
    $status = 'OK'
    $reden = $null
    $resultaten = @()
    try {
        $vtParams = @{ Sha256 = $hashes; Config = $Config }
        if ($SleepCommand) {
            $vtParams.SleepCommand = $SleepCommand
        }
        $resultaten = @(Request-SpoorVirusTotalReport @vtParams)
    } catch {
        # Robuust: geen sleutel, geen internet, timeout, ... mag de rest van de analyse nooit
        # laten crashen. De controle wordt overgeslagen met deze reden, zichtbaar in het rapport.
        $status = 'Overgeslagen'
        $reden = $_.Exception.Message
        Write-SpoorLog -Message "VirusTotal-controle overgeslagen: $reden" -Level Warning -Component 'VirusTotal'
    }

    $perHash = @{}
    foreach ($r in $resultaten) {
        $perHash[$r.Sha256] = $r
    }

    $signalen = [System.Collections.Generic.List[PSCustomObject]]::new()
    $rapporten = [System.Collections.Generic.List[PSCustomObject]]::new()
    $overgeslagenAantal = 0

    foreach ($sleutel in $perSleutel.Keys) {
        $info = $perSleutel[$sleutel]
        $rapport = $perHash[$info.Sha256]
        if ($null -eq $rapport) {
            $overgeslagenAantal++
            continue
        }

        $rapporten.Add([PSCustomObject]@{
                SubjectKey = $sleutel; Sha256 = $rapport.Sha256; Status = $rapport.Status
                Malicious  = $rapport.Malicious; Suspicious = $rapport.Suspicious; Harmless = $rapport.Harmless; Undetected = $rapport.Undetected
                MeaningfulName = $rapport.MeaningfulName; FirstSeen = $rapport.FirstSeen; Link = $rapport.Link
                FromCache  = $rapport.FromCache; CheckedAtUtc = $rapport.CheckedAtUtc
            })

        if ($rapport.Status -eq 'Overgeslagen') {
            $overgeslagenAantal++
            continue
        }

        if ($rapport.Status -eq 'Gevonden') {
            $totaalEngines = $rapport.Malicious + $rapport.Suspicious + $rapport.Harmless + $rapport.Undetected
            if ($rapport.Malicious -ge $opties.MaliciousThreshold) {
                $signalen.Add([PSCustomObject]@{
                        RuleId = 'VT'; SubjectType = 'File'; SubjectKey = $sleutel; Subject = $info.Subject
                        Title  = 'Kwaadaardig bestand volgens VirusTotal'
                        Detail = "Door $($rapport.Malicious) van $totaalEngines antivirusprogramma's als kwaadaardig herkend."
                        Weight = [int]$opties.MaliciousWeight; MitreAttack = @(); Evidence = $info.Evidence; Timestamp = $rapport.CheckedAtUtc
                    })
            } elseif ($rapport.Malicious -ge 1 -or $rapport.Suspicious -ge 1) {
                $signalen.Add([PSCustomObject]@{
                        RuleId = 'VT'; SubjectType = 'File'; SubjectKey = $sleutel; Subject = $info.Subject
                        Title  = 'Mogelijk verdacht bestand volgens VirusTotal'
                        Detail = "Door $($rapport.Malicious) van $totaalEngines antivirusprogramma's als kwaadaardig herkend, $($rapport.Suspicious) als verdacht."
                        Weight = [int]$opties.LowDetectionWeight; MitreAttack = @(); Evidence = $info.Evidence; Timestamp = $rapport.CheckedAtUtc
                    })
            }
            # 0 detecties: bewust GEEN signaal (het rapport hierboven blijft wel zichtbaar)
        } elseif ($rapport.Status -eq 'Onbekend') {
            $signalen.Add([PSCustomObject]@{
                    RuleId = 'VT'; SubjectType = 'File'; SubjectKey = $sleutel; Subject = $info.Subject
                    Title  = 'Onbekend bij VirusTotal'
                    Detail = 'Onbekend bij VirusTotal: zeldzaam of nieuw bestand.'
                    Weight = 0; MitreAttack = @(); Evidence = $info.Evidence; Timestamp = $rapport.CheckedAtUtc
                })
        }
        # Status 'Fout': geen signaal; het rapport (met de fout erin) blijft wel zichtbaar
    }

    [PSCustomObject]@{
        Status    = $status
        Reason    = $reden
        Requested = $hashes.Count
        FromCache = @($resultaten | Where-Object { $_.FromCache }).Count
        Skipped   = $overgeslagenAantal
        Signals   = $signalen.ToArray()
        Reports   = $rapporten.ToArray()
        RuleResult = (Get-SpoorVirusTotalRuleResult -Status $status -Reason $reden -SignalCount $signalen.Count -DurationMs $klok.ElapsedMilliseconds)
    }
}
