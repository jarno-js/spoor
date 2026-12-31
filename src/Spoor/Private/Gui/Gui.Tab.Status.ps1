function Initialize-SpoorGuiStatusTab {
    <#
    .SYNOPSIS
        Koppelt het tabblad Status: Test-SpoorPrerequisite en Test-SpoorConnection.
    #>
    param()
    $c = $script:SpoorGui.Controls

    $c.BtnCheckAll.Add_Click({
            $c = $script:SpoorGui.Controls
            $computers = Get-SpoorGuiSelectedComputerName
            # Test-SpoorConnection (hieronder, enkel als er pc's aangevinkt zijn) heeft de
            # credentials uit de kluis nodig om een sessie te openen; Test-SpoorPrerequisite
            # alleen (geen pc's aangevinkt) niet.
            if ($computers.Count -gt 0 -and -not (Request-SpoorGuiVaultUnlock)) { return }
            $c.DgPrerequisite.ItemsSource = $null
            $c.DgConnection.ItemsSource = $null
            Start-SpoorGuiAction -BusyText 'Vereisten en verbindingen worden gecontroleerd...' -ArgumentList @($script:SpoorGui.Config.ConfigPath, $computers) -RequiresVault:($computers.Count -gt 0) -Action {
                param($ConfigPath, $Computers)
                Write-SpoorLog -Message 'Test-SpoorPrerequisite wordt uitgevoerd...' -Level 'Info' -Component 'Gui'
                $prereq = @(Test-SpoorPrerequisite -ConfigPath $ConfigPath)
                $verbinding = @()
                if ($Computers.Count -gt 0) {
                    Write-SpoorLog -Message "Test-SpoorConnection wordt uitgevoerd voor: $($Computers -join ', ')" -Level 'Info' -Component 'Gui'
                    $verbinding = @(Test-SpoorConnection -ConfigPath $ConfigPath -ComputerName $Computers)
                }
                [PSCustomObject]@{ Prerequisite = $prereq; Connection = $verbinding }
            } -OnComplete {
                param($Resultaat, $Fout)
                $c = $script:SpoorGui.Controls
                if ($Fout) {
                    Show-SpoorGuiMessage -Message "De controle is mislukt: $($Fout.Exception.Message)" -Icon 'Error'
                    return
                }
                $prereqRijen = @($Resultaat.Prerequisite | ConvertTo-SpoorGuiPrerequisiteRow)
                $connectionRijen = @($Resultaat.Connection | ConvertTo-SpoorGuiConnectionRow)
                $c.DgPrerequisite.ItemsSource = $prereqRijen
                $c.DgConnection.ItemsSource = $connectionRijen
                $c.TxtPrerequisiteEmpty.Visibility = if ($prereqRijen.Count -gt 0) { 'Collapsed' } else { 'Visible' }
                $c.TxtConnectionEmpty.Visibility = if ($connectionRijen.Count -gt 0) { 'Collapsed' } else { 'Visible' }
                Write-SpoorGuiLog -Message 'Controle klaar.'
            }
        })
}
