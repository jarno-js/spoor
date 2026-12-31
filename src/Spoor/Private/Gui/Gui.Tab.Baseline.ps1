function Update-SpoorGuiBaselineTab {
    <#
    .SYNOPSIS
        Toont de bestaande baseline per aangevinkte pc (Baselines\<pc>.json).
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Leest enkel bestaande baselinebestanden en vult de GUI, wijzigt niets op het systeem.')]
    param()
    $c = $script:SpoorGui.Controls
    $config = $script:SpoorGui.Config

    $computers = Get-SpoorGuiSelectedComputerName
    $rijen = [System.Collections.Generic.List[PSCustomObject]]::new()
    foreach ($naam in $computers) {
        $pad = Join-Path -Path (Join-Path -Path $config.Output.Path -ChildPath 'Baselines') -ChildPath "$naam.json"
        if (Test-Path -LiteralPath $pad -PathType Leaf) {
            try {
                $json = Get-Content -LiteralPath $pad -Raw | ConvertFrom-Json
                $rijen.Add([PSCustomObject]@{ ComputerName = $json.ComputerName; CreatedAtUtc = $json.CreatedAtUtc; RunId = $json.RunId; ManifestSha256 = $json.ManifestSha256 })
            } catch {
                Write-SpoorGuiLog -Message "Baseline van $naam kon niet gelezen worden: $($_.Exception.Message)" -Level 'Warning'
            }
        }
    }
    $c.DgBaseline.ItemsSource = $rijen
    $c.TxtBaselineEmpty.Visibility = if ($rijen.Count -gt 0) { 'Collapsed' } else { 'Visible' }
}

function Initialize-SpoorGuiBaselineTab {
    <#
    .SYNOPSIS
        Koppelt het tabblad Baseline: bestaande baseline tonen, en New-SpoorBaseline.
    #>
    param()
    $c = $script:SpoorGui.Controls

    $c.BtnRefreshBaseline.Add_Click({ Update-SpoorGuiBaselineTab })
    $c.TabBaseline.Add_GotFocus({ Update-SpoorGuiBaselineTab })

    $c.BtnTakeBaseline.Add_Click({
            $computers = Get-SpoorGuiSelectedComputerName
            if ($computers.Count -eq 0) { Show-SpoorGuiMessage -Message 'Vink minstens één pc aan.' -Icon 'Warning'; return }
            if (-not (Confirm-SpoorGuiAction -Message 'Een nieuwe baseline vervangt een bestaande baseline van deze pc(s) (na bevestiging per pc als die al bestaat).' -ComputerName $computers)) { return }
            if (-not (Request-SpoorGuiVaultUnlock)) { return }
            Start-SpoorGuiAction -BusyText 'Baseline wordt genomen (dit kan enkele minuten duren)...' -ArgumentList @($script:SpoorGui.Config.ConfigPath, $computers) -RequiresVault -Action {
                param($ConfigPath, $Computers)
                Write-SpoorLog -Message "New-SpoorBaseline voor: $($Computers -join ', ')" -Level 'Info' -Component 'Gui'
                New-SpoorBaseline -ConfigPath $ConfigPath -ComputerName $Computers -Confirm:$false
            } -OnComplete {
                param($Resultaat, $Fout)
                # $Resultaat hoort bij het vaste OnComplete-contract van Start-SpoorGuiAction; deze
                # afhandelaar heeft enkel $Fout nodig.
                [void]$Resultaat
                if ($Fout) { Show-SpoorGuiMessage -Message "Mislukt: $($Fout.Exception.Message)" -Icon 'Error'; return }
                Write-SpoorGuiLog -Message 'Baseline genomen.'
                Update-SpoorGuiBaselineTab
            }
        })
}
