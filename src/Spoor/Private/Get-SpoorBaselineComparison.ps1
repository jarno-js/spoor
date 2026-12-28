function Get-SpoorBaselineComparison {
    <#
    .SYNOPSIS
        Vergelijkt een pc in een run met zijn baseline, en zegt ook of dat kon.

    .DESCRIPTION
        Geeft altijd één object terug met een Status:
        - OK: vergeleken, de verschillen staan in Changes;
        - GeenBaseline: voor deze pc is er nog geen baseline;
        - Geweigerd: de baseline is gewijzigd, onleesbaar of verdwenen.

        'Geen verschillen' en 'niet kunnen vergelijken' mogen nooit op elkaar lijken. Daarom
        deze Status, en de lijst Skipped met collectors die niet vergeleken konden worden.

    .PARAMETER RunPath
        De run-map.

    .PARAMETER ComputerName
        De naam van de pc.

    .PARAMETER OutputPath
        Output.Path uit de configuratie. De baselines staan in de submap Baselines.

    .EXAMPLE
        Get-SpoorBaselineComparison -RunPath $runMap -ComputerName 'PC-01' -OutputPath $config.Output.Path

        Vergelijkt PC-01 met zijn baseline.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $RunPath,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $ComputerName,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $OutputPath
    )

    $resultaat = [PSCustomObject]@{
        ComputerName           = $ComputerName
        Status                 = 'OK'
        Message                = ''
        BaselineRunId          = $null
        BaselineCreatedAtUtc   = $null
        BaselineManifestSha256 = $null
        Skipped                = @()
        Changes                = @()
    }

    $baselinePad = Join-Path -Path (Join-Path -Path $OutputPath -ChildPath 'Baselines') -ChildPath "$ComputerName.json"
    if (-not (Test-Path -LiteralPath $baselinePad -PathType Leaf)) {
        $resultaat.Status = 'GeenBaseline'
        $resultaat.Message = "Er is nog geen baseline voor $ComputerName. Neem er een met New-SpoorBaseline."
        return $resultaat
    }

    # WAAROM de baseline zelf controleren? Ze bepaalt wat 'normaal' is. Kan een aanvaller zijn
    # eigen autostart aan de baseline toevoegen, dan meldt Spoor die nooit meer. Een gewijzigde
    # baseline is dus erger dan geen: ze geeft vals vertrouwen. De hash staat apart van de run,
    # zodat ook een run met een volledig nieuw manifest opvalt.
    try {
        $baseline = Get-Content -LiteralPath $baselinePad -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        $resultaat.BaselineRunId = $baseline.RunId
        $resultaat.BaselineCreatedAtUtc = $baseline.CreatedAtUtc
        $resultaat.BaselineManifestSha256 = $baseline.ManifestSha256
        $controle = Test-SpoorEvidencePackage -Path $baseline.RunPath -ExpectedManifestSha256 $baseline.ManifestSha256
        if (-not $controle.IsIntact) {
            throw $controle.Summary
        }
    } catch {
        $resultaat.Status = 'Geweigerd'
        $resultaat.Message = "De baseline van $ComputerName is NIET betrouwbaar en wordt niet gebruikt. Ga na of iemand ze gewijzigd heeft, want zo kan een aanvaller zijn sporen normaal laten lijken. Reden: $($_.Exception.Message)"
        return $resultaat
    }

    $overgeslagen = [System.Collections.Generic.List[PSCustomObject]]::new()
    $verschillen = foreach ($collector in (Get-SpoorCollector | Where-Object { $_.BaselineKeyProperty })) {
        try {
            $bestand = Join-Path -Path $ComputerName -ChildPath "$($collector.Id)-$($collector.Name).json"
            $enveloppen = @{}
            foreach ($kant in @(@{ Naam = 'de baseline'; Map = $baseline.RunPath }, @{ Naam = 'deze run'; Map = $RunPath })) {
                $pad = Join-Path -Path $kant.Map -ChildPath $bestand
                if (-not (Test-Path -LiteralPath $pad -PathType Leaf)) {
                    throw "niet verzameld in $($kant.Naam)"
                }
                $envelop = Get-Content -LiteralPath $pad -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
                # Een onvolledige lijst zou alles wat ontbreekt als 'Verdwenen' tonen
                if ($envelop.Status -ne 'OK') {
                    throw "status '$($envelop.Status)' in $($kant.Naam)"
                }
                $enveloppen[$kant.Naam] = @($envelop.Data | Where-Object { $null -ne $_ })
            }
            $toen = $enveloppen['de baseline']
            $nu = $enveloppen['deze run']

            if ($collector.BaselineSourceProperty) {
                # 'Builtin' kan hier ook aanwezig zijn als AANVULLING op 'Autoruns' (Autostarts,
                # Fix 5: Autoruns mist via remoting de HKCU-hive van andere aangemelde
                # gebruikers, dus die worden aangevuld met de ingebouwde methode). Of die
                # aanvulling effectief items opleverde, hangt toevallig af van wie er op dat
                # moment aangemeld was, en mag dus NIET bepalen of twee Autoruns-runs
                # vergelijkbaar zijn: zodra 'Autoruns' aanwezig is, telt enkel dat mee.
                $naarVergelijkbareBron = {
                    param($Items)
                    $gevonden = @($Items | ForEach-Object { $_.($collector.BaselineSourceProperty) } | Sort-Object -Unique)
                    if ('Autoruns' -in $gevonden) { 'Autoruns' } else { $gevonden -join ', ' }
                }
                $bronToen = & $naarVergelijkbareBron $toen
                $bronNu = & $naarVergelijkbareBron $nu
                if ($bronToen -ne $bronNu) {
                    throw "anders verzameld (baseline: $bronToen, nu: $bronNu)"
                }
            }

            foreach ($verschil in (Compare-SpoorItem -ReferenceItem $toen -DifferenceItem $nu -KeyProperty $collector.BaselineKeyProperty -CompareProperty $collector.BaselineCompareProperties)) {
                # De eerste kolommen van het rapport zeggen het best wat dit item is
                $item = $verschil.After
                if ($null -eq $item) {
                    $item = $verschil.Before
                }
                $delen = foreach ($naam in ($collector.ReportProperties | Select-Object -First 4)) {
                    if ($null -ne $item.PSObject.Properties[$naam] -and "$($item.$naam)") { "$($item.$naam)" }
                }
                $samenvatting = @($delen) -join ' | '
                if (-not $samenvatting) {
                    $samenvatting = $verschil.Key
                }

                [PSCustomObject]@{
                    ComputerName  = $ComputerName
                    CollectorId   = $collector.Id
                    CollectorName = $collector.Name
                    ChangeType    = $verschil.ChangeType
                    Key           = $verschil.Key
                    Summary       = $samenvatting
                    Changes       = $verschil.Changes
                    Before        = $verschil.Before
                    After         = $verschil.After
                }
            }
        } catch {
            $overgeslagen.Add([PSCustomObject]@{ CollectorId = $collector.Id; CollectorName = $collector.Name; Reason = $_.Exception.Message })
        }
    }

    # Nieuw eerst: wat er bijgekomen is, is in een onderzoek meestal het belangrijkst
    $volgorde = @('Nieuw', 'Gewijzigd', 'Verdwenen')
    $resultaat.Changes = @($verschillen | Where-Object { $null -ne $_ } | Sort-Object -Property { $volgorde.IndexOf($_.ChangeType) }, CollectorId, Key)
    $resultaat.Skipped = $overgeslagen.ToArray()
    return $resultaat
}
