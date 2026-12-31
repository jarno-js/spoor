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

        $Action krijgt ÉÉN extra, laatste argument: een scriptblock waarmee ze zelf een logregel
        kan enqueuen (bv. "& $Log 'Bezig met PC-01...'"). $Action mag zelf NOOIT om het
        kluiswachtwoord vragen en mag geen enkel WPF-besturingselement rechtstreeks aanraken.

        GEEN NESTED FUNCTIES: deze functie (en alle andere GUI-hulpfuncties) is een echte,
        private modulefunctie - zie de WAAROM-uitleg in Write-SpoorGuiLog. De DispatcherTimer's
        Add_Tick-scriptblock hieronder gebruikt WEL .GetNewClosure(): $async/$ps/$runspace/
        $timer/$OnComplete/$logWachtrij zijn lokale variabelen van DEZE aanroep (er kan
        meerdere keren na elkaar een actie gestart worden, telkens met haar eigen runspace/timer),
        en de tik wordt later aangeroepen vanuit een heel andere context (de DispatcherTimer zelf)
        - dat is dus net als bij de dialogen in Gui.Dialogs.ps1 het juiste gebruik van
        .GetNewClosure(): het vangt enkel deze LOKALE VARIABELEN, geen functies (Write-
        SpoorGuiLog/Set-SpoorGuiBusy zijn module-functies en hebben geen closure nodig).

    .PARAMETER Action
        De uit te voeren code. Laatste parameter is altijd de Log-scriptblock.

    .PARAMETER ArgumentList
        De argumenten voor $Action, VOOR de automatisch toegevoegde Log-scriptblock.

    .PARAMETER OnComplete
        Scriptblock, aangeroepen op de UI-thread met ($Resultaat, $Fout) zodra de actie klaar is
        (ook bij een fout: dan is $Resultaat $null en $Fout gezet).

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
    $kluisWachtwoord = $script:SpoorGui.VaultPassword

    $runspace = [runspacefactory]::CreateRunspace()
    $runspace.Open()
    $runspace.SessionStateProxy.SetVariable('SpoorGuiLogWachtrij', $logWachtrij)

    $ps = [powershell]::Create()
    $ps.Runspace = $runspace

    $wrapper = {
        param($ManifestPad, $ActionScript, $ActionArgs, [securestring]$VaultPassword)
        Import-Module -Name $ManifestPad -Force -ErrorAction Stop
        if ($null -ne $VaultPassword) {
            Unlock-SecretStore -Password $VaultPassword -ErrorAction Stop
        }
        $log = { param($Bericht) $SpoorGuiLogWachtrij.Enqueue("$Bericht") }.GetNewClosure()
        & $ActionScript @ActionArgs $log
    }
    [void]$ps.AddScript($wrapper).AddArgument($manifestPad).AddArgument($Action).AddArgument($ArgumentList).AddArgument($kluisWachtwoord)

    $script:SpoorGui.CurrentAction = $ps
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
                $script:SpoorGui.CurrentAction = $null
                Set-SpoorGuiBusy -Busy $false
            }

            if ($OnComplete) {
                & $OnComplete $resultaat $fout
            }
        }.GetNewClosure())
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
