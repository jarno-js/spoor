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
        $OutputPath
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

    $kop = [PSCustomObject]@{
        'Run'          = $Run.RunId
        'Onderzoeker'  = Get-SpoorExaminer
        'Rapport gemaakt (UTC)' = [datetime]::UtcNow.ToString('o')
        "Aantal pc's"  = $Run.Computers.Count
        'Verzegeling'  = $verzegeling
    }
    ConvertTo-SpoorHtmlTable -InputObject $kop -Property @($kop.PSObject.Properties.Name)

    $containmentMap = Join-Path -Path $OutputPath -ChildPath 'Containment'
    $rijen = foreach ($computer in $Run.Computers) {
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
        $containmentPad = Join-Path -Path $containmentMap -ChildPath "$($computer.ComputerName.ToUpperInvariant()).json"
        if (Test-Path -LiteralPath $containmentPad -PathType Leaf) {
            try {
                $registratie = Get-Content -LiteralPath $containmentPad -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
                $quarantaine = "$($registratie.Status): $($registratie.Message)"
            } catch {
                $quarantaine = 'Registratie onleesbaar.'
            }
        }

        [PSCustomObject]@{ ComputerName = $computer.ComputerName; Kritiek = $kritiek; Waarschuwing = $waarschuwing; Info = $info; Quarantaine = $quarantaine }
    }

    '<table><thead><tr><th>Pc</th><th>Kritiek</th><th>Waarschuwing</th><th>Info</th><th>Quarantaine</th></tr></thead><tbody>'
    foreach ($rij in $rijen) {
        $kritiekKlasse = $(if ($rij.Kritiek -gt 0) { ' class="kritiek"' } else { '' })
        $waarschuwingKlasse = $(if ($rij.Waarschuwing -gt 0) { ' class="gewijzigd"' } else { '' })
        "<tr><td>$(& $codeer $rij.ComputerName)</td><td$kritiekKlasse>$($rij.Kritiek)</td><td$waarschuwingKlasse>$($rij.Waarschuwing)</td><td>$($rij.Info)</td><td>$(& $codeer $rij.Quarantaine)</td></tr>"
    }
    '</tbody></table>'
}
