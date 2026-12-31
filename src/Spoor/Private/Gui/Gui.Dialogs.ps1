function Confirm-SpoorGuiAction {
    <#
    .SYNOPSIS
        Toont een WPF-bevestigingsdialoog voor elke actie met ConfirmImpact High.

    .DESCRIPTION
        Zegt WAT er gebeurt en op WELKE pc's; geeft $true/$false terug in plaats van zelf de
        Spoor-functie aan te roepen, zodat de aanroeper nadien zelf -Confirm:$false kan
        doorgeven (de bevestiging is dan al gebeurd, hier, GEEN tweede keer via de ingebouwde
        PowerShell-bevestiging die een achtergrondthread toch nooit zou kunnen tonen).

        Echte modulefunctie: zie de WAAROM-uitleg (closure != functie-scope) in Write-SpoorGuiLog.
    #>
    param([string]$Message, [string[]]$ComputerName)
    $venster = $script:SpoorGui.Window

    $volledigeTekst = $Message
    if ($ComputerName.Count -gt 0) {
        $volledigeTekst += "`n`nPc('s): $($ComputerName -join ', ')"
    }
    $resultaat = [System.Windows.MessageBox]::Show(
        $venster, $volledigeTekst, 'Spoor - Bevestiging vereist',
        [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Warning,
        [System.Windows.MessageBoxResult]::No)
    return ($resultaat -eq [System.Windows.MessageBoxResult]::Yes)
}

function Show-SpoorGuiMessage {
    <#
    .SYNOPSIS
        Toont een eenvoudige WPF-melding (OK-knop).

    .DESCRIPTION
        Echte modulefunctie: zie de WAAROM-uitleg (closure != functie-scope) in Write-SpoorGuiLog.
    #>
    param([string]$Message, [string]$Title = 'Spoor', [string]$Icon = 'Information')
    $venster = $script:SpoorGui.Window
    [System.Windows.MessageBox]::Show($venster, $Message, $Title, [System.Windows.MessageBoxButton]::OK, $Icon) | Out-Null
}

function Show-SpoorGuiTextInputDialog {
    <#
    .SYNOPSIS
        Kleine WPF-invoerdialoog: één label, één tekstveld, OK/Annuleren.

    .DESCRIPTION
        De knoppen HIERBINNEN ($btnOk/$btnAnnuleren) gebruiken wel degelijk .GetNewClosure():
        $dialoog en $invoerVeld zijn LOKALE variabelen van DEZE ene aanroep (deze functie kan
        meerdere keren na elkaar aangeroepen worden, telkens met een eigen dialoogvenster), en
        worden pas gebruikt zodra WPF de Click-gebeurtenis afvuurt - dus NA deze aanroep van
        Show-SpoorGuiTextInputDialog, vanuit een heel ANDERE aanroepcontext. Zonder closure zou
        het scriptblock dan geen van beide meer kennen. Dit mag hier WEL met .GetNewClosure(),
        want deze twee scriptblocks roepen GEEN ENKELE private Spoor-functie aan (enkel
        .DialogResult/.Focus()/.SelectAll() op hun eigen, meegegeven WPF-object) - .GetNewClosure()
        bindt een scriptblock aan een NIEUWE, geïsoleerde dynamische module die de huidige
        variabelen kopieert maar GEEN functiedefinities van de oorspronkelijke module meeneemt
        (zie Write-SpoorGuiLog voor het bewijs), dus zodra een handler een private functie
        (Write-SpoorGuiLog, Show-SpoorGuiMessage, ...) moet aanroepen, mag .GetNewClosure() hier
        NIET meer gebruikt worden.
    #>
    param([string]$Title, [string]$Prompt, [string]$InitialValue = '')
    $venster = $script:SpoorGui.Window

    $dialoog = [System.Windows.Window]::new()
    $dialoog.Title = $Title
    $dialoog.SizeToContent = [System.Windows.SizeToContent]::WidthAndHeight
    $dialoog.WindowStartupLocation = [System.Windows.WindowStartupLocation]::CenterOwner
    $dialoog.Owner = $venster
    $dialoog.ResizeMode = [System.Windows.ResizeMode]::NoResize
    $dialoog.FontFamily = $venster.FontFamily

    $stack = [System.Windows.Controls.StackPanel]::new()
    $stack.Margin = [System.Windows.Thickness]::new(16)
    $label = [System.Windows.Controls.TextBlock]::new()
    $label.Text = $Prompt
    $label.TextWrapping = [System.Windows.TextWrapping]::Wrap
    $label.Width = 340
    $label.Margin = [System.Windows.Thickness]::new(0, 0, 0, 10)
    $invoerVeld = [System.Windows.Controls.TextBox]::new()
    $invoerVeld.Width = 340
    $invoerVeld.Text = $InitialValue
    $invoerVeld.Margin = [System.Windows.Thickness]::new(0, 0, 0, 14)
    $knoppen = [System.Windows.Controls.StackPanel]::new()
    $knoppen.Orientation = [System.Windows.Controls.Orientation]::Horizontal
    $knoppen.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Right
    $btnOk = [System.Windows.Controls.Button]::new()
    $btnOk.Content = 'OK'
    $btnOk.IsDefault = $true
    $btnOk.Width = 100
    $btnOk.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
    $btnOk.Add_Click({ $dialoog.DialogResult = $true }.GetNewClosure())
    $btnAnnuleren = [System.Windows.Controls.Button]::new()
    $btnAnnuleren.Content = 'Annuleren'
    $btnAnnuleren.IsCancel = $true
    $btnAnnuleren.Width = 100
    [void]$knoppen.Children.Add($btnOk)
    [void]$knoppen.Children.Add($btnAnnuleren)
    [void]$stack.Children.Add($label)
    [void]$stack.Children.Add($invoerVeld)
    [void]$stack.Children.Add($knoppen)
    $dialoog.Content = $stack
    $dialoog.Add_ContentRendered({ $invoerVeld.Focus() | Out-Null; $invoerVeld.SelectAll() }.GetNewClosure())

    if ($dialoog.ShowDialog() -eq $true) {
        return $invoerVeld.Text
    }
    return $null
}

function Show-SpoorGuiCopyableTextDialog {
    <#
    .SYNOPSIS
        Toont tekst (bv. de exacte opdracht voor een doel-pc) met een kopieerknop.

    .DESCRIPTION
        $btnKopieer hieronder gebruikt .GetNewClosure() om $Text (een parameter van DEZE
        aanroep) vast te houden; zie de uitleg in Show-SpoorGuiTextInputDialog hierboven.
    #>
    param([string]$Title, [string]$Label, [string]$Text)
    $venster = $script:SpoorGui.Window

    $dialoog = [System.Windows.Window]::new()
    $dialoog.Title = $Title
    $dialoog.SizeToContent = [System.Windows.SizeToContent]::WidthAndHeight
    $dialoog.WindowStartupLocation = [System.Windows.WindowStartupLocation]::CenterOwner
    $dialoog.Owner = $venster
    $dialoog.FontFamily = $venster.FontFamily

    $stack = [System.Windows.Controls.StackPanel]::new()
    $stack.Margin = [System.Windows.Thickness]::new(16)
    $labelTekst = [System.Windows.Controls.TextBlock]::new()
    $labelTekst.Text = $Label
    $labelTekst.TextWrapping = [System.Windows.TextWrapping]::Wrap
    $labelTekst.Width = 460
    $labelTekst.Margin = [System.Windows.Thickness]::new(0, 0, 0, 8)
    $tekstVeld = [System.Windows.Controls.TextBox]::new()
    $tekstVeld.Text = $Text
    $tekstVeld.IsReadOnly = $true
    $tekstVeld.TextWrapping = [System.Windows.TextWrapping]::Wrap
    $tekstVeld.Width = 460
    $tekstVeld.FontFamily = 'Consolas'
    $tekstVeld.Margin = [System.Windows.Thickness]::new(0, 0, 0, 14)
    $knoppen = [System.Windows.Controls.StackPanel]::new()
    $knoppen.Orientation = [System.Windows.Controls.Orientation]::Horizontal
    $knoppen.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Right
    $btnKopieer = [System.Windows.Controls.Button]::new()
    $btnKopieer.Content = 'Kopiëren'
    $btnKopieer.Width = 100
    $btnKopieer.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
    $btnKopieer.Add_Click({ [System.Windows.Clipboard]::SetText($Text) }.GetNewClosure())
    $btnSluiten = [System.Windows.Controls.Button]::new()
    $btnSluiten.Content = 'Sluiten'
    $btnSluiten.IsCancel = $true
    $btnSluiten.Width = 100
    [void]$knoppen.Children.Add($btnKopieer)
    [void]$knoppen.Children.Add($btnSluiten)
    [void]$stack.Children.Add($labelTekst)
    [void]$stack.Children.Add($tekstVeld)
    [void]$stack.Children.Add($knoppen)
    $dialoog.Content = $stack
    $dialoog.ShowDialog() | Out-Null
}
