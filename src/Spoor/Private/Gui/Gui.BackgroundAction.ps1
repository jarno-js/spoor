function Start-SpoorGuiAction {
    <#
    .SYNOPSIS
        Voert $Action uit in een eigen thread job, zodat het venster niet bevriest.

    .DESCRIPTION
        OP BASIS VAN START-THREADJOB (zoals Invoke-SpoorParallelCollection.ps1, aantoonbaar
        werkend), NIET van een los [runspacefactory]::CreateRunspace()/[powershell]::Create()-
        paar: een eerdere versie van deze functie gebruikte dat laatste rechtstreeks, en op een
        echte laptop bleef "Alles controleren" daar na de eerste logregel >90 s zonder enige
        verdere terugkoppeling hangen, terwijl exact dezelfde reeks aanroepen (Import-Module,
        Unlock-SecretStore, Test-SpoorPrerequisite, Test-SpoorConnection) in een kale
        runspace/powershell-combinatie buiten de GUI in enkele seconden klaar was. De precieze
        oorzaak van dat verschil in die ene opstelling is nooit helemaal teruggevonden; in plaats
        van daarnaar te blijven zoeken, is de hele achtergrondmechaniek overgezet naar
        Start-ThreadJob, dat elders in deze module (parallel verzamelen) al bewezen betrouwbaar
        is en bovendien ingebouwde, NIET-blokkerende annulering (StopJobAsync) en standaard
        stream-afhandeling (Receive-Job) meebrengt.

        MODULE IN DE JOB: Start-ThreadJob geeft de thread een NIEUWE runspace die de module niet
        kent; $werkScript importeert Spoor daar zelf opnieuw (-Force). $Action zelf is een
        private-functie-aanroeper die, om dezelfde reden als Invoke-SpoorParallelCollection.ps1,
        via het MODULEOBJECT uitgevoerd wordt (& $module { ... }): dat is exact het mechanisme
        waarmee Pester's InModuleScope een private functie bereikt, hier toegepast in een echte
        thread in plaats van in een test.

        KLUIS IN DE JOB: als de kluis deze sessie al ontgrendeld werd (Request-
        SpoorGuiVaultUnlock, VOOR deze functie aangeroepen), wordt het bewaarde SecureString-
        wachtwoord ($script:SpoorGui.VaultPassword) meegegeven aan de job, die de kluis daar ZELF
        nog eens ontgrendelt vóór $Action start (dezelfde SecureString, geen platte tekst). Een
        nieuwe job-runspace deelt de sessiestatus van de module niet; SecretStore's "ontgrendeld"-
        status wordt niet gegarandeerd gedeeld tussen runspaces in hetzelfde proces, en nogmaals
        ontgrendelen terwijl de kluis al open is, is onschadelijk. -RequiresVault is een VANGNET:
        als $Action credentials nodig heeft maar er toch geen wachtwoord is, geeft de job METEEN
        een duidelijke fout in plaats van te hangen op een SecretStore-prompt die daar nooit
        beantwoord kan worden.

        LIVE VOORTGANG, GEEN APARTE Log-PARAMETER MEER: $Action krijgt NIET langer een
        scriptblock-parameter om zelf expliciet te "loggen" - in plaats daarvan leest de
        DispatcherTimer-tik hieronder bij elke tik de Information-, Warning-, Verbose- en
        Error-stream-records van de job (Receive-Job ... *>&1, dat alle stromen samenvoegt in
        aanroepvolgorde) en toont ze meteen in het logvenster. Write-SpoorLog schrijft Info al via
        Write-Information (zie Write-SpoorLog.ps1), dus elke functie die $Action aanroept (of
        $Action zelf) hoeft enkel normaal Write-SpoorLog/Write-Information/Write-Warning te
        gebruiken om voortgang te tonen - precies wat Test-SpoorPrerequisite en de andere
        aangeroepen functies nu ook doen.

        GEEN NESTED FUNCTIES, GEEN .GetNewClosure() voor iets dat een private Spoor-functie
        aanroept (zie de WAAROM-uitleg in Write-SpoorGuiLog: .GetNewClosure() bindt een
        scriptblock aan een NIEUWE, geïsoleerde dynamische module waarin private functies niet
        bestaan). De toestand die de Tick-handler nodig heeft (de job, OnComplete, wanneer de
        actie startte, de time-out, of de gebruiker al annuleerde) staat daarom op $timer.Tag EN
        (dezelfde PSCustomObject-referentie) op $script:SpoorGui.CurrentActionState, zodat
        Initialize-SpoorGuiActionInfrastructure's Annuleren-knop die kan markeren zonder zelf de
        Tick-handler te moeten kennen.

    .PARAMETER Action
        De uit te voeren code (een private-functie-aanroeper is toegestaan: ze draait via het
        moduleobject). Krijgt $ArgumentList als positionele argumenten, verder niets.

    .PARAMETER ArgumentList
        De argumenten voor $Action.

    .PARAMETER OnComplete
        Scriptblock, aangeroepen op de UI-thread met ($Resultaat, $Fout) zodra de actie klaar is
        (ook bij een fout, een time-out of een annulering: dan is $Resultaat $null en $Fout
        gezet, behalve bij een annulering door de gebruiker zelf, waar ook $Fout leeg blijft).

    .PARAMETER OnItem
        Optioneel: scriptblock, aangeroepen op de UI-thread met (het item) telkens $Action een
        Information-record met tag 'Spoor.CollectionProgress' naar de stream schrijft (zie
        Invoke-SpoorComputerCollection). Voor LIVE voortgang per afgewerkt onderdeel, vóór de
        actie helemaal klaar is - bv. de voortgangstabel bij Verzamelen, die anders pas bij
        OnComplete in één keer gevuld werd. Geen vervanging van OnComplete: die blijft de
        uiteindelijke, volledige afronding bepalen.

    .PARAMETER BusyText
        Tekst in de statusbalk terwijl de actie loopt.

    .PARAMETER RequiresVault
        Geeft op dat $Action credentials uit de kluis nodig heeft. Een vangnet, geen vervanging
        van Request-SpoorGuiVaultUnlock vóór deze aanroep (zie hierboven).

    .PARAMETER TimeoutSeconds
        Hoelang een actie hoogstens mag lopen vóór ze zelf (StopJobAsync, net als Annuleren)
        afgebroken wordt. Standaard 10 minuten.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Start enkel een achtergrondtaak voor $Action; $Action zelf roept de systeemwijzigende functie aan en ondersteunt daar zelf ShouldProcess voor.')]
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
        [scriptblock]
        $OnItem,

        [Parameter()]
        [string]
        $BusyText = 'Bezig...',

        [Parameter()]
        [switch]
        $RequiresVault,

        [Parameter()]
        [ValidateRange(1, 86400)]
        [int]
        $TimeoutSeconds = 600
    )

    Set-SpoorGuiBusy -Busy $true -Text $BusyText

    $manifestPad = (Get-Module -Name 'Spoor').Path
    $kluisWachtwoord = $script:SpoorGui.VaultPassword
    $kluisVereist = [bool]$RequiresVault
    # Kopie (geen live verwijzing): het logpad/niveau/RunId van DEZE GUI-sessie, zodat de job
    # dadelijk naar HETZELFDE logbestand schrijft in plaats van via Initialize-SpoorLog (bv.
    # binnenin Test-SpoorConnection, Invoke-SpoorCollection, ...) een EIGEN, nieuw tijdgestempeld
    # bestand aan te maken - zonder dit maakte elke achtergrondactie een eigen Spoor_<tijd>.log.
    $guiLogToestand = [PSCustomObject]@{
        Path  = $script:SpoorLogState.Path
        Level = $script:SpoorLogState.Level
        RunId = $script:SpoorLogState.RunId
    }

    $werkScript = {
        param($ManifestPad, $ActionScript, $ActionArgs, [securestring]$VaultPassword, [bool]$VaultRequired, $GuiLogToestand)
        Import-Module -Name $ManifestPad -Force -ErrorAction Stop
        if ($VaultRequired -and $null -eq $VaultPassword) {
            # Nooit zelf proberen ontgrendelen zonder wachtwoord: dat zou SecretStore kunnen laten
            # wachten op een prompt die in deze job nooit beantwoord kan worden.
            throw 'Spoor: de kluis is niet ontgrendeld voor deze actie. Roep Request-SpoorGuiVaultUnlock aan voor Start-SpoorGuiAction start.'
        }
        if ($null -ne $VaultPassword) {
            Unlock-SecretStore -Password $VaultPassword -ErrorAction Stop
        }
        $module = Get-Module -Name 'Spoor' | Select-Object -First 1
        if ($GuiLogToestand -and $GuiLogToestand.Path) {
            # Zelfde logbestand als de GUI-sessie (zie hierboven), nog VOOR $Action start: een
            # latere Initialize-SpoorLog-aanroep binnenin $Action (bv. Test-SpoorConnection) zou
            # dit anders alsnog overschrijven met een nieuw bestand - zie de aanvullende,
            # hergebruikende helft van deze fix in Initialize-SpoorLog.ps1 zelf.
            #
            # via & $module { ... }, NIET rechtstreeks hier: $script:SpoorLogState hoort bij de
            # SESSIESTATUS VAN DE MODULE, niet bij de script-scope van $werkScript zelf (dat is
            # gewoon een los scriptblock, geen modulefunctie) - rechtstreeks hier "$script:
            # SpoorLogState.Path = ..." zou een HELEMAAL ANDERE, lege variabele in $werkScript se
            # EIGEN scope aanspreken/aanmaken, nooit de echte $script:SpoorLogState die Write-
            # SpoorLog leest (zelfde mechanisme als de WAAROM-uitleg bij [scriptblock]::Create()
            # hieronder, nu toegepast op een variabele in plaats van een functieaanroep).
            & $module {
                param($GuiLogToestand)
                $script:SpoorLogState.Path = $GuiLogToestand.Path
                $script:SpoorLogState.Level = $GuiLogToestand.Level
                $script:SpoorLogState.RunId = $GuiLogToestand.RunId
                $script:SpoorLogState.WriteFailureWarned = $false
            } $GuiLogToestand
        }
        # [scriptblock]::Create($ActionScript.ToString()): $ActionScript is hier nog altijd het
        # SCRIPTBLOCK-OBJECT van de hoofdthread, met de sessie/runspace-binding van de PLEK waar
        # het getextueel gedefinieerd werd (een Gui.Tab.*.ps1-bestand, dus de HOOFDTHREAD se
        # Spoor-moduleaanroep). Start-ThreadJob -ScriptBlock herbindt $werkScript ZELF wel aan
        # deze nieuwe job (dat is hoe Start-Job/Start-ThreadJob werkt voor hun EIGEN -ScriptBlock-
        # parameter), maar $ActionScript reist hier enkel als ARGUMENT mee en behoudt daardoor
        # zijn ORIGINELE binding - rechtstreeks aanroepen (& $ActionScript) zou commando's dan
        # via de HOOFDTHREAD se runspace moeten opzoeken, vanuit een ANDERE thread: traag (de
        # tientallen seconden tussen Test-SpoorPrerequisite's controles) en soms ronduit mislukt
        # ("Split-Path is not recognized", bij een diep geneste aanroep tijdens regelevaluatie).
        # [scriptblock]::Create() herbouwt het scriptblock (enkel de TEKST reist mee) met de
        # binding van WIE het aanroept - hier dus deze job, NA Import-Module -Force hierboven.
        $herbouwdeActie = [scriptblock]::Create($ActionScript.ToString())
        & $module { param($ActionScript, $ActionArgs) & $ActionScript @ActionArgs } $herbouwdeActie $ActionArgs
    }

    $job = Start-ThreadJob -ScriptBlock $werkScript -ArgumentList $manifestPad, $Action, $ArgumentList, $kluisWachtwoord, $kluisVereist, $guiLogToestand

    # Dezelfde PSCustomObject-referentie op $timer.Tag EN $script:SpoorGui.CurrentActionState:
    # Initialize-SpoorGuiActionInfrastructure (de Annuleren-knop) zet GebruikerAnnuleerde via de
    # tweede verwijzing, de Tick-handler hieronder leest (en annuleert mee) via de eerste - beide
    # wijzen naar HETZELFDE object in het geheugen.
    $toestand = [PSCustomObject]@{
        Job                = $job
        OnComplete         = $OnComplete
        OnItem             = $OnItem
        GestartOpUtc       = [datetime]::UtcNow
        TimeoutSeconds     = $TimeoutSeconds
        TimeoutBereikt     = $false
        GebruikerAnnuleerde = $false
        AfgebrokenGetoond  = $false
        ResultaatItems     = [System.Collections.Generic.List[object]]::new()
        LaatsteFoutRecord  = $null
        # Vangnet tegen dubbele weergave: zelfs al dropt Receive-Job zonder -Keep normaal enkel
        # NIEUWE regels, dit onthoudt expliciet welke (type + tekst) al getoond is, zodat een
        # record die (om welke reden dan ook) toch twee keer binnenkomt hier nooit een tweede
        # keer in het logvenster verschijnt.
        GetoondeSleutels   = [System.Collections.Generic.HashSet[string]]::new()
    }
    $script:SpoorGui.CurrentAction = $job
    $script:SpoorGui.CurrentActionState = $toestand

    $timer = [System.Windows.Threading.DispatcherTimer]::new()
    $timer.Interval = [timespan]::FromMilliseconds(150)
    $timer.Tag = $toestand
    $timer.Add_Tick({
            param($Afzender)
            # ÉÉN grote try/catch rond de HELE tik: zeldzame, voorbijgaande hikjes van het
            # job-/commandomechanisme (bv. een willekeurig ingebouwd cmdlet dat die ene keer
            # "term not recognized" geeft, vermoedelijk door meerdere thread jobs die elkaar
            # kort na elkaar importeren/opruimen) mogen deze ene tik laten mislukken, maar NOOIT
            # de hele actie stilletjes laten hangen - de volgende tik, 150 ms later, probeert
            # gewoon opnieuw. [Console]::Error (geen Write-Warning/Write-SpoorGuiLog) in de catch:
            # als cmdlet-resolutie zelf het probleem is, is een rechtstreekse .NET-aanroep de
            # enige manier om nog iets te kunnen melden.
            try {
                $toestand = $Afzender.Tag
                $job = $toestand.Job

                # Live voortgang: alle stromen samengevoegd (*>&1) in de volgorde waarin ze
                # geschreven werden; Receive-Job zonder -Keep dropt enkel wat al eerder getoond
                # is, dus elke tik toont precies de NIEUWE regels sinds de vorige tik.
                foreach ($item in @(Receive-Job -Job $job -ErrorAction Continue *>&1)) {
                    switch ($item) {
                        { $_ -is [System.Management.Automation.InformationRecord] } {
                            if ($_.Tags -contains 'Spoor.CollectionProgress') {
                                # Gestructureerd voortgangsobject (zie Invoke-SpoorComputerCollection),
                                # geen tekstregel: nooit naar het logvenster/-bestand, enkel naar
                                # -OnItem (bv. de live voortgangstabel bij Verzamelen).
                                if ($toestand.OnItem) {
                                    try {
                                        & $toestand.OnItem $_.MessageData
                                    } catch {
                                        Write-SpoorGuiLog -Message "OnItem-afhandelaar is zelf mislukt: $($_.Exception.Message)" -Level 'Warning'
                                    }
                                }
                            }
                            # -EnkelVenster: Write-SpoorLog in de job heeft deze regel (component
                            # van de aanroeper, bv. 'Prerequisite') al eventueel naar het
                            # logbestand geschreven; dit hier toont ze enkel in het logvenster.
                            elseif ($toestand.GetoondeSleutels.Add("I|$($_.MessageData)")) {
                                Write-SpoorGuiLog -Message "$($_.MessageData)" -EnkelVenster
                            }
                        }
                        { $_ -is [System.Management.Automation.WarningRecord] } {
                            if ($toestand.GetoondeSleutels.Add("W|$($_.Message)")) {
                                Write-SpoorGuiLog -Message "$($_.Message)" -Level 'Warning' -EnkelVenster
                            }
                        }
                        { $_ -is [System.Management.Automation.VerboseRecord] } {
                            if ($toestand.GetoondeSleutels.Add("V|$($_.Message)")) {
                                Write-SpoorGuiLog -Message "$($_.Message)" -Level 'Verbose' -EnkelVenster
                            }
                        }
                        { $_ -is [System.Management.Automation.ErrorRecord] } {
                            $toestand.LaatsteFoutRecord = $_
                            # GEEN -EnkelVenster: een ErrorRecord komt hier vaak van een
                            # onverwachte/niet via Write-SpoorLog gemelde uitzondering (bv. een
                            # mislukte Import-Module), die dus nog NERGENS naar het logbestand
                            # geschreven is - dit is dan de enige kans om ze daar ook vast te leggen.
                            if ($toestand.GetoondeSleutels.Add("E|$($_.Exception.Message)")) {
                                Write-SpoorGuiLog -Message "Fout: $($_.Exception.Message)" -Level 'Warning'
                            }
                        }
                        default {
                            $toestand.ResultaatItems.Add($_)
                        }
                    }
                }

                if (-not $toestand.TimeoutBereikt -and -not $toestand.GebruikerAnnuleerde) {
                    $verstrekenSeconden = ([datetime]::UtcNow - $toestand.GestartOpUtc).TotalSeconds
                    if ($verstrekenSeconden -ge $toestand.TimeoutSeconds) {
                        $toestand.TimeoutBereikt = $true
                        Write-SpoorGuiLog -Message "Actie afgebroken: duurde langer dan $($toestand.TimeoutSeconds) s (time-out)." -Level 'Warning'
                        # StopJobAsync, NIET Stop-Job/.StopJob(): die zijn synchroon en zouden de
                        # DispatcherTimer-tik (dus de hele UI-thread) laten wachten tot de job
                        # echt stopt - mogelijk nooit, als de onderliggende aanroep niet
                        # coöperatief annuleerbaar is.
                        $job.StopJobAsync()
                    }
                }

                # Annuleren bevrijdt de GEBRUIKER meteen (status 'Afgebroken', knoppen weer vrij),
                # ÓÓK als de job zelf nog niet echt gestopt is: StopJobAsync is niet-blokkerend,
                # maar de onderliggende aanroep is niet noodzakelijk coöperatief annuleerbaar en
                # kan dus nog lang (of oneindig) doorlopen. De job blijft op de achtergrond draaien
                # en wordt pas opgeruimd (Remove-Job -Force) zodra hij echt stopt (zie hieronder) -
                # de gebruiker hoeft daar niet op te wachten en OnComplete wordt dan NIET meer
                # aangeroepen (die afronding is hier al gebeurd).
                if ($toestand.GebruikerAnnuleerde -and -not $toestand.AfgebrokenGetoond) {
                    $toestand.AfgebrokenGetoond = $true
                    Write-SpoorGuiLog -Message 'Afgebroken.' -Level 'Warning'
                    $script:SpoorGui.CurrentAction = $null
                    $script:SpoorGui.CurrentActionState = $null
                    Set-SpoorGuiBusy -Busy $false
                }

                if ($job.State -in @('Running', 'NotStarted')) {
                    return
                }

                $Afzender.Stop()

                if ($toestand.AfgebrokenGetoond) {
                    # De gebruiker is hierboven al bevrijd; enkel nog de job zelf opruimen.
                    Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
                    return
                }

                # GebruikerAnnuleerde is hier nooit meer $true zonder AfgebrokenGetoond (zie
                # hierboven: beide worden op dezelfde tik gezet, met een 'return' meteen erna) -
                # dus geen aparte afhandeling daarvoor nodig in deze verder-afronding.
                $resultaat = $null
                $fout = $null
                if ($toestand.TimeoutBereikt) {
                    $fout = [System.Management.Automation.ErrorRecord]::new(
                        [System.TimeoutException]::new("De actie duurde langer dan $($toestand.TimeoutSeconds) s en is afgebroken."),
                        'SpoorGuiActionTimeout', [System.Management.Automation.ErrorCategory]::OperationTimeout, $job)
                } elseif ($job.State -eq 'Failed') {
                    $fout = if ($toestand.LaatsteFoutRecord) {
                        $toestand.LaatsteFoutRecord
                    } else {
                        [System.Management.Automation.ErrorRecord]::new(
                            [System.Exception]::new("De actie is mislukt (status: $($job.State))."),
                            'SpoorGuiActionFailed', [System.Management.Automation.ErrorCategory]::NotSpecified, $job)
                    }
                } elseif ($job.State -eq 'Stopped') {
                    # Gestopt zonder dat WIJ dat vroegen (bv. Ctrl+C in een andere context): net
                    # als een annulering door de gebruiker behandelen, geen alarmerende fout.
                    Write-SpoorGuiLog -Message 'Actie gestopt.' -Level 'Warning'
                } else {
                    # ALLE verzamelde items, niet enkel de laatste: $Action geeft soms precies één
                    # (samengesteld) resultaat terug (bv. Status-tabblad), maar vaker net zo veel
                    # objecten als er pc's zijn (Get-SpoorLoggingStatus, Get-SpoorContainmentStatus,
                    # Test-SpoorConnection, ...) - die mogen hier niet tot enkel de laatste pc
                    # herleid worden. Bij precies één item blijft property-doorgave (bv.
                    # $Resultaat.Prerequisite) gewoon werken: PowerShell geeft een eigenschap die
                    # niet op de array zelf bestaat door aan het ENE element.
                    $resultaat = if ($toestand.ResultaatItems.Count -gt 0) { @($toestand.ResultaatItems) } else { $null }
                }

                Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
                $script:SpoorGui.CurrentAction = $null
                $script:SpoorGui.CurrentActionState = $null
                Set-SpoorGuiBusy -Busy $false

                if ($toestand.OnComplete) {
                    try {
                        & $toestand.OnComplete $resultaat $fout
                    } catch {
                        Write-SpoorGuiLog -Message "OnComplete-afhandelaar is zelf mislukt: $($_.Exception.Message)" -Level 'Warning'
                    }
                }
            } catch {
                [Console]::Error.WriteLine("Spoor GUI: onverwachte fout in een achtergrondtik, volgende poging over 150 ms: $($_.Exception.Message)")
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
                if ($script:SpoorGui.CurrentActionState) {
                    $script:SpoorGui.CurrentActionState.GebruikerAnnuleerde = $true
                }
                # StopJobAsync: zie de WAAROM-uitleg in Start-SpoorGuiAction. Dit MAG de UI-thread
                # nooit blokkeren, ook niet als de job zelf vastzit.
                $script:SpoorGui.CurrentAction.StopJobAsync()
            }
        })
}
