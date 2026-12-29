function Invoke-SpoorCollection {
    <#
    .SYNOPSIS
        Verzamelt sporen op één of meerdere pc's.

    .DESCRIPTION
        Voert de gekozen collectors uit op elke pc, het meest vluchtige spoor eerst, en bewaart
        de resultaten als JSON in '<Output.Path>\Collections\<datum-tijd>_<run>\<PC>\'. Meerdere
        pc's worden PARALLEL verzameld (thread jobs, hoogstens Connection.ThrottleLimit
        tegelijk; zie Invoke-SpoorParallelCollection), want op een VM duurde één pc tot 16
        minuten. Enkel -Local blijft enkelvoudig: één pc, zonder remoting, dus geen threads
        nodig. Een pc die niet bereikbaar is of een collector die faalt, houdt de rest niet
        tegen. Geeft één
        samenvattend object terug (type 'Spoor.CollectionResult'); Results daarin krijgt het
        type 'Spoor.CollectionRunResult' (zie Spoor.Format.ps1xml): een kale aanroep toont
        daardoor een nette samenvatting, zonder dat deze functie zelf eerst een tabel moet
        tonen (zie Fix 8).

        Deze functie kent geen enkele collector bij naam: welke er bestaan, komt van
        Get-SpoorCollector (zie Collectors/README.md).

        Heeft een pc een baseline (New-SpoorBaseline), dan wordt de run daarmee vergeleken en
        komen de verschillen in '<PC>\baseline-diff.json'.

        Daarna beoordelen de regels uit Rules.Enabled de sporen. Dat resultaat komt in
        '<PC>\analysis.json'; zie Invoke-SpoorAnalysis.

        Tot slot volgen automatisch het rapport (New-SpoorReport) en het verzegelen tot een
        bewijspakket (New-SpoorEvidencePackage), in die volgorde: zo is ook het rapport
        beschermd. Na het verzegelen hoort er niets meer aan de map te wijzigen.

        De resultaten bevatten gevoelige gegevens (command lines kunnen bv. wachtwoorden
        bevatten). Behandel de map Collections dus als vertrouwelijk.

    .PARAMETER ConfigPath
        Optioneel pad naar het configuratiebestand. Zie Get-SpoorConfig voor de zoekvolgorde.

    .PARAMETER ComputerName
        Enkel op deze pc's verzamelen. Standaard alle pc's uit de configuratie.

    .PARAMETER Collector
        Enkel deze collectors uitvoeren. Standaard Collectors.Enabled uit de configuratie.

    .PARAMETER Local
        Verzamelt op DEZE pc, zonder remoting. Handig om te testen, en als terugvaloptie als een
        pc niet via het netwerk bereikbaar is.

    .PARAMETER NoPackage
        Maakt geen rapport en verzegelt niet. Dat kan later nog met New-SpoorReport en daarna
        New-SpoorEvidencePackage.

    .PARAMETER NoBaselineCompare
        Vergelijkt niet met de baseline.

    .PARAMETER NoAnalysis
        Beoordeelt de sporen niet met de detectieregels.

    .PARAMETER NoVirusTotal
        Slaat de VirusTotal-controle van verdachte bestanden over (deel 10).

    .PARAMETER SkipPrerequisiteCheck
        Slaat Test-SpoorPrerequisite over. Enkel voor tests: in een echte run moet een Fout
        (bv. een ontbrekende kluis of een onschrijfbare Output.Path) VOOR het verzamelen aan het
        licht komen, niet pas halverwege of pas bij het rapport.

    .EXAMPLE
        Invoke-SpoorCollection

        Verzamelt op alle pc's uit de configuratie met alle ingeschakelde collectors.

    .EXAMPLE
        Invoke-SpoorCollection -ComputerName 'PC-01' -Collector 'Processes'

        Verzamelt enkel de processen van PC-01.

    .EXAMPLE
        $run = Invoke-SpoorCollection -Local
        Get-ChildItem $run.Path -Recurse

        Verzamelt op deze pc en toont de gemaakte bestanden.
    #>
    [CmdletBinding(DefaultParameterSetName = 'Remote')]
    [OutputType([PSCustomObject])]
    param(
        [Parameter()]
        [string]
        $ConfigPath,

        [Parameter(ParameterSetName = 'Remote')]
        [ValidatePattern('^[A-Za-z0-9-]{1,15}$')]
        [string[]]
        $ComputerName,

        [Parameter()]
        [ValidateNotNullOrEmpty()]
        [string[]]
        $Collector,

        [Parameter(Mandatory, ParameterSetName = 'Local')]
        [switch]
        $Local,

        [Parameter()]
        [switch]
        $NoPackage,

        [Parameter()]
        [switch]
        $NoBaselineCompare,

        [Parameter()]
        [switch]
        $NoAnalysis,

        [Parameter()]
        [switch]
        $NoVirusTotal,

        [Parameter()]
        [switch]
        $SkipPrerequisiteCheck
    )

    $InformationPreference = 'Continue'
    $gestart = [datetime]::UtcNow

    $config = Get-SpoorConfig -Path $ConfigPath
    Initialize-SpoorLog -Path $config.Logging.Path -Level $config.Logging.Level -RetentionDays $config.Logging.RetentionDays
    $runId = $script:SpoorLogState.RunId

    # VOOR het verzamelen, niet erna: een ontbrekende kluis of een onschrijfbare Output.Path
    # moet hier al stoppen, niet pas halverwege (op een pc) of pas bij het rapport.
    if (-not $SkipPrerequisiteCheck) {
        $controles = Test-SpoorPrerequisite -Config $config -Local:$Local
        $fouten = @($controles | Where-Object { $_.Status -eq 'Fout' })
        if ($fouten.Count -gt 0) {
            $foutenLijst = ($fouten | ForEach-Object { " - $($_.Name): $($_.Detail) ($($_.Fix))" }) -join [System.Environment]::NewLine
            throw "Spoor: het verzamelen is niet gestart, deze controle(s) faalden:$([System.Environment]::NewLine)$foutenLijst"
        }
        foreach ($controle in $controles) {
            if ($controle.Status -eq 'Waarschuwing') {
                Write-SpoorLog -Message "Controle '$($controle.Name)': $($controle.Detail)" -Level Warning -Component 'Prerequisite'
            }
        }
    }

    # Nu al hashen en niet pas bij het verzegelen: het gaat om de configuratie waarmee deze run
    # STARTTE, ook als iemand het bestand tijdens het verzamelen aanpast.
    $configHash = ''
    if ($config.Contains('ConfigPath')) {
        $configHash = (Get-FileHash -LiteralPath $config.ConfigPath -Algorithm SHA256 -ErrorAction Stop).Hash
    }

    $gevraagd = @($config.Collectors.Enabled)
    if ($Collector) {
        $gevraagd = $Collector
    }
    if ($gevraagd.Count -eq 0) {
        throw 'Spoor: er zijn geen collectors gekozen. Vul Collectors.Enabled in de configuratie in, of gebruik -Collector.'
    }

    # Alles ophalen en hier filteren, zodat een onbekende naam een fout MET de mogelijkheden
    # geeft. De volgorde (Order) komt van Get-SpoorCollector.
    $beschikbaar = @(Get-SpoorCollector)
    $onbekend = @($gevraagd | Where-Object { $_ -notin $beschikbaar.Name })
    if ($onbekend.Count -gt 0) {
        throw "Spoor: onbekende collector(s): $($onbekend -join ', '). Beschikbaar: $($beschikbaar.Name -join ', ')."
    }
    $collectors = @($beschikbaar | Where-Object { $_.Name -in $gevraagd })

    if ($Local) {
        $computers = @($env:COMPUTERNAME)
    } elseif ($ComputerName) {
        $computers = @($ComputerName | Select-Object -Unique)
    } else {
        $computers = @($config.Computers | ForEach-Object { $_.Name })
    }

    $runNaam = '{0}_{1}' -f (Get-Date -Format 'yyyyMMdd-HHmmss'), $runId.Substring(0, 8)
    $runMap = Join-Path -Path (Join-Path -Path $config.Output.Path -ChildPath 'Collections') -ChildPath $runNaam
    New-Item -ItemType Directory -Path $runMap -Force -ErrorAction Stop | Out-Null

    Write-SpoorLog -Message "Verzamelen gestart op $($computers.Count) pc('s) met: $($collectors.Name -join ', ')." -Level Info -Component 'Collection'

    $resultaten = [System.Collections.Generic.List[PSCustomObject]]::new()
    if ($Local) {
        # Eén pc, geen threads nodig (en geen credential: -Local gaat nooit over het netwerk).
        Write-Progress -Id 0 -Activity 'Spoor verzamelt sporen' -Status $computers[0]
        Invoke-SpoorComputerCollection -Config $config -ComputerName $computers[0] -Collector $collectors -Path $runMap -RunId $runId -Local |
            ForEach-Object { $resultaten.Add($_) }
        Write-Progress -Id 0 -Activity 'Spoor verzamelt sporen' -Completed
    } else {
        # Meerdere pc's: parallel, met thread jobs (zie Invoke-SpoorParallelCollection voor de
        # volledige uitleg, o.a. waarom geen Invoke-Command -ComputerName <lijst>).
        $throttleLimit = 4
        if ($config.Contains('Connection') -and $config.Connection.Contains('ThrottleLimit')) {
            $throttleLimit = $config.Connection.ThrottleLimit
        }
        Write-SpoorLog -Message "Parallel verzamelen met ThrottleLimit $throttleLimit." -Level Info -Component 'Collection'
        Invoke-SpoorParallelCollection -Config $config -ComputerName $computers -Collector $collectors -Path $runMap -RunId $runId -ThrottleLimit $throttleLimit |
            ForEach-Object { $resultaten.Add($_) }
    }

    # 'Spoor.CollectionRunResult' (zie Spoor.Format.ps1xml): een kale aanroep van deze functie
    # toont daardoor enkel de samenvatting hieronder (Spoor.CollectionResult), en $run.Results
    # zelf als een nette tabel, zonder dat deze functie zelf eerst een tabel moet tonen (Fix 8).
    foreach ($resultaat in $resultaten) {
        $resultaat.PSObject.TypeNames.Insert(0, 'Spoor.CollectionRunResult')
    }
    Write-SpoorLog -Message "Verzamelen klaar. Resultaten: $runMap" -Level Info -Component 'Collection'

    # Voor het rapport en het verzegelen: zo staat de vergelijking in het rapport, en is later te
    # bewijzen wat er op dit moment als verschil gold, ook als de baseline intussen vervangen is
    $verschillen = [System.Collections.Generic.List[PSCustomObject]]::new()
    if (-not $NoBaselineCompare) {
        foreach ($naam in $computers) {
            try {
                $vergelijking = Get-SpoorBaselineComparison -RunPath $runMap -ComputerName $naam -OutputPath $config.Output.Path
                Write-SpoorBaselineSummary -Comparison $vergelijking
                if ($vergelijking.Status -ne 'GeenBaseline') {
                    $diffPad = Join-Path -Path (Join-Path -Path $runMap -ChildPath $naam) -ChildPath 'baseline-diff.json'
                    $vergelijking | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $diffPad -Encoding utf8 -ErrorAction Stop
                }
                foreach ($verschil in $vergelijking.Changes) {
                    $verschillen.Add($verschil)
                }
            } catch {
                Write-SpoorLog -Message "$naam kon niet met de baseline vergeleken worden: $($_.Exception.Message)" -Level Error -ComputerName $naam -Component 'Baseline'
            }
        }
    }

    # Ook voor het rapport en het verzegelen, om dezelfde reden als de vergelijking
    $bevindingen = [System.Collections.Generic.List[PSCustomObject]]::new()
    if (-not $NoAnalysis) {
        foreach ($computer in (Get-SpoorRunInfo -Path $runMap).Computers) {
            try {
                $analyse = Invoke-SpoorComputerAnalysis -Config $config -RunPath $runMap -Computer $computer -NoVirusTotal:$NoVirusTotal
                Export-SpoorAnalysis -Analysis $analyse -Path (Join-Path -Path $runMap -ChildPath $computer.ComputerName)
                foreach ($bevinding in $analyse.Findings) {
                    $bevindingen.Add($bevinding)
                }
            } catch {
                # Het bewijs is er al: een mislukte analyse kan later opnieuw
                Write-SpoorLog -Message "$($computer.ComputerName) kon niet geanalyseerd worden: $($_.Exception.Message)" -Level Error -ComputerName $computer.ComputerName -Component 'Analysis'
            }
        }
    }

    $rapportPad = $null
    $manifestHash = $null
    $zipPad = $null
    if (-not $NoPackage) {
        # Elk apart opvangen: een mislukt rapport mag het verzegelen van het bewijs niet tegenhouden
        try {
            $rapportPad = (New-SpoorReport -Path $runMap -Confirm:$false).FullName
        } catch {
            Write-SpoorLog -Message "Het rapport kon niet gemaakt worden: $($_.Exception.Message)" -Level Error -Component 'Report'
        }
        try {
            $pakket = New-SpoorEvidencePackage -Path $runMap -ConfigSha256 $configHash -Confirm:$false
            $manifestHash = $pakket.ManifestSha256
            $zipPad = $pakket.ZipPath
        } catch {
            Write-SpoorLog -Message "Het verzegelen is niet (volledig) gelukt: $($_.Exception.Message)" -Level Error -Component 'Evidence'
        }
    }

    $run = [PSCustomObject]@{
        RunId           = $runId
        Path            = $runMap
        StartedAt       = $gestart.ToString('o')
        EndedAt         = [datetime]::UtcNow.ToString('o')
        ReportPath      = $rapportPad
        ManifestSha256  = $manifestHash
        ZipPath         = $zipPad
        Results         = $resultaten.ToArray()
        BaselineChanges = $verschillen.ToArray()
        Findings        = $bevindingen.ToArray()
    }
    $run.PSObject.TypeNames.Insert(0, 'Spoor.CollectionResult')
    $run
}
