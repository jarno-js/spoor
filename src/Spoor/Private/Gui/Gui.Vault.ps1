function Show-SpoorGuiVaultPasswordDialog {
    <#
    .SYNOPSIS
        Vraagt het wachtwoord van de SecretStore-kluis op in een eigen WPF-dialoog.

    .DESCRIPTION
        Gebeurt ALTIJD in de hoofdthread (deze functie draait nooit in de achtergrond-runspace
        van Start-SpoorGuiAction): zoals bij parallel verzamelen (deel 9) mag een
        achtergrondthread zelf nooit om dit wachtwoord vragen, want een prompt daar blijft
        onzichtbaar hangen. Het wachtwoord zelf wordt ENKEL als SecureString teruggegeven, nooit
        als platte tekst, en nergens gelogd of getoond.

        $btnOk hieronder gebruikt .GetNewClosure() om $dialoog (lokaal aan DEZE aanroep) vast te
        houden; zie de uitleg in Show-SpoorGuiTextInputDialog.
    #>
    $venster = $script:SpoorGui.Window

    $dialoog = [System.Windows.Window]::new()
    $dialoog.Title = 'Spoor - Kluis ontgrendelen'
    $dialoog.SizeToContent = [System.Windows.SizeToContent]::WidthAndHeight
    $dialoog.WindowStartupLocation = [System.Windows.WindowStartupLocation]::CenterOwner
    $dialoog.Owner = $venster
    $dialoog.ResizeMode = [System.Windows.ResizeMode]::NoResize
    $dialoog.FontFamily = $venster.FontFamily

    $stack = [System.Windows.Controls.StackPanel]::new()
    $stack.Margin = [System.Windows.Thickness]::new(16)

    $label = [System.Windows.Controls.TextBlock]::new()
    $label.Text = "Deze actie heeft de SecretStore-kluis '$($script:SpoorGui.Config.Secrets.VaultName)' nodig. Geef het wachtwoord op."
    $label.TextWrapping = [System.Windows.TextWrapping]::Wrap
    $label.Width = 320
    $label.Margin = [System.Windows.Thickness]::new(0, 0, 0, 10)

    $wachtwoordVeld = [System.Windows.Controls.PasswordBox]::new()
    $wachtwoordVeld.Width = 320
    $wachtwoordVeld.Margin = [System.Windows.Thickness]::new(0, 0, 0, 14)

    $knoppen = [System.Windows.Controls.StackPanel]::new()
    $knoppen.Orientation = [System.Windows.Controls.Orientation]::Horizontal
    $knoppen.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Right

    $btnOk = [System.Windows.Controls.Button]::new()
    $btnOk.Content = 'Ontgrendelen'
    $btnOk.IsDefault = $true
    $btnOk.Width = 110
    $btnOk.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
    $btnOk.Add_Click({ $dialoog.DialogResult = $true }.GetNewClosure())

    $btnAnnuleren = [System.Windows.Controls.Button]::new()
    $btnAnnuleren.Content = 'Annuleren'
    $btnAnnuleren.IsCancel = $true
    $btnAnnuleren.Width = 110

    [void]$knoppen.Children.Add($btnOk)
    [void]$knoppen.Children.Add($btnAnnuleren)
    [void]$stack.Children.Add($label)
    [void]$stack.Children.Add($wachtwoordVeld)
    [void]$stack.Children.Add($knoppen)
    $dialoog.Content = $stack

    $dialoog.Add_ContentRendered({ $wachtwoordVeld.Focus() | Out-Null }.GetNewClosure())
    $dialoogOk = $dialoog.ShowDialog()

    if ($dialoogOk -eq $true -and $wachtwoordVeld.SecurePassword.Length -gt 0) {
        return $wachtwoordVeld.SecurePassword
    }
    return $null
}

function Request-SpoorGuiVaultUnlock {
    <#
    .SYNOPSIS
        Ontgrendelt de kluis als dat nog niet gebeurd is deze sessie.

    .DESCRIPTION
        Geeft $true terug als de kluis (al) ontgrendeld is, $false als de gebruiker annuleerde
        of het ontgrendelen mislukte: de aanroeper mag dan de actie niet starten. Unlock-
        SecretStore draait hier, in de hoofdthread, VOOR Start-SpoorGuiAction de achtergrondactie
        start.

        Het wachtwoord wordt (als SecureString, NOOIT platte tekst) bewaard in
        $script:SpoorGui.VaultPassword in plaats van meteen gewist: Start-SpoorGuiAction geeft
        het later opnieuw mee aan ELKE nieuwe achtergrond-runspace, want zo'n runspace importeert
        de module helemaal opnieuw en kan de "ontgrendeld"-status van de hoofdthread niet
        gegarandeerd overnemen (zie Start-SpoorGuiAction). Dat is een bewuste afweging: het
        wachtwoord blijft hierdoor iets langer in het geheugen (als SecureString, dus versleuteld
        door Windows/DPAPI), zodat de gebruiker het niet bij elke knop opnieuw moet intikken.
    #>
    if ($script:SpoorGui.VaultUnlocked) {
        return $true
    }
    $wachtwoord = Show-SpoorGuiVaultPasswordDialog
    if ($null -eq $wachtwoord) {
        return $false
    }
    try {
        Unlock-SecretStore -Password $wachtwoord
        $script:SpoorGui.VaultUnlocked = $true
        $script:SpoorGui.VaultPassword = $wachtwoord
        Write-SpoorGuiLog -Message 'Kluis ontgrendeld voor deze sessie.'
        return $true
    } catch {
        Show-SpoorGuiMessage -Message "Kluis ontgrendelen mislukt: $($_.Exception.Message)" -Title 'Spoor' -Icon 'Error'
        return $false
    }
}
