function Show-SpoorConsole {
    <#
    .SYNOPSIS
        Opent de grafische beheerconsole van Spoor.

    .DESCRIPTION
        Een WPF-venster (XAML, zie Gui/SpoorConsole.xaml) bovenop de bestaande publieke
        functies van Spoor: de GUI roept enkel Test-SpoorPrerequisite, Invoke-SpoorCollection,
        Invoke-SpoorContainment, enzovoort aan, net zoals een gebruiker dat vanaf de
        opdrachtregel zou doen. Er zit geen eigen verzamel-/analyse-/isolatielogica in de GUI.

        CONFIGURATIE: zonder -ConfigPath geldt eerst $env:SPOOR_CONFIG, en anders
        'config\Spoor.config.psd1' naast de module (zie Resolve-SpoorGuiConfigPath hieronder).
        Nadien wordt $env:SPOOR_CONFIG op het GEVONDEN pad gezet VOOR er ook maar één Spoor-
        functie aangeroepen wordt: zo gebruiken alle tabbladen (en elke actie die zelf weer
        Get-SpoorConfig aanroept, bv. in een achtergrondtaak) gegarandeerd DEZELFDE configuratie
        als wat bovenaan het venster te zien is, ook al resolvet Get-SpoorConfig zijn eigen
        standaardpad anders (de HUIDIGE map, niet "naast de module").

        STA-RUNSPACE: WPF vereist een STA-thread (Single-Threaded Apartment: COM-onderdelen
        die WPF intern gebruikt - o.a. voor de klembordtoegang van TextBox en sommige
        besturingselementen - werken enkel zo). Windows PowerShell 5.1 start interactief
        standaard al in STA, maar PowerShell 7 (pwsh, hier de enige ondersteunde shell voor
        deze module) start STANDAARD in MTA (MultiThreaded Apartment), tenzij `pwsh -sta`
        expliciet gebruikt werd. Deze functie moet dus zelf controleren of de HUIDIGE thread
        al STA is; zo niet, dan start ze een VOLLEDIG NIEUWE, EIGEN runspace met
        ApartmentState = 'Sta', importeert Spoor daar opnieuw, en voert het venster DAAR uit
        (synchroon, .Invoke(), zodat deze functie pas teruggeeft als het venster weer sloot) -
        in plaats van de bestaande thread/runspace achteraf van apartment state te laten
        veranderen (dat kan niet meer nadat een thread al gestart is).

        Show-SpoorConsoleWindow (hieronder, in hetzelfde bestand) bevat de eigenlijke
        venster-logica, maar wordt NERGENS apart geëxporteerd (enkel de bestandsnaam
        'Show-SpoorConsole' staat in Spoor.psd1's FunctionsToExport): dat is bewust, net als
        ConvertTo-IsoDate binnen Collectors/Accounts/Collect.ps1 een interne hulpfunctie is.
        Een NIEUWE runspace (ook de STA-runspace hierboven) ziet die functie na Import-Module
        daardoor NOOIT rechtstreeks (private functies bestaan enkel in de sessiestatus van de
        module zelf, zie Invoke-SpoorParallelCollection.ps1 voor dezelfde beperking/oplossing):
        ze wordt daarom altijd via het moduleobject zelf aangeroepen (& $module { ... }), het
        exact mechanisme waarmee Pester's InModuleScope een private functie bereikt.

    .PARAMETER ConfigPath
        Optioneel pad naar het .psd1-configuratiebestand. Zonder deze parameter: $env:SPOOR_CONFIG,
        en anders 'config\Spoor.config.psd1' naast de module.

    .EXAMPLE
        Show-SpoorConsole

        Opent de beheerconsole met de standaardconfiguratie.

    .EXAMPLE
        Show-SpoorConsole -ConfigPath 'C:\Spoor\config\Demo.psd1'

        Opent de beheerconsole met een specifiek configuratiebestand.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter()]
        [string]
        $ConfigPath
    )

    $opgelostPad = Resolve-SpoorGuiConfigPath -ConfigPath $ConfigPath
    $env:SPOOR_CONFIG = $opgelostPad

    $module = Get-Module -Name 'Spoor' | Select-Object -First 1

    if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -eq [System.Threading.ApartmentState]::STA) {
        & $module { param($Pad) Show-SpoorConsoleWindow -ConfigPath $Pad } $opgelostPad
        return
    }

    Write-Verbose 'Spoor: de huidige thread is geen STA; de GUI start in een eigen STA-runspace.'
    $manifestPad = $module.Path
    $staRunspace = [runspacefactory]::CreateRunspace()
    $staRunspace.ApartmentState = [System.Threading.ApartmentState]::STA
    $staRunspace.ThreadOptions = [System.Management.Automation.Runspaces.PSThreadOptions]::ReuseThread
    $staRunspace.Open()

    try {
        $ps = [powershell]::Create()
        $ps.Runspace = $staRunspace
        [void]$ps.AddScript({
                param($ManifestPad, $Pad)
                Import-Module -Name $ManifestPad -Force -ErrorAction Stop
                $module = Get-Module -Name 'Spoor' | Select-Object -First 1
                & $module { param($Pad) Show-SpoorConsoleWindow -ConfigPath $Pad } $Pad
            }).AddArgument($manifestPad).AddArgument($opgelostPad)

        # .Invoke() (synchroon): Show-SpoorConsole geeft pas terug als het venster weer sloot,
        # net als een normale ShowDialog()-aanroep vanuit de aanroepende shell zelf zou doen.
        $ps.Invoke() | Out-Null
        if ($ps.Streams.Error.Count -gt 0) {
            throw $ps.Streams.Error[0]
        }
    } finally {
        $ps.Dispose()
        $staRunspace.Close()
        $staRunspace.Dispose()
    }
}

function Resolve-SpoorGuiConfigPath {
    <#
    .SYNOPSIS
        Bepaalt welk configuratiebestand Show-SpoorConsole gebruikt.

    .DESCRIPTION
        Volgorde: -ConfigPath > $env:SPOOR_CONFIG > 'config\Spoor.config.psd1' naast de module
        (twee niveaus boven dit bestand: src\Spoor\Public\ -> src\Spoor\ -> de repo-/moduleroot).
        Dit is BEWUST ANDERS dan Get-SpoorConfig's eigen standaardpad (de HUIDIGE werkmap): een
        GUI heeft geen vaste, voorspelbare werkmap (ze kan vanaf eender waar gestart worden),
        dus "naast de module" is hier de enige stabiele standaardlocatie. Gooit een duidelijke
        fout als er, ook met deze regels, geen bestaand bestand gevonden wordt - vóór er ook
        maar iets van de GUI opgebouwd wordt.

    .PARAMETER ConfigPath
        De expliciet opgegeven -ConfigPath van Show-SpoorConsole, of $null/leeg.

    .EXAMPLE
        Resolve-SpoorGuiConfigPath -ConfigPath $null
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter()]
        [AllowNull()]
        [AllowEmptyString()]
        [string]
        $ConfigPath
    )

    $kandidaat = $ConfigPath
    if (-not $kandidaat) {
        $kandidaat = $env:SPOOR_CONFIG
    }
    if (-not $kandidaat) {
        # $PSScriptRoot is hier ...\src\Spoor\Public; drie niveaus omhoog is de repo-/
        # projectroot (...\), waar config\Spoor.config.psd1 naast src\ staat.
        $projectRoot = Split-Path -Path (Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent) -Parent
        $kandidaat = Join-Path -Path $projectRoot -ChildPath 'config\Spoor.config.psd1'
    }

    if (-not (Test-Path -LiteralPath $kandidaat -PathType Leaf)) {
        throw "Spoor: geen configuratiebestand gevonden op '$kandidaat'. Geef -ConfigPath op, zet `$env:SPOOR_CONFIG, of plaats config\Spoor.config.psd1 naast de module."
    }
    return (Resolve-Path -LiteralPath $kandidaat).ProviderPath
}

