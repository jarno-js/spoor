function ConvertTo-SpoorSummaryHtml {
    <#
    .SYNOPSIS
        Maakt de samenvatting bovenaan het rapport (deel 12).

    .DESCRIPTION
        Toont in één oogopslag: run-id, onderzoeker, tijdstip, aantal pc's, per pc het aantal
        Kritiek/Waarschuwing/Info (met kleurlabels), de verzegelingsstatus en de
        quarantainestatus. Leest enkel wat al op schijf staat; wijzigt niets.

        De verzegeling gebeurt bewust NA dit rapport (zie New-SpoorReport/New-SpoorEvidencePackage):
        op het moment dat dit rapport gemaakt wordt, bestaat manifest.json dus nog nooit. Dat is
        geen fout: het rapport zelf moet mee verzegeld worden, en kan dus onmogelijk al de hash
        van zijn eigen, toekomstige manifest kennen.

    .PARAMETER Run
        Het resultaat van Get-SpoorRunInfo.

    .PARAMETER OutputPath
        <Output.Path>, voor de quarantaineregistraties (<Output.Path>\Containment\<PC>.json).

    .PARAMETER RapportGemaaktUtc
        Het tijdstip waarop dit rapport gemaakt wordt. Optioneel: standaard nu. Als parameter
        opgegeven zodat New-SpoorReport hetzelfde tijdstip kan gebruiken in de vaste kop
        bovenaan (zie New-SpoorReport.ps1) als hier in de samenvattingstabel: twee aparte
        UtcNow-aanroepen zouden een paar milliseconden kunnen verschillen.

    .EXAMPLE
        ConvertTo-SpoorSummaryHtml -Run $run -OutputPath $config.Output.Path
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [PSCustomObject]
        $Run,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $OutputPath,

        [Parameter()]
        [datetime]
        $RapportGemaaktUtc = [datetime]::UtcNow
    )

    $codeer = { param($Waarde) [System.Net.WebUtility]::HtmlEncode("$Waarde") }

    '<h2>Samenvatting</h2>'

    $manifestPad = Join-Path -Path $Run.Path -ChildPath 'manifest.json'
    $verzegeling = 'Nog niet verzegeld (dat gebeurt net NA dit rapport, zodat het rapport zelf mee verzegeld wordt).'
    if (Test-Path -LiteralPath $manifestPad -PathType Leaf) {
        try {
            $hash = (Get-FileHash -LiteralPath $manifestPad -Algorithm SHA256 -ErrorAction Stop).Hash
            $verzegeling = "Verzegeld. Hash van manifest.json: $hash."
        } catch {
            $verzegeling = "Verzegeld, maar de hash van manifest.json kon niet herberekend worden: $($_.Exception.Message)"
        }
    }

    # Een onzichtbare, nultekenbrede spatie (U+200B) na de backslash: enkel een plek waar de
    # browser MAG afbreken als de kolom te smal is, geen wijziging aan de tekst zelf (zie
    # "lange paden netjes afbreken").
    $kop = [PSCustomObject]@{
        'Run'          = $Run.RunId
        'Onderzoeker'  = (Get-SpoorExaminer) -replace '\\', "\$([char]0x200B)"
        'Rapport gemaakt (UTC)' = $RapportGemaaktUtc.ToString('yyyy-MM-dd HH:mm:ss', [System.Globalization.CultureInfo]::InvariantCulture)
        "Aantal pc's"  = $Run.Computers.Count
        'Verzegeling'  = $verzegeling
    }
    '<div class="spoor-kop-tabel">'
    ConvertTo-SpoorHtmlTable -InputObject $kop -Property @($kop.PSObject.Properties.Name)
    '</div>'

    # Per pc: bereikbaarheid, de drie grote cijfers en één zin in mensentaal. Kaarten in plaats
    # van een tabel: op dit niveau wil een onderzoeker in ÉÉN oogopslag weten welke pc's
    # aandacht vragen, niet per kolom door een tabel scannen.
    $containmentMap = Join-Path -Path $OutputPath -ChildPath 'Containment'
    $kaarten = foreach ($computer in $Run.Computers) {
        $kritiek = 0; $waarschuwing = 0; $info = 0
        $analysePad = Join-Path -Path (Join-Path -Path $Run.Path -ChildPath $computer.ComputerName) -ChildPath 'analysis.json'
        if (Test-Path -LiteralPath $analysePad -PathType Leaf) {
            try {
                $analyse = Get-Content -LiteralPath $analysePad -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
                $kritiek = @($analyse.Findings | Where-Object { "$($_.Severity)" -eq 'Kritiek' }).Count
                $waarschuwing = @($analyse.Findings | Where-Object { "$($_.Severity)" -eq 'Waarschuwing' }).Count
                $info = @($analyse.Findings | Where-Object { "$($_.Severity)" -eq 'Info' }).Count
            } catch {
                # Niets extra tonen hier: de bevindingensectie zelf (ConvertTo-SpoorAnalysisHtml)
                # meldt een onleesbare analysis.json al apart. Wel loggen, voor wie dit nazoekt.
                Write-SpoorLog -Message "analysis.json van $($computer.ComputerName) kon niet gelezen worden voor de samenvatting: $($_.Exception.Message)" -Level Warning -ComputerName $computer.ComputerName -Component 'Report'
            }
        }

        $quarantaine = 'Niet geregistreerd.'
        $kaartZinQuarantaine = ''
        $containmentPad = Join-Path -Path $containmentMap -ChildPath "$($computer.ComputerName.ToUpperInvariant()).json"
        if (Test-Path -LiteralPath $containmentPad -PathType Leaf) {
            try {
                $registratie = Get-Content -LiteralPath $containmentPad -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
                $quarantaine = "$($registratie.Status): $($registratie.Message)"
                if ("$($registratie.Status)" -eq 'OK' -and $registratie.PSObject.Properties['IsolatedAtUtc'] -and $registratie.IsolatedAtUtc) {
                    try {
                        $tijdstip = [datetime]::Parse("$($registratie.IsolatedAtUtc)", [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
                        $kaartZinQuarantaine = ", pc staat in quarantaine sinds $($tijdstip.ToString('HH:mm', [System.Globalization.CultureInfo]::InvariantCulture)) UTC"
                    } catch {
                        $kaartZinQuarantaine = ', pc staat in quarantaine'
                    }
                }
            } catch {
                $quarantaine = 'Registratie onleesbaar.'
            }
        }

        $statusKlasse, $statusLabel = switch ("$($computer.Status)") {
            'OK' { 'ok', 'Bereikbaar' }
            'Fout' { 'fout', 'Niet bereikbaar' }
            default { 'overgeslagen', "$($computer.Status)" }
        }

        $kaartZin = if ($kritiek -gt 0) {
            "$kritiek kritieke bevinding$(if ($kritiek -ne 1) { 'en' })"
        } elseif ($waarschuwing -gt 0) {
            "$waarschuwing waarschuwing$(if ($waarschuwing -ne 1) { 'en' })"
        } elseif ($info -gt 0) {
            "$info informatieve melding$(if ($info -ne 1) { 'en' })"
        } else {
            'geen bevindingen'
        }

        $html = [System.Collections.Generic.List[string]]::new()
        $html.Add('<div class="spoor-kaart">')
        $html.Add('<div class="spoor-kaart-kop">')
        $html.Add("<span class=""spoor-kaart-naam"">$(& $codeer $computer.ComputerName)</span>")
        $html.Add("<span class=""spoor-status $statusKlasse"">$(& $codeer $statusLabel)</span>")
        $html.Add('</div>')
        $html.Add('<div class="spoor-cijfers">')
        $html.Add("<div class=""spoor-cijfer kritiek""><span class=""spoor-cijfer-getal"">$kritiek</span><span class=""spoor-cijfer-label"">Kritiek</span></div>")
        $html.Add("<div class=""spoor-cijfer gewijzigd""><span class=""spoor-cijfer-getal"">$waarschuwing</span><span class=""spoor-cijfer-label"">Waarschuwing</span></div>")
        $html.Add("<div class=""spoor-cijfer verdwenen""><span class=""spoor-cijfer-getal"">$info</span><span class=""spoor-cijfer-label"">Info</span></div>")
        $html.Add('</div>')
        $html.Add("<p class=""spoor-kaart-zin"">$(& $codeer "$($computer.ComputerName): $kaartZin$kaartZinQuarantaine.")</p>")
        $html.Add("<p class=""spoor-kaart-quarantaine"">Quarantaine: $(& $codeer $quarantaine)</p>")
        $html.Add('</div>')
        $html -join ''
    }

    '<div class="spoor-kaarten">'
    $kaarten
    '</div>'
}
