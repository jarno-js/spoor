function Start-SpoorGuiAction {
    <#
    .SYNOPSIS
        Voert $Action uit in een eigen achtergrond-runspace, zodat het venster niet bevriest.

    .DESCRIPTION
        Importeert de Spoor-module opnieuw in een NIEUWE runspace (dezelfde reden als
        Invoke-SpoorParallelCollection.ps1: een nieuwe runspace deelt de sessiestatus van de
        module niet) en voert $Action daar asynchroon uit (BeginInvoke). Een
        System.Collections.Concurrent.ConcurrentQueue verzamelt logregels die $Action zelf via
        de meegegeven Log-scriptblock-parameter kan schrijven; een DispatcherTimer op de UI-
        thread leegt die wachtrij elke 150 ms in het logvenster en controleert of de actie klaar
        is. Zo blijft al het WPF-werk (ook het aanpassen van TxtLog) in de hoofdthread: WPF-
        besturingselementen mogen enkel vanuit hun eigen thread aangeraakt worden, en de
        DispatcherTimer-tik draait altijd op diezelfde thread als waarop hij gestart werd.

        KLUIS IN DE ACHTERGROND-RUNSPACE: als de kluis deze sessie al ontgrendeld werd
        (Request-SpoorGuiVaultUnlock, VOOR deze functie aangeroepen), wordt het bewaarde
        SecureString-wachtwoord ($script:SpoorGui.VaultPassword) hier opnieuw meegegeven aan de
        NIEUWE runspace, die de kluis daar ZELF nog eens ontgrendelt vóór $Action start. Een
        kersverse runspace importeert de module helemaal opnieuw (zie hierboven); SecretStore's
        "ontgrendeld"-status wordt NIET gegarandeerd gedeeld tussen runspaces in hetzelfde proces
        (dat hangt af van hoe SecretManagement/SecretStore dat intern bijhoudt), en nogmaals
        ontgrendelen terwijl de kluis al open is, is onschadelijk. Zonder dit zou een actie die de
        kluis nodig heeft (bv. Enable-SpoorLogging) ONZICHTBAAR blijven hangen in de achtergrond-
        runspace, net als wanneer een achtergrondthread zelf om het wachtwoord zou vragen.

        -RequiresVault: de aanroeper geeft dit op wanneer $Action credentials uit de kluis nodig
        heeft (en dus zelf al Request-SpoorGuiVaultUnlock aanriep VOOR deze functie). Dit is een
        VANGNET, geen vervanging van die aanroep: als $script:SpoorGui.VaultPassword toch leeg is
        op het moment dat de achtergrond-runspace start (bv. een vergeten Request-
        SpoorGuiVaultUnlock, of de gebruiker annuleerde die dialoog zonder dat de aanroeper
        nadien stopte), geeft de runspace METEEN een duidelijke fout in plaats van $Action uit te
        voeren en te laten hangen op een SecretStore-prompt die in die achtergrond-runspace nooit
        beantwoord kan worden (dezelfde reden als hierboven: nooit zelf om het wachtwoord vragen
        vanuit een achtergrondthread).

        $Action krijgt ÉÉN extra, laatste argument: een scriptblock waarmee ze zelf een logregel
        kan enqueuen (bv. "& $Log 'Bezig met PC-01...'"). $Action mag zelf NOOIT om het
        kluiswachtwoord vragen en mag geen enkel WPF-besturingselement rechtstreeks aanraken.

        GEEN NESTED FUNCTIES, GEEN .GetNewClosure(): deze functie (en alle andere GUI-
        hulpfuncties) is een echte, private modulefunctie - zie de WAAROM-uitleg in
        Write-SpoorGuiLog. De DispatcherTimer's Add_Tick-scriptblock hieronder heeft toegang
        nodig tot $async/$ps/$runspace/$OnComplete/$logWachtrij, die bij DEZE ene aanroep van
        Start-SpoorGuiAction horen (er kan meerdere keren na elkaar een actie gestart worden,
        telkens met haar eigen runspace/timer). Dat lijkt een klassiek geval voor
        .GetNewClosure(), MAAR: .GetNewClosure() bindt een scriptblock aan een NIEUWE, GEÏSOLEERDE
        DYNAMISCHE MODULE die de huidige variabelen kopieert - private Spoor-functies (Write-
        SpoorGuiLog, Set-SpoorGuiBusy) bestaan in DIE module niet, ook al wordt het scriptblock
        verder gewoon normaal aangeroepen (zelfs synchroon, niet enkel als latere gebeurtenis).
        Bewijs (vers proces, geen Spoor-module nodig):
            $m = New-Module -Name Proef -ScriptBlock {
                function Priv { 'priv ok' }
                function Pub { $x = 1; & ({ "x=$x"; Priv }.GetNewClosure()) }
                Export-ModuleMember -Function Pub
            }
            Import-Module $m; Pub
            # x=1
            # Priv: The term 'Priv' is not recognized ...
        Daarom staat de nodige toestand hier op $timer.Tag (een PSCustomObject), en leest de
        Add_Tick-handler die terug via param($sender, $e)/$sender.Tag (voor een DispatcherTimer
        is $sender de timer zelf) - GEEN closure, dus de handler blijft gewoon aan DEZE module
        gebonden en kan Write-SpoorGuiLog/Set-SpoorGuiBusy/enz. altijd aanroepen.

    .PARAMETER Action
        De uit te voeren code. Laatste parameter is altijd de Log-scriptblock.

    .PARAMETER ArgumentList
        De argumenten voor $Action, VOOR de automatisch toegevoegde Log-scriptblock.

    .PARAMETER OnComplete
        Scriptblock, aangeroepen op de UI-thread met ($Resultaat, $Fout) zodra de actie klaar is
        (ook bij een fout: dan is $Resultaat $null en $Fout gezet).

    .PARAMETER BusyText
        Tekst in de statusbalk terwijl de actie loopt.

    .PARAMETER RequiresVault
        Geeft op dat $Action credentials uit de kluis nodig heeft. Zie de WAAROM-uitleg
        hierboven: een vangnet, geen vervanging van Request-SpoorGuiVaultUnlock vóór deze aanroep.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Start enkel een achtergrondrunspace voor $Action; $Action zelf roept de systeemwijzigende functie aan en ondersteunt daar zelf ShouldProcess voor.')]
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
        $BusyText = 'Bezig...',

        [Parameter()]
        [switch]
        $RequiresVault
    )

    Set-SpoorGuiBusy -Busy $true -Text $BusyText

    $logWachtrij = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
    $manifestPad = (Get-Module -Name 'Spoor').Path
    $kluisWachtwoord = $script:SpoorGui.VaultPassword
    $kluisVereist = [bool]$RequiresVault

    $runspace = [runspacefactory]::CreateRunspace()
    $runspace.Open()
    $runspace.SessionStateProxy.SetVariable('SpoorGuiLogWachtrij', $logWachtrij)

    $ps = [powershell]::Create()
    $ps.Runspace = $runspace

    $wrapper = {
        param($ManifestPad, $ActionScript, $ActionArgs, [securestring]$VaultPassword, [bool]$VaultRequired)
        Import-Module -Name $ManifestPad -Force -ErrorAction Stop
        if ($VaultRequired -and $null -eq $VaultPassword) {
            # Nooit zelf proberen ontgrendelen zonder wachtwoord: dat zou SecretStore kunnen
            # laten wachten op een prompt die in deze achtergrond-runspace nooit beantwoord kan
            # worden (zie Start-SpoorGuiAction). Een duidelijke fout in plaats daarvan.
            throw 'Spoor: de kluis is niet ontgrendeld voor deze actie. Roep Request-SpoorGuiVaultUnlock aan voor Start-SpoorGuiAction start.'
        }
        if ($null -ne $VaultPassword) {
            Unlock-SecretStore -Password $VaultPassword -ErrorAction Stop
        }
        $log = { param($Bericht) $SpoorGuiLogWachtrij.Enqueue("$Bericht") }.GetNewClosure()
        & $ActionScript @ActionArgs $log
    }
    [void]$ps.AddScript($wrapper).AddArgument($manifestPad).AddArgument($Action).AddArgument($ArgumentList).AddArgument($kluisWachtwoord).AddArgument($kluisVereist)

    $script:SpoorGui.CurrentAction = $ps
    $async = $ps.BeginInvoke()

    $timer = [System.Windows.Threading.DispatcherTimer]::new()
    $timer.Interval = [timespan]::FromMilliseconds(150)
    $timer.Tag = [PSCustomObject]@{
        LogQueue   = $logWachtrij
        Async      = $async
        Ps         = $ps
        Runspace   = $runspace
        OnComplete = $OnComplete
    }
    $timer.Add_Tick({
            param($Afzender)
            $toestand = $Afzender.Tag

            $regel = $null
            while ($toestand.LogQueue.TryDequeue([ref]$regel)) {
                Write-SpoorGuiLog -Message $regel
            }

            if (-not $toestand.Async.IsCompleted) {
                return
            }

            $Afzender.Stop()
            $resultaat = $null
            $fout = $null
            try {
                $resultaat = $toestand.Ps.EndInvoke($toestand.Async)
                foreach ($foutRecord in @($toestand.Ps.Streams.Error)) {
                    Write-SpoorGuiLog -Message "Fout: $($foutRecord.Exception.Message)" -Level 'Warning'
                }
            } catch {
                $fout = $_
                Write-SpoorGuiLog -Message "Fout: $($_.Exception.Message)" -Level 'Warning'
            } finally {
                $toestand.Ps.Dispose()
                $toestand.Runspace.Close()
                $toestand.Runspace.Dispose()
                $script:SpoorGui.CurrentAction = $null
                Set-SpoorGuiBusy -Busy $false
            }

            if ($toestand.OnComplete) {
                & $toestand.OnComplete $resultaat $fout
            }
        })
    $timer.Start()
}

function Initialize-SpoorGuiActionInfrastructure {
    <#
    .SYNOPSIS
        Koppelt de Annuleren-knop aan de lopende achtergrondactie (zie Start-SpoorGuiAction).
    #>
    param()
    $c = $script:SpoorGui.Controls
    $c.BtnCancelAction.Add_Click({
            if ($null -ne $script:SpoorGui.CurrentAction) {
                Write-SpoorGuiLog -Message 'Actie wordt afgebroken...'
                $script:SpoorGui.CurrentAction.Stop()
            }
        })
}
