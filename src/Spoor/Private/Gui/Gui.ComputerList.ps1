function Update-SpoorGuiComputerList {
    <#
    .SYNOPSIS
        Vult LstComputers met de pc's uit de huidige configuratie, allemaal aangevinkt.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Wijzigt enkel de GUI zelf (ItemsSource van een lijst in het geheugen), niets op het systeem.')]
    param()
    $c = $script:SpoorGui.Controls
    $items = @($script:SpoorGui.Config.Computers | ForEach-Object { [PSCustomObject]@{ Name = $_.Name; IsChecked = $true } })
    $c.LstComputers.ItemsSource = $items
}

function Get-SpoorGuiSelectedComputerName {
    <#
    .SYNOPSIS
        Geeft de namen van de aangevinkte pc's in LstComputers terug.
    #>
    $c = $script:SpoorGui.Controls
    return @($c.LstComputers.ItemsSource | Where-Object IsChecked | ForEach-Object { $_.Name })
}

function Initialize-SpoorGuiTopBar {
    <#
    .SYNOPSIS
        Koppelt de bovenbalk: Alles/Niets voor de pc-lijst, en het configuratiebestand wijzigen.
    #>
    param()
    $c = $script:SpoorGui.Controls

    $c.BtnSelectAllComputers.Add_Click({
            $c = $script:SpoorGui.Controls
            foreach ($item in @($c.LstComputers.ItemsSource)) { $item.IsChecked = $true }
            $c.LstComputers.Items.Refresh()
        })
    $c.BtnSelectNoComputers.Add_Click({
            $c = $script:SpoorGui.Controls
            foreach ($item in @($c.LstComputers.ItemsSource)) { $item.IsChecked = $false }
            $c.LstComputers.Items.Refresh()
        })

    $c.BtnChangeConfig.Add_Click({
            $c = $script:SpoorGui.Controls
            $dialoog = [System.Windows.Forms.OpenFileDialog]::new()
            $dialoog.Filter = 'Spoor-configuratie (*.psd1)|*.psd1|Alle bestanden (*.*)|*.*'
            $dialoog.Title = 'Kies een Spoor-configuratiebestand'
            if ($c.TxtConfigPath.Text) {
                $dialoog.InitialDirectory = Split-Path -Path $c.TxtConfigPath.Text -Parent
            }
            if ($dialoog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) {
                return
            }
            try {
                $script:SpoorGui.Config = Get-SpoorConfig -Path $dialoog.FileName
                $env:SPOOR_CONFIG = $script:SpoorGui.Config.ConfigPath
                $c.TxtConfigPath.Text = $script:SpoorGui.Config.ConfigPath
                Update-SpoorGuiComputerList
                Write-SpoorGuiLog -Message "Configuratie gewijzigd naar '$($script:SpoorGui.Config.ConfigPath)'."
            } catch {
                Show-SpoorGuiMessage -Message "Dit configuratiebestand kon niet geladen worden: $($_.Exception.Message)" -Icon 'Error'
            }
        })

    Update-SpoorGuiComputerList
}