function Show-SpoorConsoleWindow {
    <#
    .SYNOPSIS
        Bouwt en toont het venster van Show-SpoorConsole. Interne functie, zie Show-SpoorConsole.

    .DESCRIPTION
        ALLE WPF-logica staat hier (het venster bouwen, besturingselementen koppelen aan
        Spoor-functies); de pure, testbare berekeningen (statuskleuren, rij-opbouw,
        subnetwiskunde, de veilige wijziging van ManagementHost.IPAddress) staan in
        Private/Gui/ en worden hier enkel AANGEROEPEN. Draait altijd al in een STA-thread
        (zie Show-SpoorConsole hierboven): deze functie controleert dat zelf niet nogmaals.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]
        [string]
        $ConfigPath
    )

    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms -ErrorAction Stop

    $xamlPad = Join-Path -Path $PSScriptRoot -ChildPath '..\Gui\SpoorConsole.xaml'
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

    $script:SpoorGuiConfig = Get-SpoorConfig -Path $ConfigPath
    $script:SpoorGuiVaultOntgrendeld = $false
    $script:SpoorGuiHuidigeActie = $null  # het PowerShell-object van de lopende achtergrondactie (voor Annuleren)
    $script:SpoorGuiGekozenRun = $null

    $c.TxtConfigPath.Text = $ConfigPath

    # ---------------------------------------------------------------- Logboek
    function Write-SpoorGuiLog {
        <#
        .SYNOPSIS
            Toont een regel in het logvenster EN schrijft ze weg via Write-SpoorLog (component
            'Gui'), zodat GUI-acties in hetzelfde logbestand terechtkomen als de rest van Spoor.
        #>
        param([string]$Message, [string]$Level = 'Info')
        $tijd = (Get-Date).ToString('HH:mm:ss')
        $c.TxtLog.AppendText("[$tijd] $Message`r`n")
        $c.TxtLog.ScrollToEnd()
        Write-SpoorLog -Message $Message -Level $Level -Component 'Gui'
    }

    # ---------------------------------------------------------------- Bezig/gereed
    # Alle knoppen die een Spoor-functie aanroepen: tijdens een actie allemaal uitgeschakeld
    # (zie Architectuur punt 3), zodat niemand per ongeluk een tweede actie start terwijl de
    # eerste nog in de achtergrond-runspace bezig is.
    $script:SpoorGuiActieKnoppen = @(
        $c.BtnCheckAll, $c.BtnChangeConfig, $c.BtnChangeManagementIp, $c.BtnReOnboard,
        $c.BtnRefreshLogging, $c.BtnEnableLogging, $c.BtnDisableLogging,
        $c.BtnRefreshBaseline, $c.BtnTakeBaseline, $c.BtnStartCollection,
        $c.BtnRefreshRuns, $c.BtnOpenReport, $c.BtnCheckEvidence, $c.BtnOpenRunFolder,
        $c.BtnRefreshContainment, $c.BtnIsolate, $c.BtnLiftContainment,
        $c.BtnSetVirusTotalKey, $c.BtnClearVirusTotalKey, $c.BtnCreateClientPackage,
        $c.BtnRegisterClient, $c.BtnUnregisterClient, $c.BtnRunTests
    )

    function Set-SpoorGuiBusy {
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Wijzigt enkel de GUI zelf (knoppen/voortgangsbalk in het geheugen), niets op het systeem.')]
        param([bool]$Busy, [string]$Text = 'Bezig...')
        foreach ($knop in $script:SpoorGuiActieKnoppen) {
            if ($null -ne $knop) { $knop.IsEnabled = -not $Busy }
        }
        $c.PbBezig.Visibility = if ($Busy) { 'Visible' } else { 'Collapsed' }
        $c.BtnCancelAction.Visibility = if ($Busy) { 'Visible' } else { 'Collapsed' }
        $c.TxtStatusBar.Text = if ($Busy) { $Text } else { 'Gereed.' }
    }

    # ---------------------------------------------------------------- Bevestiging (ConfirmImpact High)
    function Confirm-SpoorGuiAction {
        <#
        .SYNOPSIS
            Toont een WPF-bevestigingsdialoog voor elke actie met ConfirmImpact High.

        .DESCRIPTION
            Zegt WAT er gebeurt en op WELKE pc's (zie Architectuur punt 5); geeft $true/$false
            terug in plaats van zelf de Spoor-functie aan te roepen, zodat de aanroeper nadien
            zelf -Confirm:$false kan doorgeven (de bevestiging is dan al gebeurd, hier, GEEN
            tweede keer via de ingebouwde PowerShell-bevestiging die een achtergrondthread toch
            nooit zou kunnen tonen).
        #>
        param([string]$Message, [string[]]$ComputerName)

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
        param([string]$Message, [string]$Title = 'Spoor', [string]$Icon = 'Information')
        [System.Windows.MessageBox]::Show($venster, $Message, $Title, [System.Windows.MessageBoxButton]::OK, $Icon) | Out-Null
    }

    # ---------------------------------------------------------------- Kluiswachtwoord
    function Show-SpoorGuiVaultPasswordDialog {
        <#
        .SYNOPSIS
            Vraagt het wachtwoord van de SecretStore-kluis op in een eigen WPF-dialoog.

        .DESCRIPTION
            Gebeurt ALTIJD in de hoofdthread (deze functie draait nooit in de achtergrond-
            runspace van Start-SpoorGuiAction): zoals bij parallel verzamelen (deel 9) mag een
            achtergrondthread zelf nooit om dit wachtwoord vragen, want een prompt daar blijft
            onzichtbaar hangen. Het wachtwoord zelf wordt ENKEL als SecureString teruggegeven,
            nooit als platte tekst, en nergens gelogd of getoond.
        #>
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
        $label.Text = "Deze actie heeft de SecretStore-kluis '$($script:SpoorGuiConfig.Secrets.VaultName)' nodig. Geef het wachtwoord op."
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
            Geeft $true terug als de kluis (al) ontgrendeld is, $false als de gebruiker
            annuleerde of het ontgrendelen mislukte: de aanroeper mag dan de actie niet starten.
            Unlock-SecretStore draait hier, in de hoofdthread, VOOR Start-SpoorGuiAction de
            achtergrondactie start (zie Architectuur punt 4).
        #>
        if ($script:SpoorGuiVaultOntgrendeld) {
            return $true
        }
        $wachtwoord = Show-SpoorGuiVaultPasswordDialog
        if ($null -eq $wachtwoord) {
            return $false
        }
        try {
            Unlock-SecretStore -Password $wachtwoord
            $script:SpoorGuiVaultOntgrendeld = $true
            Write-SpoorGuiLog -Message 'Kluis ontgrendeld voor deze sessie.'
            return $true
        } catch {
            Show-SpoorGuiMessage -Message "Kluis ontgrendelen mislukt: $($_.Exception.Message)" -Title 'Spoor' -Icon 'Error'
            return $false
        } finally {
            $wachtwoord = $null
        }
    }

    # ---------------------------------------------------------------- Achtergrondacties
    function Start-SpoorGuiAction {
        <#
        .SYNOPSIS
            Voert $Action uit in een eigen achtergrond-runspace, zodat het venster niet bevriest.

        .DESCRIPTION
            Importeert de Spoor-module opnieuw in een NIEUWE runspace (dezelfde reden als
            Invoke-SpoorParallelCollection.ps1: een nieuwe runspace deelt de sessiestatus van
            de module niet) en voert $Action daar asynchroon uit (BeginInvoke). Een
            System.Collections.Concurrent.ConcurrentQueue verzamelt logregels die $Action zelf
            via de meegegeven Log-scriptblock-parameter kan schrijven; een DispatcherTimer op
            de UI-thread leegt die wachtrij elke 150 ms in het logvenster en controleert of de
            actie klaar is. Zo blijft al het WPF-werk (ook het aanpassen van TxtLog) in de
            hoofdthread: WPF-besturingselementen mogen enkel vanuit hun eigen thread aangeraakt
            worden, en de DispatcherTimer-tik draait altijd op diezelfde thread als waarop hij
            gestart werd.

            $Action krijgt ÉÉN extra, laatste argument: een scriptblock waarmee ze zelf een
            logregel kan enqueuen (bv. "& $Log 'Bezig met PC-01...'"). $Action mag zelf NOOIT om
            het kluiswachtwoord vragen (zie Request-SpoorGuiVaultUnlock hierboven, die VOOR deze
            functie aangeroepen wordt als nodig) en mag geen enkel WPF-besturingselement
            rechtstreeks aanraken.

        .PARAMETER Action
            De uit te voeren code. Laatste parameter is altijd de Log-scriptblock.

        .PARAMETER ArgumentList
            De argumenten voor $Action, VOOR de automatisch toegevoegde Log-scriptblock.

        .PARAMETER OnComplete
            Scriptblock, aangeroepen op de UI-thread met ($Resultaat, $Fout) zodra de actie
            klaar is (ook bij een fout: dan is $Resultaat $null en $Fout gezet).

        .PARAMETER BusyText
            Tekst in de statusbalk terwijl de actie loopt.
        #>
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Start enkel een achtergrondrunspace voor $Action; $Action zelf roept de systeemwijzigende functie aan en ondersteunt daar zelf ShouldProcess voor.')]
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'OnComplete', Justification = 'Wordt enkel gebruikt BINNEN de DispatcherTimer.Add_Tick-scriptblock hieronder; de analyse van deze regel kijkt niet in zulke geneste scriptblocks (zie ook Initialize-SpoorClient.ps1).')]
        param(
            [Parameter(Mandatory)]
            [scriptblock]
            $Action,

            [Parameter()]
            [object[]]
            $ArgumentList = @(),

            [Parameter()]
            [scriptblock]
            $OnComplete,

            [Parameter()]
            [string]
            $BusyText = 'Bezig...'
        )

        Set-SpoorGuiBusy -Busy $true -Text $BusyText

        $logWachtrij = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
        $manifestPad = (Get-Module -Name 'Spoor').Path

        $runspace = [runspacefactory]::CreateRunspace()
        $runspace.Open()
        $runspace.SessionStateProxy.SetVariable('SpoorGuiLogWachtrij', $logWachtrij)

        $ps = [powershell]::Create()
        $ps.Runspace = $runspace

        $wrapper = {
            param($ManifestPad, $UserAction, $UserArgs)
            Import-Module -Name $ManifestPad -Force -ErrorAction Stop
            $log = { param($Bericht) $SpoorGuiLogWachtrij.Enqueue("$Bericht") }.GetNewClosure()
            & $UserAction @UserArgs $log
        }
        [void]$ps.AddScript($wrapper).AddArgument($manifestPad).AddArgument($Action).AddArgument($ArgumentList)

        $script:SpoorGuiHuidigeActie = $ps
        $async = $ps.BeginInvoke()

        $timer = [System.Windows.Threading.DispatcherTimer]::new()
        $timer.Interval = [timespan]::FromMilliseconds(150)
        $timer.Add_Tick({
                $regel = $null
                while ($logWachtrij.TryDequeue([ref]$regel)) {
                    Write-SpoorGuiLog -Message $regel
                }

                if (-not $async.IsCompleted) {
                    return
                }

                $timer.Stop()
                $resultaat = $null
                $fout = $null
                try {
                    $resultaat = $ps.EndInvoke($async)
                    foreach ($foutRecord in @($ps.Streams.Error)) {
                        Write-SpoorGuiLog -Message "Fout: $($foutRecord.Exception.Message)" -Level 'Warning'
                    }
                } catch {
                    $fout = $_
                    Write-SpoorGuiLog -Message "Fout: $($_.Exception.Message)" -Level 'Warning'
                } finally {
                    $ps.Dispose()
                    $runspace.Close()
                    $runspace.Dispose()
                    $script:SpoorGuiHuidigeActie = $null
                    Set-SpoorGuiBusy -Busy $false
                }

                if ($OnComplete) {
                    & $OnComplete $resultaat $fout
                }
            }.GetNewClosure())
        $timer.Start()
    }

    $c.BtnCancelAction.Add_Click({
            if ($null -ne $script:SpoorGuiHuidigeActie) {
                Write-SpoorGuiLog -Message 'Actie wordt afgebroken...'
                $script:SpoorGuiHuidigeActie.Stop()
            }
        }.GetNewClosure())

    # ---------------------------------------------------------------- Pc-lijst
    function Update-SpoorGuiComputerList {
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Wijzigt enkel de GUI zelf (ItemsSource van een lijst in het geheugen), niets op het systeem.')]
        param()
        $items = @($script:SpoorGuiConfig.Computers | ForEach-Object { [PSCustomObject]@{ Name = $_.Name; IsChecked = $true } })
        $c.LstComputers.ItemsSource = $items
    }

    function Get-SpoorGuiSelectedComputerName {
        return @($c.LstComputers.ItemsSource | Where-Object IsChecked | ForEach-Object { $_.Name })
    }

    $c.BtnSelectAllComputers.Add_Click({
            foreach ($item in @($c.LstComputers.ItemsSource)) { $item.IsChecked = $true }
            $c.LstComputers.Items.Refresh()
        }.GetNewClosure())
    $c.BtnSelectNoComputers.Add_Click({
            foreach ($item in @($c.LstComputers.ItemsSource)) { $item.IsChecked = $false }
            $c.LstComputers.Items.Refresh()
        }.GetNewClosure())

    Update-SpoorGuiComputerList

    # ---------------------------------------------------------------- Configbestand wijzigen
    $c.BtnChangeConfig.Add_Click({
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
                $script:SpoorGuiConfig = Get-SpoorConfig -Path $dialoog.FileName
                $env:SPOOR_CONFIG = $script:SpoorGuiConfig.ConfigPath
                $c.TxtConfigPath.Text = $script:SpoorGuiConfig.ConfigPath
                Update-SpoorGuiComputerList
                Write-SpoorGuiLog -Message "Configuratie gewijzigd naar '$($script:SpoorGuiConfig.ConfigPath)'."
            } catch {
                Show-SpoorGuiMessage -Message "Dit configuratiebestand kon niet geladen worden: $($_.Exception.Message)" -Icon 'Error'
            }
        }.GetNewClosure())

    # ================================================================ 1. Status
    $c.BtnCheckAll.Add_Click({
            $computers = Get-SpoorGuiSelectedComputerName
            $c.DgPrerequisite.ItemsSource = $null
            $c.DgConnection.ItemsSource = $null
            Start-SpoorGuiAction -BusyText 'Vereisten en verbindingen worden gecontroleerd...' -ArgumentList @($script:SpoorGuiConfig.ConfigPath, $computers) -Action {
                param($ConfigPath, $Computers, $Log)
                & $Log 'Test-SpoorPrerequisite wordt uitgevoerd...'
                $prereq = @(Test-SpoorPrerequisite -ConfigPath $ConfigPath)
                $verbinding = @()
                if ($Computers.Count -gt 0) {
                    & $Log "Test-SpoorConnection wordt uitgevoerd voor: $($Computers -join ', ')"
                    $verbinding = @(Test-SpoorConnection -ConfigPath $ConfigPath -ComputerName $Computers)
                }
                [PSCustomObject]@{ Prerequisite = $prereq; Connection = $verbinding }
            } -OnComplete {
                param($Resultaat, $Fout)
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
            }.GetNewClosure()
        }.GetNewClosure())

    # ================================================================ 2. Netwerk
    function Get-SpoorGuiLocalInterface {
        # Zelfde uitsluiting als Get-SpoorClientIPv4Address/Group-SpoorAddressByLocalSubnet:
        # loopback en APIPA horen bij geen enkel echt netwerk.
        return @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                Where-Object { $_.IPAddress -ne '127.0.0.1' -and $_.IPAddress -notlike '169.254.*' })
    }

    function Update-SpoorGuiNetworkTab {
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Leest enkel netwerkinstellingen en vult de GUI, wijzigt niets op het systeem.')]
        param()
        $c.TxtManagementIp.Text = "$($script:SpoorGuiConfig.ManagementHost.IPAddress)"
        $lokaal = @(Get-SpoorGuiLocalInterface)
        $c.LstLocalAddresses.ItemsSource = @($lokaal | ForEach-Object { "$($_.IPAddress) (voorvoegsel /$($_.PrefixLength), $($_.InterfaceAlias))" })

        $lokaalAlleenAdressen = @($lokaal | ForEach-Object { $_.IPAddress })
        $isLokaal = Test-SpoorGuiManagementAddressLocal -ManagementIPAddress "$($script:SpoorGuiConfig.ManagementHost.IPAddress)" -LocalAddress $lokaalAlleenAdressen
        $c.TxtManagementWarning.Visibility = if ($isLokaal) { 'Collapsed' } else { 'Visible' }

        $registraties = [System.Collections.Generic.List[PSCustomObject]]::new()
        foreach ($naam in (Get-SpoorGuiSelectedComputerName)) {
            try {
                $commando = Get-SpoorEnvironmentCommand -Environment $script:SpoorGuiConfig.Environment -Operation 'GetClientRegistration'
                $registratie = & $commando -Config $script:SpoorGuiConfig -ComputerName $naam
                if ($null -ne $registratie) {
                    $registraties.Add([PSCustomObject]@{
                            ComputerName  = $naam
                            IPv4Addresses = (@($registratie.IPv4Addresses) -join ', ')
                            Port          = $registratie.Port
                        })
                }
            } catch {
                Write-SpoorGuiLog -Message "Registratie van $naam kon niet gelezen worden: $($_.Exception.Message)" -Level 'Warning'
            }
        }
        $c.DgClientRegistrations.ItemsSource = $registraties
        $c.TxtRegistrationsEmpty.Visibility = if ($registraties.Count -gt 0) { 'Collapsed' } else { 'Visible' }
    }

    Update-SpoorGuiNetworkTab
    $c.TabNetwerk.Add_GotFocus({ Update-SpoorGuiNetworkTab }.GetNewClosure())

    function Show-SpoorGuiTextInputDialog {
        <#
        .SYNOPSIS
            Kleine WPF-invoerdialoog: één label, één tekstveld, OK/Annuleren.
        #>
        param([string]$Title, [string]$Prompt, [string]$InitialValue = '')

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
        #>
        param([string]$Title, [string]$Label, [string]$Text)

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

    $c.BtnChangeManagementIp.Add_Click({
            $huidig = "$($script:SpoorGuiConfig.ManagementHost.IPAddress)"
            $nieuw = Show-SpoorGuiTextInputDialog -Title 'Beheer-IP wijzigen' -Prompt 'Nieuw IPv4-adres voor ManagementHost.IPAddress:' -InitialValue $huidig
            if ($null -eq $nieuw -or $nieuw -eq $huidig) {
                return
            }
            if (-not (Test-SpoorIPv4Address -Address $nieuw)) {
                Show-SpoorGuiMessage -Message "'$nieuw' is geen geldig IPv4-adres." -Icon 'Warning'
                return
            }
            try {
                $resultaat = Set-SpoorGuiManagementAddress -ConfigPath $script:SpoorGuiConfig.ConfigPath -IPAddress $nieuw -Confirm:$false
                Write-SpoorGuiLog -Message "ManagementHost.IPAddress gewijzigd naar $nieuw (back-up: $($resultaat.BackupPath))."
                $controle = Test-SpoorConfig -Path $script:SpoorGuiConfig.ConfigPath
                if (-not $controle.IsValid) {
                    Show-SpoorGuiMessage -Message "De configuratie is na de wijziging ongeldig:`n$($controle.Errors -join "`n")" -Icon 'Error'
                }
                $script:SpoorGuiConfig = Get-SpoorConfig -Path $script:SpoorGuiConfig.ConfigPath
                Update-SpoorGuiNetworkTab
                Show-SpoorGuiMessage -Message "Beheer-IP gewijzigd naar $nieuw. Een doel-pc waarvan het EIGEN IP-adres gewijzigd is, moet opnieuw onboarden (zie 'Pc opnieuw onboarden...') - certificaat en registratie gelden enkel voor het oude adres."
            } catch {
                Show-SpoorGuiMessage -Message "De wijziging is mislukt: $($_.Exception.Message)" -Icon 'Error'
            }
        }.GetNewClosure())

    $c.BtnReOnboard.Add_Click({
            $computers = Get-SpoorGuiSelectedComputerName
            if ($computers.Count -ne 1) {
                Show-SpoorGuiMessage -Message 'Vink EXACT één pc aan bovenaan om opnieuw te onboarden.' -Icon 'Warning'
                return
            }
            $pcNaam = $computers[0]

            # Stap 1: clientpakket
            $mapDialoog = [System.Windows.Forms.FolderBrowserDialog]::new()
            $mapDialoog.Description = "Stap 1/4: kies een map voor het clientpakket van $pcNaam (bv. een USB-stick)."
            if ($mapDialoog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) {
                return
            }
            try {
                New-SpoorClientPackage -ConfigPath $script:SpoorGuiConfig.ConfigPath -Destination $mapDialoog.SelectedPath -Force -Confirm:$false
                Write-SpoorGuiLog -Message "Clientpakket aangemaakt in '$($mapDialoog.SelectedPath)\SpoorClient'."
            } catch {
                Show-SpoorGuiMessage -Message "Het clientpakket kon niet aangemaakt worden: $($_.Exception.Message)" -Icon 'Error'
                return
            }

            # Stap 2: de exacte opdracht, met de echte lokale prefixlengte van de kaart die het
            # beheer-IP draagt (zie Group-SpoorAddressByLocalSubnet: GEEN vaste /24-aanname).
            $beheerIp = "$($script:SpoorGuiConfig.ManagementHost.IPAddress)"
            $lokaal = @(Get-SpoorGuiLocalInterface | Where-Object { $_.IPAddress -eq $beheerIp })
            if ($lokaal.Count -eq 0) {
                Show-SpoorGuiMessage -Message "Het beheer-IP ($beheerIp) staat op geen enkele lokale netwerkkaart; het subnet kan niet afgeleid worden. Werk eerst het beheer-IP bij." -Icon 'Warning'
                return
            }
            $subnet = Get-SpoorGuiSubnetFromAddress -IPAddress $beheerIp -PrefixLength ([int]$lokaal[0].PrefixLength)
            $opdracht = "& <station>:\SpoorClient\Initialize-SpoorClient.ps1 -ResetPassword -ManagementSubnet $subnet"
            Show-SpoorGuiCopyableTextDialog -Title 'Stap 2/4: opdracht voor de doel-pc' `
                -Label "Voer dit uit OP $pcNaam ZELF, als administrator, nadat het clientpakket naar die pc gekopieerd is (vervang <station> door de juiste schijfletter):" `
                -Text $opdracht

            if (-not (Confirm-SpoorGuiAction -Message "Is de opdracht hierboven op $pcNaam zelf al uitgevoerd? Ga verder om de registratie op deze beheer-pc te vernieuwen." -ComputerName @($pcNaam))) {
                return
            }

            # Stap 3: registratie vernieuwen
            $registratiePadDialoog = [System.Windows.Forms.FolderBrowserDialog]::new()
            $registratiePadDialoog.Description = "Stap 3/4: kies de map met de Registrations-submap van $pcNaam."
            if ($registratiePadDialoog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) {
                return
            }
            if (-not (Request-SpoorGuiVaultUnlock)) {
                return
            }
            Start-SpoorGuiAction -BusyText "$pcNaam opnieuw registreren..." -ArgumentList @($script:SpoorGuiConfig.ConfigPath, $pcNaam, $registratiePadDialoog.SelectedPath) -Action {
                param($ConfigPath, $PcNaam, $RegistrationPath, $Log)
                $commando = Get-SpoorEnvironmentCommand -Environment (Get-SpoorConfig -Path $ConfigPath).Environment -Operation 'Unregister'
                & $commando -Config (Get-SpoorConfig -Path $ConfigPath) -ComputerName $PcNaam -Confirm:$false -ErrorAction SilentlyContinue | Out-Null
                & $Log "Oude registratie van $PcNaam verwijderd (indien aanwezig)."
                Register-SpoorClient -ConfigPath $ConfigPath -RegistrationPath $RegistrationPath -ComputerName $PcNaam -Confirm:$false
            } -OnComplete {
                param($Resultaat, $Fout)
                # $Resultaat hoort bij het vaste OnComplete-contract van Start-SpoorGuiAction; deze
                # afhandelaar heeft enkel $Fout nodig.
                [void]$Resultaat
                if ($Fout) {
                    Show-SpoorGuiMessage -Message "Opnieuw registreren is mislukt: $($Fout.Exception.Message)" -Icon 'Error'
                    return
                }
                Write-SpoorGuiLog -Message "$pcNaam opnieuw geregistreerd."

                # Stap 4: verbindingstest
                Start-SpoorGuiAction -BusyText "Verbinding met $pcNaam testen..." -ArgumentList @($script:SpoorGuiConfig.ConfigPath, $pcNaam) -Action {
                    param($ConfigPath, $PcNaam, $Log)
                    & $Log "Stap 4/4: Test-SpoorConnection voor $PcNaam..."
                    Test-SpoorConnection -ConfigPath $ConfigPath -ComputerName $PcNaam
                } -OnComplete {
                    param($TestResultaat, $TestFout)
                    if ($TestFout) {
                        Show-SpoorGuiMessage -Message "De verbindingstest is mislukt: $($TestFout.Exception.Message)" -Icon 'Error'
                        return
                    }
                    $rij = @($TestResultaat | ConvertTo-SpoorGuiConnectionRow)[0]
                    Show-SpoorGuiMessage -Message "Heronboarding van $pcNaam voltooid. Status: $($rij.Status). $($TestResultaat.Message)"
                    Update-SpoorGuiNetworkTab
                }.GetNewClosure()
            }.GetNewClosure()
        }.GetNewClosure())

    # ================================================================ 3. Logging
    $c.BtnRefreshLogging.Add_Click({
            $computers = Get-SpoorGuiSelectedComputerName
            if ($computers.Count -eq 0) {
                Show-SpoorGuiMessage -Message 'Vink minstens één pc aan.' -Icon 'Warning'
                return
            }
            if (-not (Request-SpoorGuiVaultUnlock)) { return }
            Start-SpoorGuiAction -BusyText 'Loggingstatus wordt opgehaald...' -ArgumentList @($script:SpoorGuiConfig.ConfigPath, $computers) -Action {
                param($ConfigPath, $Computers, $Log)
                & $Log "Get-SpoorLoggingStatus voor: $($Computers -join ', ')"
                Get-SpoorLoggingStatus -ConfigPath $ConfigPath -ComputerName $Computers
            } -OnComplete {
                param($Resultaat, $Fout)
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
            }.GetNewClosure()
        }.GetNewClosure())

    $c.BtnEnableLogging.Add_Click({
            $computers = Get-SpoorGuiSelectedComputerName
            if ($computers.Count -eq 0) { Show-SpoorGuiMessage -Message 'Vink minstens één pc aan.' -Icon 'Warning'; return }
            if (-not (Request-SpoorGuiVaultUnlock)) { return }
            Start-SpoorGuiAction -BusyText 'Logging wordt aangezet...' -ArgumentList @($script:SpoorGuiConfig.ConfigPath, $computers) -Action {
                param($ConfigPath, $Computers, $Log)
                & $Log "Enable-SpoorLogging voor: $($Computers -join ', ')"
                Enable-SpoorLogging -ConfigPath $ConfigPath -ComputerName $Computers -Confirm:$false
            } -OnComplete {
                param($Resultaat, $Fout)
                # $Resultaat hoort bij het vaste OnComplete-contract van Start-SpoorGuiAction; deze
                # afhandelaar heeft enkel $Fout nodig.
                [void]$Resultaat
                if ($Fout) { Show-SpoorGuiMessage -Message "Mislukt: $($Fout.Exception.Message)" -Icon 'Error'; return }
                Write-SpoorGuiLog -Message 'Logging aangezet.'
                $c.BtnRefreshLogging.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Button]::ClickEvent))
            }.GetNewClosure()
        }.GetNewClosure())

    $c.BtnDisableLogging.Add_Click({
            $computers = Get-SpoorGuiSelectedComputerName
            if ($computers.Count -eq 0) { Show-SpoorGuiMessage -Message 'Vink minstens één pc aan.' -Icon 'Warning'; return }
            if (-not (Request-SpoorGuiVaultUnlock)) { return }
            if (-not (Confirm-SpoorGuiAction -Message 'De audit-/logboekinstellingen worden teruggezet naar de oorspronkelijke waarde.' -ComputerName $computers)) { return }
            Start-SpoorGuiAction -BusyText 'Logging wordt teruggedraaid...' -ArgumentList @($script:SpoorGuiConfig.ConfigPath, $computers) -Action {
                param($ConfigPath, $Computers, $Log)
                & $Log "Disable-SpoorLogging voor: $($Computers -join ', ')"
                Disable-SpoorLogging -ConfigPath $ConfigPath -ComputerName $Computers -Confirm:$false
            } -OnComplete {
                param($Resultaat, $Fout)
                # $Resultaat hoort bij het vaste OnComplete-contract van Start-SpoorGuiAction; deze
                # afhandelaar heeft enkel $Fout nodig.
                [void]$Resultaat
                if ($Fout) { Show-SpoorGuiMessage -Message "Mislukt: $($Fout.Exception.Message)" -Icon 'Error'; return }
                Write-SpoorGuiLog -Message 'Logging teruggedraaid.'
                $c.BtnRefreshLogging.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Button]::ClickEvent))
            }.GetNewClosure()
        }.GetNewClosure())

    # ================================================================ 4. Baseline
    function Update-SpoorGuiBaselineTab {
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Leest enkel bestaande baselinebestanden en vult de GUI, wijzigt niets op het systeem.')]
        param()
        $computers = Get-SpoorGuiSelectedComputerName
        $rijen = [System.Collections.Generic.List[PSCustomObject]]::new()
        foreach ($naam in $computers) {
            $pad = Join-Path -Path (Join-Path -Path $script:SpoorGuiConfig.Output.Path -ChildPath 'Baselines') -ChildPath "$naam.json"
            if (Test-Path -LiteralPath $pad -PathType Leaf) {
                try {
                    $json = Get-Content -LiteralPath $pad -Raw | ConvertFrom-Json
                    $rijen.Add([PSCustomObject]@{ ComputerName = $json.ComputerName; CreatedAtUtc = $json.CreatedAtUtc; RunId = $json.RunId; ManifestSha256 = $json.ManifestSha256 })
                } catch {
                    Write-SpoorGuiLog -Message "Baseline van $naam kon niet gelezen worden: $($_.Exception.Message)" -Level 'Warning'
                }
            }
        }
        $c.DgBaseline.ItemsSource = $rijen
        $c.TxtBaselineEmpty.Visibility = if ($rijen.Count -gt 0) { 'Collapsed' } else { 'Visible' }
    }

    $c.BtnRefreshBaseline.Add_Click({ Update-SpoorGuiBaselineTab }.GetNewClosure())
    $c.TabBaseline.Add_GotFocus({ Update-SpoorGuiBaselineTab }.GetNewClosure())

    $c.BtnTakeBaseline.Add_Click({
            $computers = Get-SpoorGuiSelectedComputerName
            if ($computers.Count -eq 0) { Show-SpoorGuiMessage -Message 'Vink minstens één pc aan.' -Icon 'Warning'; return }
            if (-not (Confirm-SpoorGuiAction -Message 'Een nieuwe baseline vervangt een bestaande baseline van deze pc(s) (na bevestiging per pc als die al bestaat).' -ComputerName $computers)) { return }
            if (-not (Request-SpoorGuiVaultUnlock)) { return }
            Start-SpoorGuiAction -BusyText 'Baseline wordt genomen (dit kan enkele minuten duren)...' -ArgumentList @($script:SpoorGuiConfig.ConfigPath, $computers) -Action {
                param($ConfigPath, $Computers, $Log)
                & $Log "New-SpoorBaseline voor: $($Computers -join ', ')"
                New-SpoorBaseline -ConfigPath $ConfigPath -ComputerName $Computers -Confirm:$false
            } -OnComplete {
                param($Resultaat, $Fout)
                # $Resultaat hoort bij het vaste OnComplete-contract van Start-SpoorGuiAction; deze
                # afhandelaar heeft enkel $Fout nodig.
                [void]$Resultaat
                if ($Fout) { Show-SpoorGuiMessage -Message "Mislukt: $($Fout.Exception.Message)" -Icon 'Error'; return }
                Write-SpoorGuiLog -Message 'Baseline genomen.'
                Update-SpoorGuiBaselineTab
            }.GetNewClosure()
        }.GetNewClosure())

    # ================================================================ 5. Verzamelen
    function Update-SpoorGuiCollectorList {
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Wijzigt enkel de GUI zelf (ItemsSource van een lijst in het geheugen), niets op het systeem.')]
        param()
        $items = @(@($script:SpoorGuiConfig.Collectors.Enabled) | ForEach-Object { [PSCustomObject]@{ Name = $_; IsChecked = $true } })
        $c.LstCollectors.ItemsSource = $items
    }
    Update-SpoorGuiCollectorList

    $c.BtnStartCollection.Add_Click({
            $computers = Get-SpoorGuiSelectedComputerName
            $collectors = @($c.LstCollectors.ItemsSource | Where-Object IsChecked | ForEach-Object { $_.Name })
            if ($computers.Count -eq 0) { Show-SpoorGuiMessage -Message 'Vink minstens één pc aan.' -Icon 'Warning'; return }
            if ($collectors.Count -eq 0) { Show-SpoorGuiMessage -Message 'Vink minstens één collector aan.' -Icon 'Warning'; return }
            if (-not (Request-SpoorGuiVaultUnlock)) { return }
            $c.DgCollectionProgress.ItemsSource = $null
            $noVt = [bool]$c.ChkNoVirusTotal.IsChecked
            $noBaseline = [bool]$c.ChkNoBaselineCompare.IsChecked
            Start-SpoorGuiAction -BusyText 'Sporen worden verzameld (dit kan enkele minuten duren)...' `
                -ArgumentList @($script:SpoorGuiConfig.ConfigPath, $computers, $collectors, $noVt, $noBaseline) -Action {
                param($ConfigPath, $Computers, $Collectors, $NoVt, $NoBaseline, $Log)
                & $Log "Invoke-SpoorCollection voor: $($Computers -join ', ') met $($Collectors -join ', ')"
                Invoke-SpoorCollection -ConfigPath $ConfigPath -ComputerName $Computers -Collector $Collectors -NoVirusTotal:$NoVt -NoBaselineCompare:$NoBaseline
            } -OnComplete {
                param($Resultaat, $Fout)
                if ($Fout) { Show-SpoorGuiMessage -Message "Verzamelen is mislukt: $($Fout.Exception.Message)" -Icon 'Error'; return }
                $rijen = @($Resultaat.Results | ForEach-Object {
                        $weergave = ConvertTo-SpoorGuiStatusDisplay -Status "$($_.Status)"
                        [PSCustomObject]@{ ComputerName = $_.ComputerName; Status = $_.Status; Color = $weergave.Color; Collector = $_.Collector; DurationMs = $_.DurationMs; Message = $_.Message }
                    })
                $c.DgCollectionProgress.ItemsSource = $rijen
                $c.TxtCollectionEmpty.Visibility = if ($rijen.Count -gt 0) { 'Collapsed' } else { 'Visible' }
                Write-SpoorGuiLog -Message "Verzamelen klaar. Run: $($Resultaat.Path)"
                Update-SpoorGuiRunList
            }.GetNewClosure()
        }.GetNewClosure())

    # ================================================================ 6. Bevindingen
    function Update-SpoorGuiRunList {
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Leest enkel bestaande run-mappen en vult de GUI, wijzigt niets op het systeem.')]
        param()
        $collectionsPad = Join-Path -Path $script:SpoorGuiConfig.Output.Path -ChildPath 'Collections'
        $runs = @()
        if (Test-Path -LiteralPath $collectionsPad -PathType Container) {
            # De mapnaam zelf begint met yyyyMMdd-HHmmss: aflopend op naam sorteren is dus al
            # nieuwste-eerst, zonder elke collection.json te moeten openen.
            $runs = @(Get-ChildItem -LiteralPath $collectionsPad -Directory | Sort-Object -Property Name -Descending | ForEach-Object { $_.Name })
        }
        $c.LstRuns.ItemsSource = $runs
        $c.TxtRunsEmpty.Visibility = if ($runs.Count -gt 0) { 'Collapsed' } else { 'Visible' }
    }

    function Update-SpoorGuiFindingList {
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Leest enkel bestaande analyseresultaten en vult de GUI, wijzigt niets op het systeem.')]
        param([string]$RunName)

        $script:SpoorGuiGekozenRun = $null
        $c.DgFindings.ItemsSource = $null
        $c.TxtFindingDetail.Text = 'Kies een bevinding hierboven om de aanbevelingen te zien.'
        if (-not $RunName) {
            $c.TxtFindingsEmpty.Visibility = 'Visible'
            return
        }

        $runPad = Join-Path -Path (Join-Path -Path $script:SpoorGuiConfig.Output.Path -ChildPath 'Collections') -ChildPath $RunName
        $script:SpoorGuiGekozenRun = $runPad
        $bevindingen = [System.Collections.Generic.List[PSCustomObject]]::new()
        foreach ($pcMap in (Get-ChildItem -LiteralPath $runPad -Directory -ErrorAction SilentlyContinue)) {
            $analysePad = Join-Path -Path $pcMap.FullName -ChildPath 'analysis.json'
            if (Test-Path -LiteralPath $analysePad -PathType Leaf) {
                try {
                    $analyse = Get-Content -LiteralPath $analysePad -Raw | ConvertFrom-Json
                    foreach ($bevinding in @($analyse.Findings)) {
                        $bevindingen.Add($bevinding)
                    }
                } catch {
                    Write-SpoorGuiLog -Message "analysis.json van $($pcMap.Name) kon niet gelezen worden: $($_.Exception.Message)" -Level 'Warning'
                }
            }
        }
        $rijen = @($bevindingen | ConvertTo-SpoorGuiFindingRow)
        $c.DgFindings.ItemsSource = $rijen
        $c.TxtFindingsEmpty.Visibility = if ($rijen.Count -gt 0) { 'Collapsed' } else { 'Visible' }
    }

    $c.BtnRefreshRuns.Add_Click({ Update-SpoorGuiRunList }.GetNewClosure())
    $c.TabBevindingen.Add_GotFocus({ Update-SpoorGuiRunList }.GetNewClosure())
    $c.LstRuns.Add_SelectionChanged({ Update-SpoorGuiFindingList -RunName ([string]$c.LstRuns.SelectedItem) }.GetNewClosure())
    $c.DgFindings.Add_SelectionChanged({
            $gekozen = $c.DgFindings.SelectedItem
            if ($null -eq $gekozen) {
                $c.TxtFindingDetail.Text = 'Kies een bevinding hierboven om de aanbevelingen te zien.'
                return
            }
            $aanbevelingen = @($gekozen.Recommendations)
            $c.TxtFindingDetail.Text = if ($aanbevelingen.Count -gt 0) { ($aanbevelingen -join "`r`n`r`n") } else { 'Geen aanbevelingen voor deze bevinding.' }
        }.GetNewClosure())

    $c.BtnOpenReport.Add_Click({
            if (-not $script:SpoorGuiGekozenRun) { Show-SpoorGuiMessage -Message 'Kies eerst een run.' -Icon 'Warning'; return }
            $rapportPad = Join-Path -Path $script:SpoorGuiGekozenRun -ChildPath 'report.html'
            if (-not (Test-Path -LiteralPath $rapportPad -PathType Leaf)) {
                Show-SpoorGuiMessage -Message "Geen report.html gevonden in deze run." -Icon 'Warning'
                return
            }
            Start-Process -FilePath $rapportPad
        }.GetNewClosure())

    $c.BtnOpenRunFolder.Add_Click({
            if (-not $script:SpoorGuiGekozenRun) { Show-SpoorGuiMessage -Message 'Kies eerst een run.' -Icon 'Warning'; return }
            Start-Process -FilePath $script:SpoorGuiGekozenRun
        }.GetNewClosure())

    $c.BtnCheckEvidence.Add_Click({
            if (-not $script:SpoorGuiGekozenRun) { Show-SpoorGuiMessage -Message 'Kies eerst een run.' -Icon 'Warning'; return }
            Start-SpoorGuiAction -BusyText 'Bewijspakket wordt gecontroleerd...' -ArgumentList @($script:SpoorGuiGekozenRun) -Action {
                param($RunPath, $Log)
                & $Log "Test-SpoorEvidencePackage voor '$RunPath'..."
                Test-SpoorEvidencePackage -Path $RunPath
            } -OnComplete {
                param($Resultaat, $Fout)
                if ($Fout) { Show-SpoorGuiMessage -Message "Mislukt: $($Fout.Exception.Message)" -Icon 'Error'; return }
                $label = if ($Resultaat.IsIntact) { 'INTACT' } else { 'GEWIJZIGD' }
                $icoon = if ($Resultaat.IsIntact) { 'Information' } else { 'Error' }
                Show-SpoorGuiMessage -Message "Bewijspakket: $label`n`n$($Resultaat.Summary)" -Icon $icoon
                Write-SpoorGuiLog -Message "Bewijspakket van '$($script:SpoorGuiGekozenRun)': $label"
            }.GetNewClosure()
        }.GetNewClosure())

    # ================================================================ 7. Quarantaine
    function Update-SpoorGuiContainment {
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Start enkel een achtergrondactie die de status OPVRAAGT; die actie zelf wijzigt niets op het systeem.')]
        param()
        $computers = Get-SpoorGuiSelectedComputerName
        if ($computers.Count -eq 0) { return }
        if (-not (Request-SpoorGuiVaultUnlock)) { return }
        Start-SpoorGuiAction -BusyText 'Quarantainestatus wordt opgehaald...' -ArgumentList @($script:SpoorGuiConfig.ConfigPath, $computers) -Action {
            param($ConfigPath, $Computers, $Log)
            & $Log "Get-SpoorContainmentStatus voor: $($Computers -join ', ')"
            Get-SpoorContainmentStatus -ConfigPath $ConfigPath -ComputerName $Computers
        } -OnComplete {
            param($Resultaat, $Fout)
            if ($Fout) { Show-SpoorGuiMessage -Message "Mislukt: $($Fout.Exception.Message)" -Icon 'Error'; return }
            $rijen = @($Resultaat | ForEach-Object {
                    $weergave = ConvertTo-SpoorGuiStatusDisplay -Status "$($_.Status)"
                    [PSCustomObject]@{
                        ComputerName = $_.ComputerName; Status = $_.Status; Color = $weergave.Color
                        IsIsolated   = $_.IsIsolated; IsolatedAtUtc = $_.IsolatedAtUtc; IsolatedBy = $_.IsolatedBy; Message = $_.Message
                    }
                })
            $c.DgContainment.ItemsSource = $rijen
            $c.TxtContainmentEmpty.Visibility = if ($rijen.Count -gt 0) { 'Collapsed' } else { 'Visible' }
            Write-SpoorGuiLog -Message 'Quarantainestatus opgehaald.'
        }.GetNewClosure()
    }
    $c.BtnRefreshContainment.Add_Click({ Update-SpoorGuiContainment }.GetNewClosure())
    $c.TabQuarantaine.Add_GotFocus({ Update-SpoorGuiContainment }.GetNewClosure())

    $c.BtnIsolate.Add_Click({
            $computers = Get-SpoorGuiSelectedComputerName
            if ($computers.Count -eq 0) { Show-SpoorGuiMessage -Message 'Vink minstens één pc aan.' -Icon 'Warning'; return }
            if (-not (Test-SpoorGuiRequiredText -Value $c.TxtIsolateReason.Text)) {
                Show-SpoorGuiMessage -Message 'Geef een reden op voor de isolatie.' -Icon 'Warning'
                return
            }
            if (-not (Confirm-SpoorGuiAction -Message 'Dit schakelt het netwerk van de pc vrijwel volledig uit (enkel de beheer-pc blijft bereikbaar).' -ComputerName $computers)) { return }
            if (-not (Request-SpoorGuiVaultUnlock)) { return }
            $reden = $c.TxtIsolateReason.Text
            Start-SpoorGuiAction -BusyText 'Pc(s) worden geïsoleerd...' -ArgumentList @($script:SpoorGuiConfig.ConfigPath, $computers, $reden) -Action {
                param($ConfigPath, $Computers, $Reden, $Log)
                & $Log "Invoke-SpoorContainment -Isolate voor: $($Computers -join ', ')"
                Invoke-SpoorContainment -ConfigPath $ConfigPath -ComputerName $Computers -Isolate -Reason $Reden -Confirm:$false
            } -OnComplete {
                param($Resultaat, $Fout)
                # $Resultaat hoort bij het vaste OnComplete-contract van Start-SpoorGuiAction; deze
                # afhandelaar heeft enkel $Fout nodig.
                [void]$Resultaat
                if ($Fout) { Show-SpoorGuiMessage -Message "Isoleren is mislukt: $($Fout.Exception.Message)" -Icon 'Error'; return }
                Write-SpoorGuiLog -Message 'Isolatie-opdracht verwerkt.'
                $c.TxtIsolateReason.Text = ''
                Update-SpoorGuiContainment
            }.GetNewClosure()
        }.GetNewClosure())

    $c.BtnLiftContainment.Add_Click({
            $computers = Get-SpoorGuiSelectedComputerName
            if ($computers.Count -eq 0) { Show-SpoorGuiMessage -Message 'Vink minstens één pc aan.' -Icon 'Warning'; return }
            if (-not (Confirm-SpoorGuiAction -Message 'De isolatie wordt opgeheven: de pc krijgt weer normale netwerktoegang.' -ComputerName $computers)) { return }
            if (-not (Request-SpoorGuiVaultUnlock)) { return }
            Start-SpoorGuiAction -BusyText 'Isolatie wordt opgeheven...' -ArgumentList @($script:SpoorGuiConfig.ConfigPath, $computers) -Action {
                param($ConfigPath, $Computers, $Log)
                & $Log "Undo-SpoorContainment voor: $($Computers -join ', ')"
                Undo-SpoorContainment -ConfigPath $ConfigPath -ComputerName $Computers -Confirm:$false
            } -OnComplete {
                param($Resultaat, $Fout)
                # $Resultaat hoort bij het vaste OnComplete-contract van Start-SpoorGuiAction; deze
                # afhandelaar heeft enkel $Fout nodig.
                [void]$Resultaat
                if ($Fout) { Show-SpoorGuiMessage -Message "Opheffen is mislukt: $($Fout.Exception.Message)" -Icon 'Error'; return }
                Write-SpoorGuiLog -Message 'Isolatie opgeheven.'
                Update-SpoorGuiContainment
            }.GetNewClosure()
        }.GetNewClosure())

    # ================================================================ 8. Beheer
    $c.BtnSetVirusTotalKey.Add_Click({
            if ($c.PwdVirusTotalKey.SecurePassword.Length -eq 0) {
                Show-SpoorGuiMessage -Message 'Geef een VirusTotal-sleutel op.' -Icon 'Warning'
                return
            }
            $naamVar = "$($script:SpoorGuiConfig.VirusTotal.ApiKeyEnvVar)"
            if (-not $naamVar) { $naamVar = 'SPOOR_VT_APIKEY' }
            $bstr = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($c.PwdVirusTotalKey.SecurePassword)
            try {
                [System.Environment]::SetEnvironmentVariable($naamVar, [System.Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr), [System.EnvironmentVariableTarget]::Process)
            } finally {
                [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
            }
            $c.PwdVirusTotalKey.Clear()
            # NOOIT de sleutel zelf loggen - enkel DAT ze gezet is.
            Write-SpoorGuiLog -Message "VirusTotal-sleutel ingesteld voor $naamVar (enkel voor dit proces, niet bewaard op schijf)."
        }.GetNewClosure())

    $c.BtnClearVirusTotalKey.Add_Click({
            $naamVar = "$($script:SpoorGuiConfig.VirusTotal.ApiKeyEnvVar)"
            if (-not $naamVar) { $naamVar = 'SPOOR_VT_APIKEY' }
            [System.Environment]::SetEnvironmentVariable($naamVar, $null, [System.EnvironmentVariableTarget]::Process)
            $c.PwdVirusTotalKey.Clear()
            Write-SpoorGuiLog -Message "VirusTotal-sleutel gewist voor $naamVar."
        }.GetNewClosure())

    $c.BtnBrowsePackageDestination.Add_Click({
            $mapDialoog = [System.Windows.Forms.FolderBrowserDialog]::new()
            $mapDialoog.Description = 'Kies een map voor het clientpakket (bv. een USB-stick).'
            if ($mapDialoog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
                $c.TxtPackageDestination.Text = $mapDialoog.SelectedPath
            }
        }.GetNewClosure())

    $c.BtnCreateClientPackage.Add_Click({
            if (-not (Test-SpoorGuiRequiredText -Value $c.TxtPackageDestination.Text)) {
                Show-SpoorGuiMessage -Message 'Kies eerst een doelmap.' -Icon 'Warning'
                return
            }
            $doel = $c.TxtPackageDestination.Text
            Start-SpoorGuiAction -BusyText 'Clientpakket wordt gemaakt...' -ArgumentList @($script:SpoorGuiConfig.ConfigPath, $doel) -Action {
                param($ConfigPath, $Destination, $Log)
                & $Log "New-SpoorClientPackage naar '$Destination'..."
                New-SpoorClientPackage -ConfigPath $ConfigPath -Destination $Destination -Force -Confirm:$false
            } -OnComplete {
                param($Resultaat, $Fout)
                # $Resultaat hoort bij het vaste OnComplete-contract van Start-SpoorGuiAction; deze
                # afhandelaar heeft enkel $Fout nodig.
                [void]$Resultaat
                if ($Fout) { Show-SpoorGuiMessage -Message "Mislukt: $($Fout.Exception.Message)" -Icon 'Error'; return }
                Write-SpoorGuiLog -Message "Clientpakket aangemaakt in '$doel\SpoorClient'."
                Show-SpoorGuiMessage -Message "Clientpakket aangemaakt in '$doel\SpoorClient'."
            }.GetNewClosure()
        }.GetNewClosure())

    $c.BtnBrowseRegistrationPath.Add_Click({
            $mapDialoog = [System.Windows.Forms.FolderBrowserDialog]::new()
            $mapDialoog.Description = 'Kies de map met de Registrations-submap van het clientpakket.'
            if ($mapDialoog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
                $c.TxtRegistrationPath.Text = $mapDialoog.SelectedPath
            }
        }.GetNewClosure())

    $c.BtnRegisterClient.Add_Click({
            $computers = Get-SpoorGuiSelectedComputerName
            if ($computers.Count -eq 0) { Show-SpoorGuiMessage -Message 'Vink minstens één pc aan.' -Icon 'Warning'; return }
            if (-not (Test-SpoorGuiRequiredText -Value $c.TxtRegistrationPath.Text)) {
                Show-SpoorGuiMessage -Message 'Kies eerst de map met de Registrations-submap.' -Icon 'Warning'
                return
            }
            if (-not (Request-SpoorGuiVaultUnlock)) { return }
            $registratiePad = $c.TxtRegistrationPath.Text
            Start-SpoorGuiAction -BusyText 'Pc(s) worden geregistreerd...' -ArgumentList @($script:SpoorGuiConfig.ConfigPath, $registratiePad, $computers) -Action {
                param($ConfigPath, $RegistrationPath, $Computers, $Log)
                & $Log "Register-SpoorClient voor: $($Computers -join ', ')"
                Register-SpoorClient -ConfigPath $ConfigPath -RegistrationPath $RegistrationPath -ComputerName $Computers -Confirm:$false
            } -OnComplete {
                param($Resultaat, $Fout)
                # $Resultaat hoort bij het vaste OnComplete-contract van Start-SpoorGuiAction; deze
                # afhandelaar heeft enkel $Fout nodig.
                [void]$Resultaat
                if ($Fout) { Show-SpoorGuiMessage -Message "Mislukt: $($Fout.Exception.Message)" -Icon 'Error'; return }
                Write-SpoorGuiLog -Message 'Registratie verwerkt.'
                $script:SpoorGuiConfig = Get-SpoorConfig -Path $script:SpoorGuiConfig.ConfigPath
                Update-SpoorGuiComputerList
            }.GetNewClosure()
        }.GetNewClosure())

    $c.BtnUnregisterClient.Add_Click({
            $computers = Get-SpoorGuiSelectedComputerName
            if ($computers.Count -eq 0) { Show-SpoorGuiMessage -Message 'Vink minstens één pc aan.' -Icon 'Warning'; return }
            if (-not (Confirm-SpoorGuiAction -Message 'De registratie wordt verwijderd op de BEHEER-pc (credential, vertrouwd certificaat). Voer Uninstall-SpoorClient.ps1 apart uit OP de doel-pc zelf om die kant ook terug te draaien.' -ComputerName $computers)) { return }
            Start-SpoorGuiAction -BusyText 'Registratie wordt verwijderd...' -ArgumentList @($script:SpoorGuiConfig.ConfigPath, $computers) -Action {
                param($ConfigPath, $Computers, $Log)
                foreach ($naam in $Computers) {
                    & $Log "Unregister-SpoorClient voor $naam..."
                    Unregister-SpoorClient -ConfigPath $ConfigPath -ComputerName $naam -Confirm:$false
                }
            } -OnComplete {
                param($Resultaat, $Fout)
                # $Resultaat hoort bij het vaste OnComplete-contract van Start-SpoorGuiAction; deze
                # afhandelaar heeft enkel $Fout nodig.
                [void]$Resultaat
                if ($Fout) { Show-SpoorGuiMessage -Message "Mislukt: $($Fout.Exception.Message)" -Icon 'Error'; return }
                Write-SpoorGuiLog -Message 'Registratie(s) verwijderd.'
            }.GetNewClosure()
        }.GetNewClosure())

    $c.BtnRunTests.Add_Click({
            $scriptsPad = Join-Path -Path (Split-Path -Path (Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent) -Parent) -ChildPath 'scripts\Invoke-SpoorTests.ps1'
            if (-not (Test-Path -LiteralPath $scriptsPad -PathType Leaf)) {
                Show-SpoorGuiMessage -Message "scripts\Invoke-SpoorTests.ps1 niet gevonden (naast de module verwacht)." -Icon 'Warning'
                return
            }
            $extraArgumenten = @()
            if ($c.ChkTestsIncludeIntegration.IsChecked) { $extraArgumenten += '-IncludeIntegration' }

            Set-SpoorGuiBusy -Busy $true -Text 'Testsuite draait in een apart proces...'
            Write-SpoorGuiLog -Message "Testsuite gestart: pwsh -NoProfile -File `"$scriptsPad`" $($extraArgumenten -join ' ')"

            # EIGEN proces (niet de achtergrond-runspace van Start-SpoorGuiAction): de testsuite
            # importeert de module zelf al en moet volledig onafhankelijk van DEZE sessie draaien.
            # Uitvoer gaat naar een logbestand (in plaats van live mee te lezen): dat houdt dit
            # stuk eenvoudig, en de volledige uitvoer verschijnt alsnog in het logvenster zodra
            # het proces klaar is.
            $uitvoerPad = Join-Path -Path $env:TEMP -ChildPath "spoor-gui-tests-$([guid]::NewGuid()).log"
            $proces = Start-Process -FilePath 'pwsh.exe' -ArgumentList (@('-NoProfile', '-File', "`"$scriptsPad`"") + $extraArgumenten) `
                -NoNewWindow -PassThru -RedirectStandardOutput $uitvoerPad

            $timer = [System.Windows.Threading.DispatcherTimer]::new()
            $timer.Interval = [timespan]::FromMilliseconds(500)
            $timer.Add_Tick({
                    if (-not $proces.HasExited) { return }
                    $timer.Stop()
                    if (Test-Path -LiteralPath $uitvoerPad -PathType Leaf) {
                        foreach ($regel in (Get-Content -LiteralPath $uitvoerPad)) {
                            Write-SpoorGuiLog -Message $regel
                        }
                        Remove-Item -LiteralPath $uitvoerPad -Force -ErrorAction SilentlyContinue
                    }
                    Write-SpoorGuiLog -Message "Testsuite klaar (exitcode $($proces.ExitCode))."
                    Set-SpoorGuiBusy -Busy $false
                }.GetNewClosure())
            $timer.Start()
        }.GetNewClosure())

    # ---------------------------------------------------------------- Opstarten
    Update-SpoorGuiRunList
    Write-SpoorGuiLog -Message "Spoor-beheerconsole gestart met configuratie '$ConfigPath'."

    [void]$venster.ShowDialog()
}
