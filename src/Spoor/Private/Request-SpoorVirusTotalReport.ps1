function Request-SpoorVirusTotalReport {
    <#
    .SYNOPSIS
        Vraagt VirusTotal-rapporten op voor een of meerdere hashes: met cache, een wachtrij
        (snelheidslimiet) en een daglimiet.

    .DESCRIPTION
        De ene cache en wachtrij worden gedeeld door zowel de publieke Get-SpoorVirusTotalReport
        (handmatige controle) als de verrijking tijdens de analyse (Get-SpoorVirusTotalSignal):
        beide roepen deze functie aan, zodat een hash die net opgevraagd is niet toch twee keer
        geteld wordt voor de daglimiet.

        Snelheidslimiet (RequestsPerMinute): een glijdend venster van 60 seconden. Wordt de
        limiet bereikt, dan wordt gewacht (met voortgang, bv. "VirusTotal: 3/10, wacht 45 s
        (limiet 4/min)") via SleepCommand. Het venster schuift NIET mee met de echte klok maar
        met exact het aantal seconden dat (eventueel nep) geslapen is: anders zou een test die
        niet echt wacht (zie SleepCommand) nooit een vol venster kunnen simuleren, en zou de
        limiet bij echt gebruik ook nooit kloppen als de aanvragen zelf wat tijd kosten.

        Daglimiet (DailyLimit): een teller in de cache, per datum (UTC). Eens bereikt, worden de
        resterende hashes in deze aanroep NIET meer opgevraagd (Status 'Overgeslagen'): geen zin
        om de limiet nog meer te overschrijden, en de aanroeper (Get-SpoorVirusTotalSignal) kan
        dat duidelijk tonen.

        Geen API-sleutel gevonden: deze functie gooit dan een (terminating) fout. De aanroeper
        vangt die op en laat de rest van de analyse gewoon doorgaan; zie Get-SpoorVirusTotalSignal.

    .PARAMETER Sha256
        Een of meerdere SHA-256-hashes.

    .PARAMETER Config
        De Spoor-configuratie (VirusTotal.* en Output.Path, voor de cache).

    .PARAMETER SleepCommand
        Scriptblok dat het aantal seconden wachten krijgt. Standaard Start-Sleep; tests geven
        hier een scriptblok dat niet echt wacht, zodat de wachtrij-logica getest kan worden
        zonder de testloop te vertragen.

    .EXAMPLE
        Request-SpoorVirusTotalReport -Sha256 $hashes -Config $config

        Geeft, in dezelfde volgorde als -Sha256, één rapport per hash terug.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string[]]
        $Sha256,

        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $Config,

        [Parameter()]
        [scriptblock]
        $SleepCommand = { param($Seconden) Start-Sleep -Seconds $Seconden }
    )

    $vt = @{}
    if ($Config.Contains('VirusTotal') -and $null -ne $Config.VirusTotal) {
        $vt = $Config.VirusTotal
    }

    $apiKey = Get-SpoorVirusTotalApiKey -Config $Config
    if (-not $apiKey) {
        $naamVariabele = 'SPOOR_VT_APIKEY'
        if ($vt.Contains('ApiKeyEnvVar') -and $vt.ApiKeyEnvVar) {
            $naamVariabele = $vt.ApiKeyEnvVar
        }
        throw "Spoor: geen VirusTotal-API-sleutel gevonden. Zet de omgevingsvariabele '$naamVariabele'."
    }

    $requestsPerMinute = 4
    if ($vt.Contains('RequestsPerMinute')) { $requestsPerMinute = [int]$vt.RequestsPerMinute }
    $dailyLimit = 500
    if ($vt.Contains('DailyLimit')) { $dailyLimit = [int]$vt.DailyLimit }
    $cacheDays = 7
    if ($vt.Contains('CacheDays')) { $cacheDays = [int]$vt.CacheDays }
    $notFoundCacheDays = 1
    if ($vt.Contains('NotFoundCacheDays')) { $notFoundCacheDays = [int]$vt.NotFoundCacheDays }
    $timeoutSeconds = 20
    if ($vt.Contains('TimeoutSeconds')) { $timeoutSeconds = [int]$vt.TimeoutSeconds }

    $cachePad = Join-Path -Path (Join-Path -Path $Config.Output.Path -ChildPath 'Cache') -ChildPath 'virustotal.json'
    $cache = Get-SpoorVirusTotalCache -Path $cachePad

    $vandaag = [datetime]::UtcNow.ToString('yyyy-MM-dd')
    if ("$($cache.DailyCounter.Date)" -ne $vandaag) {
        $cache.DailyCounter = @{ Date = $vandaag; Count = 0 }
    }

    $gevraagdeHashes = @($Sha256 | ForEach-Object { $_.ToLowerInvariant() })
    $uniekeHashes = @($gevraagdeHashes | Select-Object -Unique)
    $resultatenPerHash = @{}
    $opTeVragen = [System.Collections.Generic.List[string]]::new()

    foreach ($hash in $uniekeHashes) {
        $entry = $null
        if ($cache.Entries.ContainsKey($hash)) {
            $entry = $cache.Entries[$hash]
        }
        if ($null -ne $entry -and $entry.CheckedAtUtc) {
            $geldigheidDagen = $cacheDays
            if ("$($entry.Status)" -eq 'Onbekend') { $geldigheidDagen = $notFoundCacheDays }
            try {
                $gecontroleerdOp = [datetime]::Parse("$($entry.CheckedAtUtc)", [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
            } catch {
                $gecontroleerdOp = [datetime]::MinValue
            }
            if (([datetime]::UtcNow - $gecontroleerdOp).TotalDays -lt $geldigheidDagen) {
                $resultatenPerHash[$hash] = [PSCustomObject]@{
                    Sha256 = $hash; Status = "$($entry.Status)"
                    Malicious = $entry.Malicious; Suspicious = $entry.Suspicious; Harmless = $entry.Harmless; Undetected = $entry.Undetected
                    MeaningfulName = $entry.MeaningfulName; FirstSeen = $entry.FirstSeen
                    Link = "https://www.virustotal.com/gui/file/$hash"
                    FromCache = $true; CheckedAtUtc = "$($entry.CheckedAtUtc)"
                }
                continue
            }
        }
        $opTeVragen.Add($hash)
    }

    # Glijdend venster: zie de WHY-uitleg hierboven over $virtueleNu
    $tijdstippen = [System.Collections.Generic.List[datetime]]::new()
    $virtueleNu = [datetime]::UtcNow
    $totaalOpTeVragen = $opTeVragen.Count
    $voltooid = 0
    $ietsNieuwOpgevraagd = $false

    foreach ($hash in $opTeVragen) {
        if ($cache.DailyCounter.Count -ge $dailyLimit) {
            $resultatenPerHash[$hash] = [PSCustomObject]@{
                Sha256 = $hash; Status = 'Overgeslagen'; Malicious = $null; Suspicious = $null; Harmless = $null; Undetected = $null
                MeaningfulName = $null; FirstSeen = $null; Link = "https://www.virustotal.com/gui/file/$hash"
                FromCache = $false; CheckedAtUtc = [datetime]::UtcNow.ToString('o')
            }
            continue
        }

        $tijdstippen = [System.Collections.Generic.List[datetime]]@($tijdstippen | Where-Object { ($virtueleNu - $_).TotalSeconds -lt 60 })
        if ($tijdstippen.Count -ge $requestsPerMinute) {
            $oudste = @($tijdstippen | Sort-Object)[0]
            $wachtSeconden = [int][math]::Ceiling(60 - ($virtueleNu - $oudste).TotalSeconds)
            if ($wachtSeconden -lt 1) { $wachtSeconden = 1 }
            Write-SpoorLog -Message "VirusTotal: $($voltooid + 1)/$totaalOpTeVragen, wacht $wachtSeconden s (limiet $requestsPerMinute/min)" -Level Info -Component 'VirusTotal'
            & $SleepCommand $wachtSeconden
            $virtueleNu = $virtueleNu.AddSeconds($wachtSeconden)
            $tijdstippen = [System.Collections.Generic.List[datetime]]@($tijdstippen | Where-Object { ($virtueleNu - $_).TotalSeconds -lt 60 })
        }
        $tijdstippen.Add($virtueleNu)

        $ruw = Invoke-SpoorVirusTotalRequest -Sha256 $hash -ApiKey $apiKey -TimeoutSeconds $timeoutSeconds -SleepCommand $SleepCommand
        $voltooid++
        $ietsNieuwOpgevraagd = $true
        $nu = [datetime]::UtcNow.ToString('o')

        $resultatenPerHash[$hash] = [PSCustomObject]@{
            Sha256 = $hash; Status = $ruw.Status
            Malicious = $ruw.Malicious; Suspicious = $ruw.Suspicious; Harmless = $ruw.Harmless; Undetected = $ruw.Undetected
            MeaningfulName = $ruw.MeaningfulName; FirstSeen = $ruw.FirstSeen
            Link = "https://www.virustotal.com/gui/file/$hash"
            FromCache = $false; CheckedAtUtc = $nu
        }

        # Elke echte aanvraag telt mee voor de daglimiet, ook een Fout (de quota bij VirusTotal
        # is al verbruikt). Enkel Gevonden/Onbekend wordt gecached: een Fout kan voorbijgaand
        # zijn (bv. een korte netwerkstoring) en verdient een nieuwe kans bij de volgende run.
        $cache.DailyCounter.Count++
        if ($ruw.Status -ne 'Fout') {
            $cache.Entries[$hash] = @{
                Sha256 = $hash; Status = $ruw.Status
                Malicious = $ruw.Malicious; Suspicious = $ruw.Suspicious; Harmless = $ruw.Harmless; Undetected = $ruw.Undetected
                MeaningfulName = $ruw.MeaningfulName; FirstSeen = $ruw.FirstSeen; CheckedAtUtc = $nu
            }
        }
    }

    if ($ietsNieuwOpgevraagd) {
        try {
            Set-SpoorVirusTotalCache -Path $cachePad -Cache $cache -Confirm:$false
        } catch {
            Write-SpoorLog -Message "De VirusTotal-cache ($cachePad) kon niet weggeschreven worden: $($_.Exception.Message)" -Level Warning -Component 'VirusTotal'
        }
    }

    foreach ($hash in $gevraagdeHashes) {
        $resultatenPerHash[$hash]
    }
}
