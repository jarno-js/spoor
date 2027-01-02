function Initialize-SpoorGuiWindow {
    <#
    .SYNOPSIS
        Bouwt het venster, de gedeelde venstertoestand, en koppelt elk tabblad. Interne functie.

    .DESCRIPTION
        Losgetrokken van Show-SpoorConsoleWindow (die enkel nog ShowDialog() erbij aanroept),
        zodat een test het venster kan opbouwen EN alle knoppen echt kan laten "klikken"
        (RaiseEvent met ClickEvent) zonder ooit ShowDialog() aan te roepen - dat zou de testrun
        laten hangen tot een mens het venster sluit. Zie tests/Gui/ShowSpoorConsole.Clicks.Tests.ps1.

        Bouwt het venster (XAML) en de gedeelde venstertoestand ($script:SpoorGui), en koppelt
        dan elk tabblad via zijn eigen Initialize-SpoorGuiXxxTab-functie
        (Private/Gui/Gui.Tab.*.ps1).

        WAAROM GEEN GENESTE FUNCTIES HIER: een eerdere versie definieerde alle hulpfuncties
        (Write-SpoorGuiLog, Start-SpoorGuiAction, Update-SpoorGui*Tab, ...) MET "function X {...}"
        BINNEN deze functie. Dat werkte niet: WPF roept een Add_Click/Add_Tick-scriptblock aan
        als eigen .NET-gebeurtenis, VOLLEDIG LOS van de PowerShell-aanroepstack die deze functie
        op dat moment zogezegd nog "actief" houdt. Zo'n los aangeroepen scriptblock vindt enkel
        MODULEFUNCTIES (de sessiestatus van de module zelf) en $script:-scope-variabelen terug -
        nooit een functie die via "function X {...}" enkel LOKAAL bestond in deze functieaanroep,
        want die lokale scope is voor WPF onzichtbaar. Daarom staan alle hulpfuncties nu als
        gewone, private MODULEFUNCTIES in Private/Gui/*.ps1, en halen ze hun venstertoestand op
        uit het gedeelde, module-scoped $script:SpoorGui (Controls/Window/Config/VaultUnlocked/
        VaultPassword/CurrentAction/SelectedRun/ActionButtons), in plaats van uit lokale
        variabelen van deze ene functieaanroep.

        OOK .GetNewClosure() LOST DIT NIET OP, EN WORDT DAAROM BIJNA NERGENS MEER GEBRUIKT: het
        bindt een scriptblock aan een NIEUWE, geïsoleerde dynamische module die de huidige
        VARIABELEN kopieert, maar GEEN functiedefinities van de module waarin het scriptblock
        oorspronkelijk stond - ook niet als het scriptblock verder gewoon normaal (zelfs
        synchroon) aangeroepen wordt. Bewijs (vers proces, geen Spoor-module nodig):
            $m = New-Module -Name Proef -ScriptBlock {
                function Priv { 'priv ok' }
                function Pub { $x = 1; & ({ "x=$x"; Priv }.GetNewClosure()) }
                Export-ModuleMember -Function Pub
            }
            Import-Module $m; Pub
            # x=1
            # Priv: The term 'Priv' is not recognized ...
        Een handler die een private Spoor-functie aanroept (Write-SpoorGuiLog, Show-
        SpoorGuiMessage, Update-SpoorGui*Tab, ...) mag dus NOOIT .GetNewClosure() gebruiken; de
        toestand die ze nodig heeft, komt op het WPF-object zelf te staan ($timer.Tag,
        $Resultaat van Start-SpoorGuiAction, ...), uitgelezen via param($sender, $e)/$sender.Tag
        of via het resultaat. .GetNewClosure() komt enkel nog voor bij een handvol dialoog-
        knoppen (Gui.Dialogs.ps1/Gui.Vault.ps1) die ENKEL lokale WPF-objecten aanraken
        ($dialoog.DialogResult = $true, Clipboard::SetText) en expliciet GEEN private functie
        aanroepen - daar is het onschadelijk en nodig om dat ene lokale object vast te houden.
    #>
    [CmdletBinding()]
    # 'System.Windows.Window' als TEKST, geen typeliteral ([System.Windows.Window]): een
    # typeliteral in een attribuut wordt opgelost zodra deze functie voor het eerst aangeroepen
    # wordt (NIET pas wanneer de Add-Type hieronder al gedraaid heeft - die staat verderop in
    # dezelfde functie, dus nog niet uitgevoerd op het moment dat PowerShell deze functie
    # compileert). In een VERS proces waar PresentationFramework nog nergens geladen is, geeft
    # dat "Unable to find type [System.Windows.Window]". Show-SpoorConsole laadt WPF daarom nu
    # zelf AL VOOR ze deze functie aanroept (zie Show-SpoorConsole.ps1); deze tekstvorm maakt die
    # volgorde bovendien niet strikt nodig voor DEZE regel specifiek, als extra vangnet.
    [OutputType('System.Windows.Window')]
    param(
        [Parameter(Mandatory)]
        [string]
        $ConfigPath
    )

    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms -ErrorAction Stop

    $xamlPad = Join-Path -Path $PSScriptRoot -ChildPath '..\..\Gui\SpoorConsole.xaml'
    [xml]$xamlXml = Get-Content -LiteralPath $xamlPad -Raw
    $xamlLezer = [System.Xml.XmlNodeReader]::new($xamlXml)
    $venster = [System.Windows.Markup.XamlReader]::Load($xamlLezer)

    # Eén hashtable met ELKE benoemde control (zie de smoke-test in tests/Gui): korter dan
    # overal opnieuw $venster.FindName('...') te schrijven, en één plek om een typefout in een
    # naam meteen op te merken (een ontbrekende sleutel geeft hieronder meteen een fout).
    $c = @{}
    foreach ($naam in (Select-Xml -Xml $xamlXml -XPath '//@*[local-name()="Name"]' | ForEach-Object { $_.Node.Value })) {
        $c[$naam] = $venster.FindName($naam)
    }

    # GEDEELDE VENSTERTOESTAND: één module-scoped hashtable in plaats van losse $script:-
    # variabelen of lokale variabelen van deze functieaanroep. Elke hulpfunctie in
    # Private/Gui/*.ps1 leest/schrijft hieruit, ongeacht vanuit welke WPF-gebeurtenis ze
    # aangeroepen wordt (zie de WAAROM-uitleg hierboven).
    $script:SpoorGui = @{
        Controls      = $c
        Window        = $venster
        Config        = (Get-SpoorConfig -Path $ConfigPath)
        VaultUnlocked = $false
        VaultPassword = $null
        CurrentAction = $null  # het PowerShell-object van de lopende achtergrondactie (voor Annuleren)
        SelectedRun   = $null
        CollectionProgressItems = $null  # ObservableCollection voor de live voortgangstabel bij Verzamelen (zie Gui.Tab.Verzamelen.ps1)
        ActionButtons = @(
            $c.BtnCheckAll, $c.BtnChangeConfig, $c.BtnChangeManagementIp, $c.BtnReOnboard,
            $c.BtnRefreshLogging, $c.BtnEnableLogging, $c.BtnDisableLogging,
            $c.BtnRefreshBaseline, $c.BtnTakeBaseline, $c.BtnStartCollection,
            $c.BtnRefreshRuns, $c.BtnOpenReport, $c.BtnCheckEvidence, $c.BtnOpenRunFolder,
            $c.BtnRefreshContainment, $c.BtnIsolate, $c.BtnLiftContainment,
            $c.BtnSetVirusTotalKey, $c.BtnClearVirusTotalKey, $c.BtnCreateClientPackage,
            $c.BtnRegisterClient, $c.BtnUnregisterClient, $c.BtnRunTests
        )
    }

    $c.TxtConfigPath.Text = $ConfigPath

    # Zonder dit schreef Write-SpoorGuiLog (en dus elke GUI-actie, component 'Gui') nergens naar
    # schijf: $script:SpoorLogState.Path was in de hoofdthread nooit gezet, enkel de console kreeg
    # iets te zien (zie Write-SpoorLog.ps1 - werkt ook zonder, maar dan zonder logbestand).
    # Dezelfde aanroep als Test-SpoorConnection/Enable-SpoorLogging/enz. al voor zichzelf doen.
    Initialize-SpoorLog -Path $script:SpoorGui.Config.Logging.Path -Level $script:SpoorGui.Config.Logging.Level -RetentionDays $script:SpoorGui.Config.Logging.RetentionDays

    Initialize-SpoorGuiActionInfrastructure
    Initialize-SpoorGuiTopBar
    Initialize-SpoorGuiStatusTab
    Initialize-SpoorGuiNetworkTab
    Initialize-SpoorGuiLoggingTab
    Initialize-SpoorGuiBaselineTab
    Initialize-SpoorGuiVerzamelenTab
    Initialize-SpoorGuiBevindingenTab
    Initialize-SpoorGuiQuarantaineTab
    Initialize-SpoorGuiBeheerTab
    Initialize-SpoorGuiTabSwitching

    Update-SpoorGuiRunList
    Write-SpoorGuiLog -Message "Spoor-beheerconsole gestart met configuratie '$ConfigPath'."

    return $venster
}

function Initialize-SpoorGuiTabSwitching {
    <#
    .SYNOPSIS
        Vernieuwt het net gekozen tabblad, ÉÉN keer, via TabControl.SelectionChanged.

    .DESCRIPTION
        GEEN TabItem.GotFocus meer (zoals Baseline/Bevindingen/Netwerk/Quarantaine vroeger
        elk apart deden): GotFocus is een routed event dat ook OPBORRELT zodra een KIND-element
        binnen het tabblad de focus krijgt - niet enkel wanneer het tabblad zelf voor het eerst
        getoond wordt. Daardoor vernieuwde bv. elke klik op een run in LstRuns (Bevindingen) de
        HELE runlijst opnieuw (met verlies van de gekozen selectie, en een lege
        bevindingentabel), en startte elke klik in het Reden-veld (Quarantaine) een nieuwe
        Get-SpoorContainmentStatus-aanroep.

        TabControl.SelectionChanged bubbelt EVENZEER op (een ListBox/DataGrid/ComboBox ergens
        binnenin een tabblad roept ook zelf een SelectionChanged-gebeurtenis op, die verder naar
        boven bubbelt tot aan de TabControl) - vandaar de controle op
        $Gebeurtenis.OriginalSource: enkel reageren als de TabControl ZELF de bron is van de
        gebeurtenis, niet een kind-element dat toevallig ook een SelectionChanged opborrelt.
    #>
    param()
    $c = $script:SpoorGui.Controls
    $c.TabHoofd.Add_SelectionChanged({
            # GEEN $EventArgs als parameternaam: dat is een automatische PowerShell-variabele
            # (PSScriptAnalyzer: PSAvoidAssignmentToAutomaticVariable), toevallig aanschrijven
            # zou onbedoelde neveneffecten kunnen geven.
            param($Afzender, $Gebeurtenis)
            if (-not [object]::ReferenceEquals($Gebeurtenis.OriginalSource, $Afzender)) {
                return
            }
            $c = $script:SpoorGui.Controls
            switch ($Afzender.SelectedItem) {
                $c.TabNetwerk { Update-SpoorGuiNetworkTab }
                $c.TabBaseline { Update-SpoorGuiBaselineTab }
                $c.TabBevindingen { Update-SpoorGuiRunList }
                $c.TabQuarantaine { Update-SpoorGuiContainment }
            }
        })
}
