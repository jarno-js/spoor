function Update-SpoorGuiContainment {
    <#
    .SYNOPSIS
        Haalt de quarantainestatus op voor de aangevinkte pc's (achtergrondactie).
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Start enkel een achtergrondactie die de status OPVRAAGT; die actie zelf wijzigt niets op het systeem.')]
    param()
    $computers = Get-SpoorGuiSelectedComputerName
    if ($computers.Count -eq 0) { return }
    if (-not (Request-SpoorGuiVaultUnlock)) { return }
    Start-SpoorGuiAction -BusyText 'Quarantainestatus wordt opgehaald...' -ArgumentList @($script:SpoorGui.Config.ConfigPath, $computers) -RequiresVault -Action {
        param($ConfigPath, $Computers)
        Write-SpoorLog -Message "Get-SpoorContainmentStatus voor: $($Computers -join ', ')" -Level 'Info' -Component 'Gui'
        Get-SpoorContainmentStatus -ConfigPath $ConfigPath -ComputerName $Computers
    } -OnComplete {
        param($Resultaat, $Fout)
        $c = $script:SpoorGui.Controls
        if ($Fout) { Show-SpoorGuiMessage -Message "Mislukt: $($Fout.Exception.Message)" -Icon 'Error'; return }
        $rijen = @($Resultaat | ForEach-Object {
                $weergave = ConvertTo-SpoorGuiStatusDisplay -Status "$($_.Status)"
                [PSCustomObject]@{
                    # IsChecked = $false: eigen aanvinkkolom voor Isoleren/Opheffen (zie
                    # Get-SpoorGuiSelectedContainmentComputerName), los van de pc-vinkjes
                    # bovenaan (LstComputers, die enkel bepalen voor welke pc's status OPGEHAALD
                    # wordt). Standaard NIETS aangevinkt: de gebruiker moet hier bewust kiezen
                    # welke pc('s) Isoleren/Opheffen mag raken.
                    IsChecked    = $false
                    ComputerName = $_.ComputerName; Status = $_.Status; Color = $weergave.Color
                    IsIsolated   = $_.IsIsolated; IsolatedAtUtc = $_.IsolatedAtUtc; IsolatedBy = $_.IsolatedBy; Message = $_.Message
                }
            })
        $c.DgContainment.ItemsSource = $rijen
        $c.TxtContainmentEmpty.Visibility = if ($rijen.Count -gt 0) { 'Collapsed' } else { 'Visible' }
        Write-SpoorGuiLog -Message 'Quarantainestatus opgehaald.'
    }
}

function Get-SpoorGuiSelectedContainmentComputerName {
    <#
    .SYNOPSIS
        Geeft de namen van de pc's terug die AANGEVINKT zijn in de Quarantaine-statustabel
        (DgContainment), niet de pc-vinkjes bovenaan (LstComputers).

    .DESCRIPTION
        Isoleren/Opheffen gebruiken NOOIT Get-SpoorGuiSelectedComputerName (de pc-vinkjes
        bovenaan): die bepalen enkel welke pc's status ophaalt bij "Status ophalen", en stonden
        daardoor meestal allebei aan - zonder deze eigen kolom raakte Isoleren/Opheffen dan
        altijd BEIDE pc's, ongeacht wat de gebruiker in de tabel zelf probeerde te kiezen.

        Write-Output -NoEnumerate: zie dezelfde WAAROM-uitleg bij Get-SpoorGuiSelectedComputerName
        (Gui.ComputerList.ps1) - zonder dit geeft PRECIES ÉÉN aangevinkte pc hier een kale
        string terug in plaats van een array, en crasht "$computers.Count" onder StrictMode.
    #>
    $c = $script:SpoorGui.Controls
    Write-Output -InputObject @($c.DgContainment.ItemsSource | Where-Object IsChecked | ForEach-Object { $_.ComputerName }) -NoEnumerate
}

