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

    .DESCRIPTION
        Write-Output -NoEnumerate (geen "return @(...)"): zonder dit geeft PowerShell, bij
        PRECIES ÉÉN aangevinkte pc, de kale string terug in plaats van een array van 1 element -
        elke aanroeper die "$computers.Count" leest (vrijwel elke Click-afhandelaar in deze
        map) zou dan onder StrictMode crashen met "The property 'Count' cannot be found on this
        object" (een kale [string] heeft geen .Count). Dit treft enkel de PRECIES-1-aangevinkt-
        situatie: bij 0 of 2+ pc's blijft het gewoon een array, vandaar dat dit nooit opviel
        zolang enkel met alle/geen pc's aangevinkt getest werd.
    #>
    $c = $script:SpoorGui.Controls
    Write-Output -InputObject @($c.LstComputers.ItemsSource | Where-Object IsChecked | ForEach-Object { $_.Name }) -NoEnumerate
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
