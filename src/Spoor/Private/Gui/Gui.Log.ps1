function Write-SpoorGuiLog {
    <#
    .SYNOPSIS
        Toont een regel in het logvenster EN schrijft ze weg via Write-SpoorLog (component
        'Gui'), zodat GUI-acties in hetzelfde logbestand terechtkomen als de rest van Spoor.

    .DESCRIPTION
        ECHTE MODULEFUNCTIE (geen geneste functie binnen Show-SpoorConsoleWindow): een WPF-
        gebeurtenis (Add_Click, DispatcherTimer.Add_Tick, ...) wordt door WPF zelf aangeroepen,
        buiten elke PowerShell-aanroepstack om. Zo'n aanroep vindt enkel MODULEFUNCTIES (de
        sessiestatus van de module zelf) en $script:-scope-variabelen terug - NOOIT een functie
        die enkel lokaal met "function X { ... }" binnen een ANDERE functie-aanroep gedefinieerd
        werd (die bestond enkel in die ene aanroep z'n lokale scope, en is dus allang verdwenen
        tegen de tijd dat de knop echt ingedrukt wordt). .GetNewClosure() lost dat niet op: het
        bindt het scriptblock aan een NIEUWE, geïsoleerde dynamische module die enkel de
        VARIABELEN van dat moment kopieert, geen functiedefinities. Vandaar: elke hulpfunctie die
        een GUI-gebeurtenis nodig heeft, staat hier als gewone, private modulefunctie (zie
        Private/Gui/*.ps1), en haalt haar venstertoestand op uit het gedeelde, module-scoped
        $script:SpoorGui (gezet in Show-SpoorConsoleWindow).
    #>
    param([string]$Message, [string]$Level = 'Info')
    $c = $script:SpoorGui.Controls
    $tijd = (Get-Date).ToString('HH:mm:ss')
    $c.TxtLog.AppendText("[$tijd] $Message`r`n")
    $c.TxtLog.ScrollToEnd()
    Write-SpoorLog -Message $Message -Level $Level -Component 'Gui'
}
