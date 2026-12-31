function Set-SpoorGuiBusy {
    <#
    .SYNOPSIS
        Schakelt alle actieknoppen in/uit en toont/verbergt de voortgangsbalk en Annuleren-knop.

    .DESCRIPTION
        Echte modulefunctie, zie de WAAROM-uitleg in Write-SpoorGuiLog. Leest de lijst
        actieknoppen uit $script:SpoorGui.ActionButtons (gezet in Show-SpoorConsoleWindow).
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Wijzigt enkel de GUI zelf (knoppen/voortgangsbalk in het geheugen), niets op het systeem.')]
    param([bool]$Busy, [string]$Text = 'Bezig...')
    $c = $script:SpoorGui.Controls
    foreach ($knop in $script:SpoorGui.ActionButtons) {
        if ($null -ne $knop) { $knop.IsEnabled = -not $Busy }
    }
    $c.PbBezig.Visibility = if ($Busy) { 'Visible' } else { 'Collapsed' }
    $c.BtnCancelAction.Visibility = if ($Busy) { 'Visible' } else { 'Collapsed' }
    $c.TxtStatusBar.Text = if ($Busy) { $Text } else { 'Gereed.' }
}
