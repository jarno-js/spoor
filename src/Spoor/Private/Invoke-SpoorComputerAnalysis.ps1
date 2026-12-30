function Invoke-SpoorComputerAnalysis {
    <#
    .SYNOPSIS
        Beoordeelt de sporen van één pc met de ingeschakelde regels.

    .DESCRIPTION
        Voert elke regel uit, past de allowlist toe en combineert de overblijvende signalen tot
        bevindingen. Schrijft niets weg: waar het resultaat komt, hangt ervan af of de run al
        verzegeld is, en dat beslist de aanroeper.

    .PARAMETER Config
        De configuratie (van Get-SpoorConfig).

    .PARAMETER RunPath
        De run-map.

    .PARAMETER Computer
        Het overzicht van de pc: de inhoud van collection.json.

    .PARAMETER NoVirusTotal
        Slaat de VirusTotal-controle over (deel 10). Zie Get-SpoorVirusTotalSignal.

    .EXAMPLE
        Invoke-SpoorComputerAnalysis -Config $config -RunPath $run.Path -Computer $run.Computers[0]

        Geeft de inhoud van analysis.json terug als object.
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
        $RunPath,

        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [PSCustomObject]
        $Computer,

        [Parameter()]
        [switch]
        $NoVirusTotal
    )

    $naam = $Computer.ComputerName
    $map = Join-Path -Path $RunPath -ChildPath $naam

    $status = @{}
    $perNaam = @{}
    $perId = @{}
    foreach ($collector in $Computer.Collectors) {
        $status[$collector.Collector] = $collector.Status
        if ($collector.Status -ne 'OK') {
            continue
        }
        try {
            $bestand = Join-Path -Path $map -ChildPath "$($collector.CollectorId)-$($collector.Collector).json"
            $envelop = Get-Content -LiteralPath $bestand -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
            $perNaam[$collector.Collector] = @($envelop.Data | Where-Object { $null -ne $_ })
            $perId[$collector.CollectorId] = $perNaam[$collector.Collector]
        } catch {
            $status[$collector.Collector] = 'Fout'
            Write-SpoorLog -Message "De gegevens van $($collector.Collector) zijn onleesbaar: $($_.Exception.Message)" -Level Warning -ComputerName $naam -Component 'Analysis'
        }
    }

    $baseline = $null
    $diffPad = Join-Path -Path $map -ChildPath 'baseline-diff.json'
    if (Test-Path -LiteralPath $diffPad -PathType Leaf) {
        try {
            $baseline = Get-Content -LiteralPath $diffPad -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        } catch {
            $baseline = [PSCustomObject]@{ Status = 'Fout'; Message = "baseline-diff.json is onleesbaar: $($_.Exception.Message)"; Skipped = @(); Changes = @() }
        }
    }
    $verschillen = $null
    if ($null -ne $baseline -and $baseline.Status -eq 'OK') {
        $verschillen = @($baseline.Changes)
    }

    $uitgevers = @()
    if ($Config.Contains('TrustedPublishers')) {
        $uitgevers = @($Config.TrustedPublishers)
    }
    $allowlist = @()
    if ($Config.Contains('Allowlist') -and $null -ne $Config.Allowlist) {
        $allowlist = @($Config.Allowlist)
    }
    # De eigen voetafdruk van het Spoor-account (zijn profielmap) EERST: dat geldt voor élke
    # regel en moet altijd gelden, ongeacht de Allowlist van de gebruiker. Toch zichtbaar (niet
    # stil weg): Test-SpoorAllowlist laat het bijhorende signaal in Suppressed terechtkomen, met
    # deze Reason.
    $spoorAccountNaam = Get-SpoorAccountName -Config $Config
    $allowlist = @(@{ Path = "*\Users\$spoorAccountNaam\*"; Reason = "Spoor-voetafdruk: eigen profiel van het Spoor-account ($spoorAccountNaam)." }) + $allowlist
    # Enkel de sleutels die Merge-SpoorSignal ECHT als parameter kent (CriticalMinRules,
    # WarningMinWeight) mogen er rechtstreeks SPLAT in: Config.Analysis bevat sinds deel 10 ook
    # de sub-hashtable VirusTotal (voor Get-SpoorVirusTotalSignal, zie hierboven), en die
    # rechtstreeks meesplatten gaf "A parameter cannot be found that matches parameter name
    # 'VirusTotal'". Generiek filteren op (Get-Command Merge-SpoorSignal).Parameters in plaats
    # van een vaste lijst: een latere, nieuwe sub-sleutel in Analysis breekt dit dan niet
    # opnieuw. Common parameters (Verbose, ErrorAction, ...) horen hier nooit bij, vandaar de
    # uitsluiting: die zijn geen "drempel" uit de configuratie.
    $drempels = @{}
    if ($Config.Contains('Analysis') -and $null -ne $Config.Analysis) {
        $commonParameters = @([System.Management.Automation.Cmdlet]::CommonParameters) + @([System.Management.Automation.Cmdlet]::OptionalCommonParameters)
        $bekendeParameters = @((Get-Command -Name 'Merge-SpoorSignal').Parameters.Keys | Where-Object { $_ -notin $commonParameters })
        foreach ($sleutel in $Config.Analysis.Keys) {
            if ($sleutel -in $bekendeParameters) {
                $drempels[$sleutel] = $Config.Analysis[$sleutel]
            }
        }
    }

    # Eerst ALLE signalen van ALLE regels verzamelen, nog zonder allowlist: de VirusTotal-
    # verrijking hieronder moet over elk signaal kunnen kijken (ook dat van een regel die pas
    # later in de lijst draait), en de allowlist moet ook de VT-signalen zelf kunnen onderdrukken
    # (anders zou een toegelaten bestand toch als Kritiek gemeld worden via enkel VT + een
    # andere regel). Vandaar deze volgorde: regels -> VirusTotal -> allowlist -> combineren.
    $alleSignalen = [System.Collections.Generic.List[PSCustomObject]]::new()
    $regels = @(Get-SpoorRule | Where-Object { $_.Name -in $Config.Rules.Enabled })

    $regelResultaten = foreach ($regel in $regels) {
        $klok = [System.Diagnostics.Stopwatch]::StartNew()
        $nodig = Get-SpoorRuleBlocker -Rule $regel -CollectorStatus $status -Baseline $baseline -ComputerName $naam
        $resultaat = [PSCustomObject]@{
            Id          = $regel.Id
            Name        = $regel.Name
            DisplayName = $regel.DisplayName
            Version     = $regel.Version
            Status      = 'OK'
            Reason      = $nodig.Reason
            SignalCount = 0
            DurationMs  = 0
        }

        if (-not $nodig.CanRun) {
            $resultaat.Status = 'Overgeslagen'
            Write-SpoorLog -Message "Regel $($regel.Id) overgeslagen: $($nodig.Reason)" -Level Warning -ComputerName $naam -Component "Rule:$($regel.Name)"
        } else {
            try {
                $context = @{
                    ComputerName      = $naam
                    # Een kopie van de lijst: een regel die er iets aan toevoegt, beïnvloedt de volgende niet
                    Collectors        = $perNaam.Clone()
                    BaselineDiff      = $verschillen
                    Options           = Merge-SpoorOption -Default $regel.DefaultOptions -Section $Config.Rules -Name $regel.Name
                    TrustedPublishers = $uitgevers
                    # Deel 9: welke poorten als normaal gelden (regel R4, UnusualPort)
                    AllowedPorts      = $(if ($Config.Contains('AllowedPorts') -and $null -ne $Config.AllowedPorts) { $Config.AllowedPorts } else { @{} })
                }
                # Eerst alles verzamelen: faalt de regel halverwege, dan telt er niets van mee
                $gevonden = @(Invoke-SpoorRule -Rule $regel -Context $context)
                $resultaat.SignalCount = $gevonden.Count
                foreach ($signaal in $gevonden) {
                    $alleSignalen.Add($signaal)
                }
            } catch {
                $resultaat.Status = 'Fout'
                $resultaat.Reason = $_.Exception.Message
                Write-SpoorLog -Message "Regel $($regel.Id) is mislukt: $($_.Exception.Message)" -Level Error -ComputerName $naam -Component "Rule:$($regel.Name)"
            }
        }
        $resultaat.DurationMs = $klok.ElapsedMilliseconds
        $resultaat
    }

    # VirusTotal-verrijking (deel 10): geeft $null terug als VirusTotal niet aan staat in de
    # configuratie, en dan verandert er verder niets (geen extra regel-rij, geen VT-sectie).
    $vtResultaat = Get-SpoorVirusTotalSignal -Signal $alleSignalen.ToArray() -Data $perId -Config $Config -Skip:$NoVirusTotal
    $regelsVoorMerge = $regels
    if ($null -ne $vtResultaat) {
        $regelResultaten = @($regelResultaten) + @($vtResultaat.RuleResult)
        foreach ($signaal in $vtResultaat.Signals) {
            $alleSignalen.Add($signaal)
        }
        $regelsVoorMerge = @($regels) + @([PSCustomObject]@{ Id = 'VT'; Recommendation = 'Bekijk het VirusTotal-rapport via de link. Verwijder of isoleer het bestand nooit enkel op basis hiervan; onderzoek het eerst zelf (false positives komen voor).' })
    }

    # Nu pas de allowlist, over ALLE signalen samen (regels + VirusTotal)
    $signalen = [System.Collections.Generic.List[PSCustomObject]]::new()
    $onderdrukt = [System.Collections.Generic.List[PSCustomObject]]::new()
    foreach ($signaal in $alleSignalen) {
        $items = @(Get-SpoorSignalItem -Signal $signaal -Data $perId)
        $uitzondering = Test-SpoorAllowlist -Signal $signaal -Item $items -Allowlist $allowlist
        if ($null -ne $uitzondering) {
            # Niet weggooien: wie het rapport leest, moet kunnen nagaan wat er verzwegen is
            $onderdrukt.Add([PSCustomObject]@{ Reason = $uitzondering.Reason; Allowlist = $uitzondering; Signal = $signaal })
        } else {
            $signalen.Add($signaal)
        }
    }

    $bevindingen = @(Merge-SpoorSignal -Signal $signalen.ToArray() -ComputerName $naam -Rule $regelsVoorMerge @drempels)

    # 'Niets gevonden' mag enkel als er ook echt gekeken is
    $ernst = 'Niet beoordeeld'
    if ($bevindingen.Count -gt 0) {
        $ernst = $bevindingen[0].Severity
    } elseif (@($regelResultaten | Where-Object { $_.Status -eq 'OK' }).Count -gt 0) {
        $ernst = 'Geen bevindingen'
    }

    $vtSectie = [PSCustomObject]@{ Status = 'Uitgeschakeld'; Reason = $null; Requested = 0; FromCache = 0; Skipped = 0; Reports = @() }
    if ($null -ne $vtResultaat) {
        $vtSectie = [PSCustomObject]@{
            Status = $vtResultaat.Status; Reason = $vtResultaat.Reason
            Requested = $vtResultaat.Requested; FromCache = $vtResultaat.FromCache; Skipped = $vtResultaat.Skipped
            Reports = $vtResultaat.Reports
        }
    }

    return [PSCustomObject]@{
        ComputerName  = $naam
        RunId         = $Computer.RunId
        AnalyzedAtUtc = [datetime]::UtcNow.ToString('o')
        Severity      = $ernst
        RuleResults   = @($regelResultaten)
        Findings      = $bevindingen
        Signals       = $signalen.ToArray()
        Suppressed    = $onderdrukt.ToArray()
        VirusTotal    = $vtSectie
    }
}
