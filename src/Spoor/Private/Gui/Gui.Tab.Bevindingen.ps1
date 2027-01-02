function Update-SpoorGuiRunList {
    <#
    .SYNOPSIS
        Vult LstRuns met de run-mappen onder Output.Path\Collections, nieuwste eerst.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Leest enkel bestaande run-mappen en vult de GUI, wijzigt niets op het systeem.')]
    param()
    $c = $script:SpoorGui.Controls
    # Bewaren EN herstellen: zonder dit verliest een vernieuwing (nu via TabControl.
    # SelectionChanged, zie Initialize-SpoorGuiTabSwitching in Gui.Window.ps1, telkens het
    # tabblad Bevindingen opnieuw gekozen wordt) de gekozen run, en blijft de
    # bevindingentabel leeg tot de gebruiker opnieuw klikt.
    $huidigeSelectie = [string]$c.LstRuns.SelectedItem
    $collectionsPad = Join-Path -Path $script:SpoorGui.Config.Output.Path -ChildPath 'Collections'
    $runs = @()
    if (Test-Path -LiteralPath $collectionsPad -PathType Container) {
        # De mapnaam zelf begint met yyyyMMdd-HHmmss: aflopend op naam sorteren is dus al
        # nieuwste-eerst, zonder elke collection.json te moeten openen.
        $runs = @(Get-ChildItem -LiteralPath $collectionsPad -Directory | Sort-Object -Property Name -Descending | ForEach-Object { $_.Name })
    }
    $c.LstRuns.ItemsSource = $runs
    $c.TxtRunsEmpty.Visibility = if ($runs.Count -gt 0) { 'Collapsed' } else { 'Visible' }
    if ($huidigeSelectie -and $runs -contains $huidigeSelectie) {
        $c.LstRuns.SelectedItem = $huidigeSelectie
    }
}

function Update-SpoorGuiFindingList {
    <#
    .SYNOPSIS
        Toont de bevindingen van de opgegeven run (alle pc's samen).
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Leest enkel bestaande analyseresultaten en vult de GUI, wijzigt niets op het systeem.')]
    param([string]$RunName)
    $c = $script:SpoorGui.Controls

    $script:SpoorGui.SelectedRun = $null
    $c.DgFindings.ItemsSource = $null
    $c.TxtFindingDetail.Text = 'Kies een bevinding hierboven om de aanbevelingen te zien.'
    if (-not $RunName) {
        $c.TxtFindingsEmpty.Visibility = 'Visible'
        return
    }

    $runPad = Join-Path -Path (Join-Path -Path $script:SpoorGui.Config.Output.Path -ChildPath 'Collections') -ChildPath $RunName
    $script:SpoorGui.SelectedRun = $runPad
    $bevindingen = [System.Collections.Generic.List[PSCustomObject]]::new()
    foreach ($pcMap in (Get-ChildItem -LiteralPath $runPad -Directory -ErrorAction SilentlyContinue)) {
        $analysePad = Join-Path -Path $pcMap.FullName -ChildPath 'analysis.json'
        if (Test-Path -LiteralPath $analysePad -PathType Leaf) {
            try {
                $analyse = Get-Content -LiteralPath $analysePad -Raw | ConvertFrom-Json
                foreach ($bevinding in @($analyse.Findings)) {
                    $bevindingen.Add($bevinding)
                }
            } catch {
                Write-SpoorGuiLog -Message "analysis.json van $($pcMap.Name) kon niet gelezen worden: $($_.Exception.Message)" -Level 'Warning'
            }
        }
    }
    $rijen = @($bevindingen | ConvertTo-SpoorGuiFindingRow)
    $c.DgFindings.ItemsSource = $rijen
    $c.TxtFindingsEmpty.Visibility = if ($rijen.Count -gt 0) { 'Collapsed' } else { 'Visible' }
}

function Initialize-SpoorGuiBevindingenTab {
    <#
    .SYNOPSIS
        Koppelt het tabblad Bevindingen: runs, bevindingen, rapport/map openen, bewijscontrole.
    #>
    param()
    $c = $script:SpoorGui.Controls

    $c.BtnRefreshRuns.Add_Click({ Update-SpoorGuiRunList })
    $c.LstRuns.Add_SelectionChanged({
            $c = $script:SpoorGui.Controls
            Update-SpoorGuiFindingList -RunName ([string]$c.LstRuns.SelectedItem)
        })
    $c.DgFindings.Add_SelectionChanged({
            $c = $script:SpoorGui.Controls
            $gekozen = $c.DgFindings.SelectedItem
            if ($null -eq $gekozen) {
                $c.TxtFindingDetail.Text = 'Kies een bevinding hierboven om de aanbevelingen te zien.'
                return
            }
            $aanbevelingen = @($gekozen.Recommendations)
            $c.TxtFindingDetail.Text = if ($aanbevelingen.Count -gt 0) { ($aanbevelingen -join "`r`n`r`n") } else { 'Geen aanbevelingen voor deze bevinding.' }
        })

    $c.BtnOpenReport.Add_Click({
            if (-not $script:SpoorGui.SelectedRun) { Show-SpoorGuiMessage -Message 'Kies eerst een run.' -Icon 'Warning'; return }
            $rapportPad = Join-Path -Path $script:SpoorGui.SelectedRun -ChildPath 'report.html'
            if (-not (Test-Path -LiteralPath $rapportPad -PathType Leaf)) {
                Show-SpoorGuiMessage -Message 'Geen report.html gevonden in deze run.' -Icon 'Warning'
                return
            }
            Start-Process -FilePath $rapportPad
        })

    $c.BtnOpenRunFolder.Add_Click({
            if (-not $script:SpoorGui.SelectedRun) { Show-SpoorGuiMessage -Message 'Kies eerst een run.' -Icon 'Warning'; return }
            Start-Process -FilePath $script:SpoorGui.SelectedRun
        })

    $c.BtnCheckEvidence.Add_Click({
            if (-not $script:SpoorGui.SelectedRun) { Show-SpoorGuiMessage -Message 'Kies eerst een run.' -Icon 'Warning'; return }
            Start-SpoorGuiAction -BusyText 'Bewijspakket wordt gecontroleerd...' -ArgumentList @($script:SpoorGui.SelectedRun) -Action {
                param($RunPath)
                Write-SpoorLog -Message "Test-SpoorEvidencePackage voor '$RunPath'..." -Level 'Info' -Component 'Gui'
                Test-SpoorEvidencePackage -Path $RunPath
            } -OnComplete {
                param($Resultaat, $Fout)
                if ($Fout) { Show-SpoorGuiMessage -Message "Mislukt: $($Fout.Exception.Message)" -Icon 'Error'; return }
                $label = if ($Resultaat.IsIntact) { 'INTACT' } else { 'GEWIJZIGD' }
                $icoon = if ($Resultaat.IsIntact) { 'Information' } else { 'Error' }
                Show-SpoorGuiMessage -Message "Bewijspakket: $label`n`n$($Resultaat.Summary)" -Icon $icoon
                Write-SpoorGuiLog -Message "Bewijspakket van '$($script:SpoorGui.SelectedRun)': $label"
            }
        })
}
