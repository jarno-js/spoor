function Update-SpoorGuiCollectorList {
    <#
    .SYNOPSIS
        Vult LstCollectors met de collectors uit Collectors.Enabled, allemaal aangevinkt.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Wijzigt enkel de GUI zelf (ItemsSource van een lijst in het geheugen), niets op het systeem.')]
    param()
    $c = $script:SpoorGui.Controls
    $items = @(@($script:SpoorGui.Config.Collectors.Enabled) | ForEach-Object { [PSCustomObject]@{ Name = $_; IsChecked = $true } })
    $c.LstCollectors.ItemsSource = $items
}

function Initialize-SpoorGuiVerzamelenTab {
    <#
    .SYNOPSIS
        Koppelt het tabblad Verzamelen: Invoke-SpoorCollection met de aangevinkte collectors.
    #>
    param()
    $c = $script:SpoorGui.Controls

    Update-SpoorGuiCollectorList

    $c.BtnStartCollection.Add_Click({
            $c = $script:SpoorGui.Controls
            $computers = Get-SpoorGuiSelectedComputerName
            $collectors = @($c.LstCollectors.ItemsSource | Where-Object IsChecked | ForEach-Object { $_.Name })
            if ($computers.Count -eq 0) { Show-SpoorGuiMessage -Message 'Vink minstens één pc aan.' -Icon 'Warning'; return }
            if ($collectors.Count -eq 0) { Show-SpoorGuiMessage -Message 'Vink minstens één collector aan.' -Icon 'Warning'; return }
            if (-not (Request-SpoorGuiVaultUnlock)) { return }
            # ObservableCollection (niet $null/een gewone array): -OnItem hieronder voegt er
            # LIVE, per afgewerkte collector, een rij aan toe (zie Invoke-SpoorComputerCollection
            # /Start-SpoorGuiAction) in plaats van pas bij OnComplete in één keer te vullen. Op
            # $script:SpoorGui (niet een lokale variabele): -OnItem wordt later, los van deze
            # aanroep, vanuit de Tick-handler aangeroepen en moet dezelfde verzameling terugvinden
            # (zie de WAAROM-uitleg in Write-SpoorGuiLog over lokale variabelen en WPF-gebeurtenissen).
            $script:SpoorGui.CollectionProgressItems = [System.Collections.ObjectModel.ObservableCollection[object]]::new()
            $c.DgCollectionProgress.ItemsSource = $script:SpoorGui.CollectionProgressItems
            $c.TxtCollectionEmpty.Visibility = 'Visible'
            $noVt = [bool]$c.ChkNoVirusTotal.IsChecked
            $noBaseline = [bool]$c.ChkNoBaselineCompare.IsChecked
            Start-SpoorGuiAction -BusyText 'Sporen worden verzameld (dit kan enkele minuten duren)...' -RequiresVault `
                -ArgumentList @($script:SpoorGui.Config.ConfigPath, $computers, $collectors, $noVt, $noBaseline) -Action {
                param($ConfigPath, $Computers, $Collectors, $NoVt, $NoBaseline)
                Write-SpoorLog -Message "Invoke-SpoorCollection voor: $($Computers -join ', ') met $($Collectors -join ', ')" -Level 'Info' -Component 'Gui'
                Invoke-SpoorCollection -ConfigPath $ConfigPath -ComputerName $Computers -Collector $Collectors -NoVirusTotal:$NoVt -NoBaselineCompare:$NoBaseline
            } -OnItem {
                param($Item)
                $c = $script:SpoorGui.Controls
                $weergave = ConvertTo-SpoorGuiStatusDisplay -Status "$($Item.Status)"
                $script:SpoorGui.CollectionProgressItems.Add([PSCustomObject]@{
                        ComputerName = $Item.ComputerName; Status = $Item.Status; Color = $weergave.Color
                        Collector    = $Item.Collector; DurationMs = $Item.DurationMs; Message = $Item.Message
                    })
                $c.TxtCollectionEmpty.Visibility = 'Collapsed'
            } -OnComplete {
                param($Resultaat, $Fout)
                $c = $script:SpoorGui.Controls
                if ($Fout) { Show-SpoorGuiMessage -Message "Verzamelen is mislukt: $($Fout.Exception.Message)" -Icon 'Error'; return }
                # De tabel is al live gevuld via -OnItem; hier de uiteindelijke, volledige lijst
                # (Resultaat.Results) als vangnet opnieuw zetten - zo blijft de tabel correct ook
                # als -OnItem ooit een regel zou missen, en blijven bestaande aanroepers die enkel
                # $Resultaat.Results gebruiken (zonder -OnItem, zie de tests) gewoon werken.
                $rijen = @($Resultaat.Results | ForEach-Object {
                        $weergave = ConvertTo-SpoorGuiStatusDisplay -Status "$($_.Status)"
                        [PSCustomObject]@{ ComputerName = $_.ComputerName; Status = $_.Status; Color = $weergave.Color; Collector = $_.Collector; DurationMs = $_.DurationMs; Message = $_.Message }
                    })
                $script:SpoorGui.CollectionProgressItems = [System.Collections.ObjectModel.ObservableCollection[object]]::new([object[]]$rijen)
                $c.DgCollectionProgress.ItemsSource = $script:SpoorGui.CollectionProgressItems
                $c.TxtCollectionEmpty.Visibility = if ($rijen.Count -gt 0) { 'Collapsed' } else { 'Visible' }
                Write-SpoorGuiLog -Message "Verzamelen klaar. Run: $($Resultaat.Path)"
                Update-SpoorGuiRunList
            }
        })
}