function Initialize-SpoorGuiQuarantaineTab {
    <#
    .SYNOPSIS
        Koppelt het tabblad Quarantaine: isoleren en opheffen.
    #>
    param()
    $c = $script:SpoorGui.Controls

    $c.BtnRefreshContainment.Add_Click({ Update-SpoorGuiContainment })

    $c.BtnIsolate.Add_Click({
            $c = $script:SpoorGui.Controls
            $computers = Get-SpoorGuiSelectedContainmentComputerName
            if ($computers.Count -eq 0) { Show-SpoorGuiMessage -Message 'Vink minstens één pc aan in de tabel hierboven.' -Icon 'Warning'; return }
            if (-not (Test-SpoorGuiRequiredText -Value $c.TxtIsolateReason.Text)) {
                Show-SpoorGuiMessage -Message 'Geef een reden op voor de isolatie.' -Icon 'Warning'
                return
            }
            if (-not (Confirm-SpoorGuiAction -Message 'Dit schakelt het netwerk van de pc vrijwel volledig uit (enkel de beheer-pc blijft bereikbaar).' -ComputerName $computers)) { return }
            if (-not (Request-SpoorGuiVaultUnlock)) { return }
            $reden = $c.TxtIsolateReason.Text
            Start-SpoorGuiAction -BusyText 'Pc(s) worden geïsoleerd...' -ArgumentList @($script:SpoorGui.Config.ConfigPath, $computers, $reden) -RequiresVault -Action {
                param($ConfigPath, $Computers, $Reden)
                Write-SpoorLog -Message "Invoke-SpoorContainment -Isolate voor: $($Computers -join ', ')" -Level 'Info' -Component 'Gui'
                Invoke-SpoorContainment -ConfigPath $ConfigPath -ComputerName $Computers -Isolate -Reason $Reden -Confirm:$false
            } -OnComplete {
                param($Resultaat, $Fout)
                $c = $script:SpoorGui.Controls
                # $Resultaat hoort bij het vaste OnComplete-contract van Start-SpoorGuiAction; deze
                # afhandelaar heeft enkel $Fout nodig.
                [void]$Resultaat
                if ($Fout) { Show-SpoorGuiMessage -Message "Isoleren is mislukt: $($Fout.Exception.Message)" -Icon 'Error'; return }
                Write-SpoorGuiLog -Message 'Isolatie-opdracht verwerkt.'
                $c.TxtIsolateReason.Text = ''
                Update-SpoorGuiContainment
            }
        })

    $c.BtnLiftContainment.Add_Click({
            $computers = Get-SpoorGuiSelectedContainmentComputerName
            if ($computers.Count -eq 0) { Show-SpoorGuiMessage -Message 'Vink minstens één pc aan in de tabel hierboven.' -Icon 'Warning'; return }
            if (-not (Confirm-SpoorGuiAction -Message 'De isolatie wordt opgeheven: de pc krijgt weer normale netwerktoegang.' -ComputerName $computers)) { return }
            if (-not (Request-SpoorGuiVaultUnlock)) { return }
            Start-SpoorGuiAction -BusyText 'Isolatie wordt opgeheven...' -ArgumentList @($script:SpoorGui.Config.ConfigPath, $computers) -RequiresVault -Action {
                param($ConfigPath, $Computers)
                Write-SpoorLog -Message "Undo-SpoorContainment voor: $($Computers -join ', ')" -Level 'Info' -Component 'Gui'
                Undo-SpoorContainment -ConfigPath $ConfigPath -ComputerName $Computers -Confirm:$false
            } -OnComplete {
                param($Resultaat, $Fout)
                # $Resultaat hoort bij het vaste OnComplete-contract van Start-SpoorGuiAction; deze
                # afhandelaar heeft enkel $Fout nodig.
                [void]$Resultaat
                if ($Fout) { Show-SpoorGuiMessage -Message "Opheffen is mislukt: $($Fout.Exception.Message)" -Icon 'Error'; return }
                Write-SpoorGuiLog -Message 'Isolatie opgeheven.'
                Update-SpoorGuiContainment
            }
        })
}
