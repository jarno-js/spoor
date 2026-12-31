function Initialize-SpoorGuiLoggingTab {
    <#
    .SYNOPSIS
        Koppelt het tabblad Logging: Get-/Enable-/Disable-SpoorLogging.
    #>
    param()
    $c = $script:SpoorGui.Controls

    $c.BtnRefreshLogging.Add_Click({
            $c = $script:SpoorGui.Controls
            $computers = Get-SpoorGuiSelectedComputerName
            if ($computers.Count -eq 0) {
                Show-SpoorGuiMessage -Message 'Vink minstens één pc aan.' -Icon 'Warning'
                return
            }
            if (-not (Request-SpoorGuiVaultUnlock)) { return }
            Start-SpoorGuiAction -BusyText 'Loggingstatus wordt opgehaald...' -ArgumentList @($script:SpoorGui.Config.ConfigPath, $computers) -RequiresVault -Action {
                param($ConfigPath, $Computers)
                Write-SpoorLog -Message "Get-SpoorLoggingStatus voor: $($Computers -join ', ')" -Level 'Info' -Component 'Gui'
                Get-SpoorLoggingStatus -ConfigPath $ConfigPath -ComputerName $Computers
            } -OnComplete {
                param($Resultaat, $Fout)
                $c = $script:SpoorGui.Controls
                if ($Fout) { Show-SpoorGuiMessage -Message "Mislukt: $($Fout.Exception.Message)" -Icon 'Error'; return }
                # ConvertTo-SpoorGuiPrerequisiteRow verwacht Name/Detail/Fix; LoggingResult heeft
                # die niet. Rechtstreeks kleur toevoegen is hier duidelijker dan die functie te
                # misbruiken voor een vorm waar ze niet voor gemaakt is.
                $rijen = @($Resultaat | ForEach-Object {
                        $weergave = ConvertTo-SpoorGuiStatusDisplay -Status "$($_.Status)"
                        [PSCustomObject]@{ ComputerName = $_.ComputerName; Status = $_.Status; Color = $weergave.Color; Message = $_.Message }
                    })
                $c.DgLogging.ItemsSource = $rijen
                $c.TxtLoggingEmpty.Visibility = if ($rijen.Count -gt 0) { 'Collapsed' } else { 'Visible' }
                Write-SpoorGuiLog -Message 'Loggingstatus opgehaald.'
            }
        })

    $c.BtnEnableLogging.Add_Click({
            $computers = Get-SpoorGuiSelectedComputerName
            if ($computers.Count -eq 0) { Show-SpoorGuiMessage -Message 'Vink minstens één pc aan.' -Icon 'Warning'; return }
            if (-not (Request-SpoorGuiVaultUnlock)) { return }
            Start-SpoorGuiAction -BusyText 'Logging wordt aangezet...' -ArgumentList @($script:SpoorGui.Config.ConfigPath, $computers) -RequiresVault -Action {
                param($ConfigPath, $Computers)
                Write-SpoorLog -Message "Enable-SpoorLogging voor: $($Computers -join ', ')" -Level 'Info' -Component 'Gui'
                Enable-SpoorLogging -ConfigPath $ConfigPath -ComputerName $Computers -Confirm:$false
            } -OnComplete {
                param($Resultaat, $Fout)
                $c = $script:SpoorGui.Controls
                # $Resultaat hoort bij het vaste OnComplete-contract van Start-SpoorGuiAction; deze
                # afhandelaar heeft enkel $Fout nodig.
                [void]$Resultaat
                if ($Fout) { Show-SpoorGuiMessage -Message "Mislukt: $($Fout.Exception.Message)" -Icon 'Error'; return }
                Write-SpoorGuiLog -Message 'Logging aangezet.'
                $c.BtnRefreshLogging.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Button]::ClickEvent))
            }
        })

    $c.BtnDisableLogging.Add_Click({
            $c = $script:SpoorGui.Controls
            $computers = Get-SpoorGuiSelectedComputerName
            if ($computers.Count -eq 0) { Show-SpoorGuiMessage -Message 'Vink minstens één pc aan.' -Icon 'Warning'; return }
            if (-not (Request-SpoorGuiVaultUnlock)) { return }
            if (-not (Confirm-SpoorGuiAction -Message 'De audit-/logboekinstellingen worden teruggezet naar de oorspronkelijke waarde.' -ComputerName $computers)) { return }
            Start-SpoorGuiAction -BusyText 'Logging wordt teruggedraaid...' -ArgumentList @($script:SpoorGui.Config.ConfigPath, $computers) -RequiresVault -Action {
                param($ConfigPath, $Computers)
                Write-SpoorLog -Message "Disable-SpoorLogging voor: $($Computers -join ', ')" -Level 'Info' -Component 'Gui'
                Disable-SpoorLogging -ConfigPath $ConfigPath -ComputerName $Computers -Confirm:$false
            } -OnComplete {
                param($Resultaat, $Fout)
                $c = $script:SpoorGui.Controls
                # $Resultaat hoort bij het vaste OnComplete-contract van Start-SpoorGuiAction; deze
                # afhandelaar heeft enkel $Fout nodig.
                [void]$Resultaat
                if ($Fout) { Show-SpoorGuiMessage -Message "Mislukt: $($Fout.Exception.Message)" -Icon 'Error'; return }
                Write-SpoorGuiLog -Message 'Logging teruggedraaid.'
                $c.BtnRefreshLogging.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Button]::ClickEvent))
            }
        })
}
