function Get-SpoorTimeline {
    <#
    .SYNOPSIS
        Bouwt een tijdlijn van een verzamelrun: alle sporen met een tijdstip, na elkaar.

    .DESCRIPTION
        Generiek, net als de rest van de kern: deze functie kent geen enkele collector bij naam.
        Welke eigenschap van een item een tijdstip is, staat in TimelineProperties van die
        collector (zie Collectors/README.md). Naast de verzamelde items komen ook de bevindingen
        zelf, het moment waarop elke collector klaar was, en een eventuele quarantaine-actie
        (<Output.Path>\Containment\<PC>.json) in de tijdlijn.

        KLOKCORRECTIE: een collector-item draagt het tijdstip van de DOEL-pc. Loopt die klok een
        paar minuten voor of achter op de beheer-pc, dan lijkt het of iets vroeger of later
        gebeurde dan in werkelijkheid — en bij meerdere pc's naast elkaar kan dat zelfs de
        volgorde van een aanval door elkaar halen (leek het op PC-02 te beginnen, terwijl het in
        werkelijkheid op PC-01 begon?). Daarom wordt elk tijdstip van een doel-pc gecorrigeerd met
        de klokafwijking van die pc (ClockOffsetSeconds in collection.json, zie
        Get-SpoorClockOffset): TimeUtc is de gecorrigeerde tijd (vergelijkbaar tussen pc's),
        OriginalTime is wat de doel-pc zelf rapporteerde (ongewijzigd, voor wie dat apart wil
        nazien). Tijdstippen die van de BEHEER-pc zelf komen (het moment van verzamelen, een
        analyse, een quarantaine-actie) hebben geen correctie nodig: Original en TimeUtc zijn
        daar gelijk.

        Een tijdlijnregel die over hetzelfde onderwerp gaat als een bevinding (zelfde
        SubjectKey, via Get-SpoorSignalItem-achtige afgesproken velden: ImagePath/
        ExecutablePath/ProcessPath voor bestanden, Sid/MemberSid voor accounts) krijgt de
        Severity en Rules van die bevinding mee (Marked = $true): zo springt in een lange
        tijdlijn meteen in het oog welke regels met een bevinding te maken hebben.

    .PARAMETER RunPath
        De run-map (zie Get-SpoorRunInfo).

    .PARAMETER TimelineDays
        Enkel de laatste zoveel dagen (tot nu). Standaard 7.

    .PARAMETER TimelineFindingsOnly
        Enkel de bevindingen zelf en de tijdlijnregels die bij een bevinding horen (Marked).

    .EXAMPLE
        Get-SpoorTimeline -RunPath $run.Path

        Geeft een object terug met Items (de tijdlijnregels, chronologisch), TotalCount en
        Truncated.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $RunPath,

        [Parameter()]
        [ValidateRange(1, 3650)]
        [int]
        $TimelineDays = 7,

        [Parameter()]
        [switch]
        $TimelineFindingsOnly
    )

    $maxRegels = 5000
    $cultuur = [System.Globalization.CultureInfo]::InvariantCulture

    # Dezelfde "afgesproken velden" als Get-SpoorSignalItem (zie Rules/README.md): de kern mag
    # die kennen, ongeacht welke collector ze levert. Zo hoeft een tijdlijnregel niet te weten
    # van welke collector ze komt om toch een vergelijkbare SubjectKey te berekenen.
    function Get-SpoorTimelineSubjectKey {
        param($Item)
        foreach ($veld in @('ImagePath', 'ExecutablePath', 'ProcessPath')) {
            $eigenschap = $Item.PSObject.Properties[$veld]
            if ($null -ne $eigenschap -and $eigenschap.Value) {
                return ("$($eigenschap.Value)" -replace '^\\\\\?\\', '').ToLowerInvariant()
            }
        }
        foreach ($veld in @('Sid', 'MemberSid')) {
            $eigenschap = $Item.PSObject.Properties[$veld]
            if ($null -ne $eigenschap -and $eigenschap.Value) {
                return "$($eigenschap.Value)".ToLowerInvariant()
            }
        }
        return $null
    }

    $run = Get-SpoorRunInfo -Path $RunPath
    $collectors = @(Get-SpoorCollector)
    $regels = [System.Collections.Generic.List[PSCustomObject]]::new()

    foreach ($computer in $run.Computers) {
        $naam = $computer.ComputerName
        $pcMap = Join-Path -Path $run.Path -ChildPath $naam
        $offsetSeconden = 0.0
        if ($null -ne $computer.ClockOffsetSeconds) {
            $offsetSeconden = [double]$computer.ClockOffsetSeconds
        }

        # Bevindingen inlezen (analysis.json): voor het markeren hierboven, én als eigen
        # tijdlijnregels (zie verderop).
        $bevindingen = @()
        $bevindingenPerSleutel = @{}
        $analyse = $null
        $analysePad = Join-Path -Path $pcMap -ChildPath 'analysis.json'
        if (Test-Path -LiteralPath $analysePad -PathType Leaf) {
            try {
                $analyse = Get-Content -LiteralPath $analysePad -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
                $bevindingen = @($analyse.Findings)
                foreach ($bevinding in $bevindingen) {
                    if ($null -ne $bevinding.PSObject.Properties['SubjectKey'] -and $bevinding.SubjectKey) {
                        $bevindingenPerSleutel["$($bevinding.SubjectKey)".ToLowerInvariant()] = $bevinding
                    }
                }
            } catch {
                Write-SpoorLog -Message "analysis.json van $naam kon niet gelezen worden voor de tijdlijn: $($_.Exception.Message)" -Level Warning -ComputerName $naam -Component 'Timeline'
            }
        }

        # 1. De items van elke collector, via TimelineProperties.
        foreach ($collectorItem in $computer.Collectors) {
            if ($collectorItem.Status -ne 'OK') {
                continue
            }
            $collectorDef = $collectors | Where-Object { $_.Name -eq $collectorItem.Collector } | Select-Object -First 1
            # PSObject.Properties-check (niet rechtstreeks .TimelineProperties): een collector
            # die (bv. in een test) gemockt is zonder dit veld, mag niet laten crashen onder
            # Set-StrictMode, enkel gewoon geen tijdlijnregels opleveren.
            if ($null -eq $collectorDef -or $null -eq $collectorDef.PSObject.Properties['TimelineProperties'] -or @($collectorDef.TimelineProperties).Count -eq 0) {
                continue
            }

            $bestand = Join-Path -Path $pcMap -ChildPath "$($collectorItem.CollectorId)-$($collectorItem.Collector).json"
            try {
                $envelop = Get-Content -LiteralPath $bestand -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
            } catch {
                continue
            }
            $items = @($envelop.Data | Where-Object { $null -ne $_ })

            foreach ($spec in $collectorDef.TimelineProperties) {
                foreach ($item in $items) {
                    $eigenschap = $item.PSObject.Properties["$($spec.Property)"]
                    if ($null -eq $eigenschap -or -not $eigenschap.Value) {
                        continue
                    }
                    try {
                        $oorspronkelijk = [datetime]::Parse("$($eigenschap.Value)", $cultuur, [System.Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime()
                    } catch {
                        continue
                    }
                    $gecorrigeerd = $oorspronkelijk.AddSeconds(-$offsetSeconden)

                    $samenvatting = ''
                    if ($spec.Contains('SummaryProperty') -and $spec.SummaryProperty) {
                        $samenvattingEigenschap = $item.PSObject.Properties["$($spec.SummaryProperty)"]
                        if ($null -ne $samenvattingEigenschap) {
                            $samenvatting = "$($samenvattingEigenschap.Value)"
                        }
                    }

                    $sleutel = Get-SpoorTimelineSubjectKey -Item $item
                    $bevinding = $null
                    if ($sleutel -and $bevindingenPerSleutel.ContainsKey($sleutel)) {
                        $bevinding = $bevindingenPerSleutel[$sleutel]
                    }

                    $regels.Add([PSCustomObject]@{
                            TimeUtc      = $gecorrigeerd.ToString('o')
                            OriginalTime = $oorspronkelijk.ToString('o')
                            ComputerName = $naam
                            Source       = $collectorDef.DisplayName
                            Label        = "$($spec.Label)"
                            Summary      = $samenvatting
                            Severity     = $(if ($bevinding) { $bevinding.Severity } else { $null })
                            RuleIds      = $(if ($bevinding) { @($bevinding.Rules) } else { @() })
                            Marked       = ($null -ne $bevinding)
                        })
                }
            }
        }

        # 2. De bevindingen zelf: als tijdstip, de VROEGSTE Timestamp van hun signalen (al komt
        # die van de doel-pc, dus ook corrigeren); is er geen enkele, dan het analysemoment zelf
        # (dat komt van de beheer-pc, dus zonder correctie).
        foreach ($bevinding in $bevindingen) {
            $signaalTijden = @($bevinding.Signals | Where-Object { $null -ne $_.PSObject.Properties['Timestamp'] -and $_.Timestamp } | ForEach-Object { $_.Timestamp } | Sort-Object)
            if ($signaalTijden.Count -gt 0) {
                try {
                    $oorspronkelijk = [datetime]::Parse("$($signaalTijden[0])", $cultuur, [System.Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime()
                    $gecorrigeerd = $oorspronkelijk.AddSeconds(-$offsetSeconden)
                } catch {
                    $oorspronkelijk = $null
                }
            } else {
                $oorspronkelijk = $null
            }
            if ($null -eq $oorspronkelijk -and $null -ne $analyse -and $null -ne $analyse.PSObject.Properties['AnalyzedAtUtc'] -and $analyse.AnalyzedAtUtc) {
                $oorspronkelijk = [datetime]::Parse("$($analyse.AnalyzedAtUtc)", $cultuur, [System.Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime()
                $gecorrigeerd = $oorspronkelijk
            }
            if ($null -eq $oorspronkelijk) {
                continue
            }

            $regels.Add([PSCustomObject]@{
                    TimeUtc      = $gecorrigeerd.ToString('o')
                    OriginalTime = $oorspronkelijk.ToString('o')
                    ComputerName = $naam
                    Source       = 'Analyse'
                    Label        = 'Bevinding'
                    Summary      = "$($bevinding.Subject)"
                    Severity     = $bevinding.Severity
                    RuleIds      = @($bevinding.Rules)
                    Marked       = $true
                })
        }

        # 3. Het moment waarop elke collector klaar was (StartedAt/EndedAt komen van de
        # BEHEER-pc, zie Invoke-SpoorCollectorRun: geen correctie nodig).
        foreach ($collectorItem in $computer.Collectors) {
            $bestand = Join-Path -Path $pcMap -ChildPath "$($collectorItem.CollectorId)-$($collectorItem.Collector).json"
            try {
                $envelop = Get-Content -LiteralPath $bestand -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
            } catch {
                continue
            }
            if (-not $envelop.EndedAt) {
                continue
            }
            $tijd = [datetime]::Parse("$($envelop.EndedAt)", $cultuur, [System.Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime()
            $regels.Add([PSCustomObject]@{
                    TimeUtc      = $tijd.ToString('o')
                    OriginalTime = $tijd.ToString('o')
                    ComputerName = $naam
                    Source       = 'Collectie'
                    Label        = 'Verzameld'
                    Summary      = "$($collectorItem.Collector): $($collectorItem.ItemCount) item(s), $($collectorItem.Status)"
                    Severity     = $null
                    RuleIds      = @()
                    Marked       = $false
                })
        }

        # 4. Een eventuele quarantaine-actie (Invoke-/Undo-SpoorContainment): ook de beheer-pc.
        # Containment.json staat niet onder de run-map zelf, maar onder <Output.Path>\Containment\
        # (dezelfde Output.Path als de run-map, twee niveaus hoger: ...\Output\Collections\<run>).
        $outputPath = Split-Path -Path (Split-Path -Path $run.Path -Parent) -Parent
        $containmentPad = Join-Path -Path (Join-Path -Path $outputPath -ChildPath 'Containment') -ChildPath "$($naam.ToUpperInvariant()).json"
        if (Test-Path -LiteralPath $containmentPad -PathType Leaf) {
            try {
                $registratie = Get-Content -LiteralPath $containmentPad -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
                # IsolatedAtUtc is LEEG voor een mislukte of teruggedraaide poging (zie
                # Invoke-SpoorContainment): deze pc is dan nooit echt geïsoleerd geweest, dus
                # hoort er ook geen tijdlijnregel "Quarantaine" voor te komen (geen fout, gewoon
                # niets om te tonen).
                if (-not $registratie.IsolatedAtUtc) {
                    continue
                }
                $tijd = [datetime]::Parse("$($registratie.IsolatedAtUtc)", $cultuur, [System.Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime()
                $regels.Add([PSCustomObject]@{
                        TimeUtc      = $tijd.ToString('o')
                        OriginalTime = $tijd.ToString('o')
                        ComputerName = $naam
                        Source       = 'Containment'
                        Label        = 'Quarantaine'
                        Summary      = "$($registratie.Status): $($registratie.Message)"
                        Severity     = $null
                        RuleIds      = @()
                        Marked       = $false
                    })
            } catch {
                Write-SpoorLog -Message "Quarantaineregistratie van $naam kon niet gelezen worden voor de tijdlijn: $($_.Exception.Message)" -Level Warning -ComputerName $naam -Component 'Timeline'
            }
        }
    }

    # Venster: standaard de laatste TimelineDays dagen (tot nu). Dat is bewust relatief aan NU
    # (het moment van het rapport), niet aan het oudste/nieuwste item: zo blijft "7 dagen" altijd
    # betekenen "het recente verleden", ongeacht wanneer deze run liep.
    $drempel = [datetime]::UtcNow.AddDays(-$TimelineDays)
    $gefilterd = @($regels | Where-Object { [datetime]::Parse($_.TimeUtc, $cultuur, [System.Globalization.DateTimeStyles]::RoundtripKind) -ge $drempel })

    if ($TimelineFindingsOnly) {
        $gefilterd = @($gefilterd | Where-Object { $_.Marked -or $_.Source -eq 'Analyse' })
    }

    $gesorteerd = @($gefilterd | Sort-Object -Property @{ Expression = { [datetime]::Parse($_.TimeUtc, $cultuur, [System.Globalization.DateTimeStyles]::RoundtripKind) } })

    $totaal = $gesorteerd.Count
    $afgekapt = $false
    if ($totaal -gt $maxRegels) {
        # De MEEST RECENTE regels behouden: bij een onderzoek telt vooral wat recent gebeurde.
        $gesorteerd = @($gesorteerd | Select-Object -Last $maxRegels)
        $afgekapt = $true
    }

    return [PSCustomObject]@{
        Items             = $gesorteerd
        TotalCount        = $totaal
        Truncated         = $afgekapt
        TimelineDays      = $TimelineDays
        FindingsOnly      = [bool]$TimelineFindingsOnly
    }
}
