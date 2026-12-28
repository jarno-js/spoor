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
        $Computer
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
    $drempels = @{}
    if ($Config.Contains('Analysis')) {
        $drempels = $Config.Analysis
    }

    $signalen = [System.Collections.Generic.List[PSCustomObject]]::new()
    $onderdrukt = [System.Collections.Generic.List[PSCustomObject]]::new()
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
                    $items = @(Get-SpoorSignalItem -Signal $signaal -Data $perId)
                    $uitzondering = Test-SpoorAllowlist -Signal $signaal -Item $items -Allowlist $allowlist
                    if ($null -ne $uitzondering) {
                        # Niet weggooien: wie het rapport leest, moet kunnen nagaan wat er verzwegen is
                        $onderdrukt.Add([PSCustomObject]@{ Reason = $uitzondering.Reason; Allowlist = $uitzondering; Signal = $signaal })
                    } else {
                        $signalen.Add($signaal)
                    }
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

    $bevindingen = @(Merge-SpoorSignal -Signal $signalen.ToArray() -ComputerName $naam -Rule $regels @drempels)

    # 'Niets gevonden' mag enkel als er ook echt gekeken is
    $ernst = 'Niet beoordeeld'
    if ($bevindingen.Count -gt 0) {
        $ernst = $bevindingen[0].Severity
    } elseif (@($regelResultaten | Where-Object { $_.Status -eq 'OK' }).Count -gt 0) {
        $ernst = 'Geen bevindingen'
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
    }
}
