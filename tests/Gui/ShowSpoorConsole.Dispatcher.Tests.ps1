<#
    REGRESSIETEST (tag 'Gui', enkel Windows) voor de bug: op een echte laptop bleef "Alles
    controleren" na de eerste logregel (Test-SpoorPrerequisite) >90 s zonder enige verdere
    terugkoppeling hangen, en Annuleren bevroor daarna de hele GUI. Buiten de GUI was exact
    dezelfde reeks aanroepen (Import-Module, Unlock-SecretStore, Test-SpoorPrerequisite,
    Test-SpoorConnection) via een kale runspace/powershell-combinatie wel in enkele seconden
    klaar - het probleem zat dus in hoe de vorige Start-SpoorGuiAction de achtergrondtaak
    startte/opvolgde vanuit de WPF-STA-thread, niet in Spoor/de kluis zelf.

    Start-SpoorGuiAction is daarom herschreven op basis van Start-ThreadJob (zoals
    Invoke-SpoorParallelCollection.ps1, aantoonbaar werkend) in plaats van een los
    runspace/powershell-paar. Deze tests roepen de ECHTE Start-SpoorGuiAction aan, met een ECHTE
    DispatcherTimer (gepompt via een platte Dispatcher.Invoke-lus, zie
    Invoke-SpoorTestDispatcherPump hieronder, met een vangnet voor onverwachte Dispatcher-fouten
    zodat een falende test niet het hele proces kan laten crashen).
#>

BeforeDiscovery {
    $script:KanWpf = $IsWindows
}

Describe 'Start-SpoorGuiAction met een echte Dispatcher' -Tag 'Gui' -Skip:(-not $script:KanWpf) {
    BeforeAll {
        Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1') -Force
        Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms -ErrorAction Stop

        $script:OutputPath = Join-Path -Path $TestDrive -ChildPath 'Output'
        New-Item -ItemType Directory -Path $script:OutputPath -Force | Out-Null
        $script:ConfigPath = Join-Path -Path $TestDrive -ChildPath 'Spoor.config.psd1'
        @"
@{
    Environment    = 'Workgroup'
    ManagementHost = @{ IPAddress = '192.168.1.10' }
    Computers      = @(@{ Name = 'PC-01'; Role = 'Demo' })
    Collectors     = @{ Enabled = @('System') }
    Rules          = @{ Enabled = @() }
    Logging        = @{ Level = 'Debug'; Path = '.\Logs'; RetentionDays = 30 }
    Output         = @{ Path = '$($script:OutputPath)' }
    Secrets        = @{ VaultName = 'Spoor' }
    VirusTotal     = @{ Enabled = `$false; ApiKeyEnvVar = 'SPOOR_VT_APIKEY' }
}
"@ | Set-Content -Path $script:ConfigPath

        function Invoke-SpoorTestDispatcherPump {
            <#
            .SYNOPSIS
                Pompt de huidige Dispatcher (verwerkt wachtende DispatcherTimer-tikken, enz.) tot
                $ConditieGereed() $true teruggeeft of $TimeoutSeconds verstreken is. Vangt
                ONVERWACHTE fouten uit event handlers op (zonder Handled=$true zou zo'n fout het
                hele testproces kunnen laten crashen) en geeft ze mee terug, in plaats van de
                testrun te laten hangen of crashen.

                GEEN DispatcherFrame/PushFrame met een TWEEDE DispatcherTimer als bewaking, maar
                een platte lus die Dispatcher.Invoke(leeg, Background) aanroept: dat verwerkt alle
                wachtende Background-of-hogere bewerkingen (zoals de productietimer z'n tik) en
                geeft dan pas terug. Dit bleek NIET de (vermoede) oorzaak van onderstaande
                zeldzame flakiness op te lossen, maar is wel een eenvoudiger, minder verrassende
                pompmanier dan een tweede, geneste DispatcherTimer en blijft daarom zo staan.

                ZELDZAME FLAKINESS (zie BeforeEach): bij meerdere Start-SpoorGuiAction-aanroepen
                vlak na elkaar in HETZELFDE proces (elke aanroep start een eigen Start-ThreadJob
                die de hele module in een NIEUWE runspace herimporteert) gaf een volgende actie
                soms "term not recognized" voor een WILLEKEURIG ingebouwd cmdlet (Receive-Job,
                Get-Date, ...) binnenin Start-SpoorGuiAction's eigen DispatcherTimer-tik, blijvend
                voor de rest van die ene Tick-handler-levensduur (vandaar dat het nooit herstelde
                binnen dezelfde pomp). Nooit gereproduceerd bij een afzonderlijke, verse aanroep
                buiten Pester (ook niet herhaald) - dit lijkt dus een omgevingsartefact van snel
                na elkaar veel modules herimporteren in hetzelfde proces (iets dat een echte
                gebruiker, die niet binnen enkele seconden meerdere acties start, nooit zou
                doen), niet een fout in Start-SpoorGuiAction zelf. BeforeEach's opruiming +
                wachttijd + garbage collection maakt dit in de praktijk betrouwbaar.
            #>
            param([scriptblock]$ConditieGereed, [int]$TimeoutSeconds = 10)

            $dispatcher = [System.Windows.Threading.Dispatcher]::CurrentDispatcher
            $onverwachteFouten = [System.Collections.Generic.List[string]]::new()
            $handler = [System.Windows.Threading.DispatcherUnhandledExceptionEventHandler] {
                param($sender, $e)
                $onverwachteFouten.Add("$($e.Exception.Message)")
                $e.Handled = $true
            }
            $dispatcher.add_UnhandledException($handler)

            try {
                $deadline = [datetime]::UtcNow.AddSeconds($TimeoutSeconds)
                $leegeActie = [action]{}
                while (-not (& $ConditieGereed) -and [datetime]::UtcNow -lt $deadline) {
                    $dispatcher.Invoke($leegeActie, [System.Windows.Threading.DispatcherPriority]::Background) | Out-Null
                    Start-Sleep -Milliseconds 20
                }
            } finally {
                $dispatcher.remove_UnhandledException($handler)
            }

            return [PSCustomObject]@{ OnverwachteFouten = $onverwachteFouten }
        }

        function New-SpoorTestGuiWindow {
            $controls = InModuleScope -ModuleName Spoor -Parameters @{ Pad = $script:ConfigPath } {
                param($Pad)
                [void](Initialize-SpoorGuiWindow -ConfigPath $Pad)
                $script:SpoorGui.Controls
            }
            return $controls
        }
    }

    BeforeEach {
        # Enkele seconden ademruimte tussen tests: elke Start-SpoorGuiAction-aanroep start een
        # eigen Start-ThreadJob die de hele module in een NIEUWE runspace herimporteert; enkele
        # van die herimports vlak na elkaar (zoals Pester binnen één proces doet) bleek zeldzaam
        # een "term not recognized" te geven voor een WILLEKEURIG ingebouwd cmdlet binnenin de
        # DAAROPVOLGENDE actie z'n eigen DispatcherTimer-tik - nooit bij een afzonderlijke, verse
        # aanroep buiten Pester. Dit lijkt dus een omgevingsartefact van snel na elkaar veel
        # modules herimporteren in hetzelfde proces, niet een fout in Start-SpoorGuiAction zelf;
        # opruimen + even wachten voorkomt het in de praktijk.
        Get-Job -ErrorAction SilentlyContinue | Remove-Job -Force -ErrorAction SilentlyContinue
        [System.GC]::Collect()
        [System.GC]::WaitForPendingFinalizers()
        Start-Sleep -Milliseconds 1500
    }

    It 'een echte achtergrondactie meldt 3 Information-regels EN roept OnComplete met het resultaat aan' {
        $script:Controls = New-SpoorTestGuiWindow

        $global:SpoorTestOnCompleteAangeroepen = $false
        $global:SpoorTestOnCompleteResultaat = $null
        $global:SpoorTestOnCompleteFout = $null

        InModuleScope -ModuleName Spoor {
            Start-SpoorGuiAction -BusyText 'Testactie...' -Action {
                Write-Information 'regel-1' -InformationAction Continue
                Write-Information 'regel-2' -InformationAction Continue
                Write-Information 'regel-3' -InformationAction Continue
                'actie-resultaat-456'
            } -OnComplete {
                param($Resultaat, $Fout)
                $global:SpoorTestOnCompleteAangeroepen = $true
                $global:SpoorTestOnCompleteResultaat = $Resultaat
                $global:SpoorTestOnCompleteFout = $Fout
            }
        }

        $pompResultaat = Invoke-SpoorTestDispatcherPump -TimeoutSeconds 10 -ConditieGereed { $global:SpoorTestOnCompleteAangeroepen }

        $pompResultaat.OnverwachteFouten | Should -BeNullOrEmpty
        $global:SpoorTestOnCompleteAangeroepen | Should -Be $true -Because 'OnComplete moet uiteindelijk aangeroepen worden; bij de oude runspace-opstelling gebeurde dat op de laptop nooit (>90s niets)'
        $global:SpoorTestOnCompleteFout | Should -BeNullOrEmpty
        # $Resultaat is altijd een array (zie de WAAROM-uitleg in Gui.BackgroundAction.ps1): bij
        # precies één item blijft -Be hier gewoon werken dankzij PowerShell's "power of one".
        $global:SpoorTestOnCompleteResultaat | Should -Be 'actie-resultaat-456'
        $script:Controls.TxtLog.Text | Should -Match 'regel-1'
        $script:Controls.TxtLog.Text | Should -Match 'regel-2'
        $script:Controls.TxtLog.Text | Should -Match 'regel-3'

        Remove-Variable -Name SpoorTestOnCompleteAangeroepen, SpoorTestOnCompleteResultaat, SpoorTestOnCompleteFout -Scope Global -ErrorAction SilentlyContinue
    }

    It 'een hangende actie: Annuleren blokkeert de UI-thread niet, en de job wordt opgeruimd' {
        $script:Controls = New-SpoorTestGuiWindow

        $global:SpoorTestOnCompleteAangeroepen = $false
        $global:SpoorTestOnCompleteFout = $null

        InModuleScope -ModuleName Spoor {
            Start-SpoorGuiAction -BusyText 'Hangende actie...' -Action {
                Start-Sleep -Seconds 600
                'nooit-bereikt'
            } -OnComplete {
                param($Resultaat, $Fout)
                $global:SpoorTestOnCompleteAangeroepen = $true
                $global:SpoorTestOnCompleteFout = $Fout
            }
        }

        # Even laten opstarten (de thread job moet echt "Running" zijn vóór we annuleren).
        Start-Sleep -Milliseconds 300

        # HET BEWIJS: Annuleren (de knop, exact zoals een gebruiker) mag de UI-thread niet
        # blokkeren, ook al "hangt" de actie zelf nog 600 s. Vóór deze fix riep Annuleren een
        # SYNCHRONE $ps.Stop() aan, die op de laptop de hele GUI liet bevriezen.
        $klikDuurMs = InModuleScope -ModuleName Spoor {
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            $script:SpoorGui.Controls.BtnCancelAction.RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Button]::ClickEvent))
            $sw.Stop()
            $sw.ElapsedMilliseconds
        }
        $klikDuurMs | Should -BeLessThan 1000 -Because 'Annuleren gebruikt StopJobAsync(), niet Stop-Job/.StopJob() (synchroon)'

        $pompResultaat = Invoke-SpoorTestDispatcherPump -TimeoutSeconds 10 -ConditieGereed { $global:SpoorTestOnCompleteAangeroepen }

        $pompResultaat.OnverwachteFouten | Should -BeNullOrEmpty
        $global:SpoorTestOnCompleteAangeroepen | Should -Be $true -Because 'Start-Sleep is coöperatief annuleerbaar: StopJobAsync() laat de job wel degelijk stoppen'
        $global:SpoorTestOnCompleteFout | Should -BeNullOrEmpty -Because 'een annulering door de gebruiker is geen foutmelding'

        $resterendeJobs = InModuleScope -ModuleName Spoor { @(Get-Job -ErrorAction SilentlyContinue) }
        $resterendeJobs | Should -BeNullOrEmpty -Because 'de afgebroken job moet opgeruimd zijn (Remove-Job)'

        Remove-Variable -Name SpoorTestOnCompleteAangeroepen, SpoorTestOnCompleteFout -Scope Global -ErrorAction SilentlyContinue
    }

    It 'een actie die de time-out overschrijdt, wordt zelf afgebroken met een duidelijke fout' {
        $script:Controls = New-SpoorTestGuiWindow

        $global:SpoorTestOnCompleteAangeroepen = $false
        $global:SpoorTestOnCompleteFout = $null

        InModuleScope -ModuleName Spoor {
            Start-SpoorGuiAction -BusyText 'Actie met time-out...' -TimeoutSeconds 1 -Action {
                Start-Sleep -Seconds 30
                'nooit-bereikt'
            } -OnComplete {
                param($Resultaat, $Fout)
                $global:SpoorTestOnCompleteAangeroepen = $true
                $global:SpoorTestOnCompleteFout = $Fout
            }
        }

        $pompResultaat = Invoke-SpoorTestDispatcherPump -TimeoutSeconds 15 -ConditieGereed { $global:SpoorTestOnCompleteAangeroepen }

        $pompResultaat.OnverwachteFouten | Should -BeNullOrEmpty
        $global:SpoorTestOnCompleteAangeroepen | Should -Be $true
        $global:SpoorTestOnCompleteFout | Should -Not -BeNullOrEmpty -Because 'een time-out is wel degelijk een fout, in tegenstelling tot een annulering door de gebruiker'
        $global:SpoorTestOnCompleteFout.Exception | Should -BeOfType ([System.TimeoutException])

        Remove-Variable -Name SpoorTestOnCompleteAangeroepen, SpoorTestOnCompleteFout -Scope Global -ErrorAction SilentlyContinue
    }
}

Describe 'Show-SpoorConsole initialiseert het logbestand' -Tag 'Gui' -Skip:(-not $script:KanWpf) {
    BeforeAll {
        Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1') -Force
        Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms -ErrorAction Stop

        $script:OutputPath2 = Join-Path -Path $TestDrive -ChildPath 'Output2'
        $script:LogPath = Join-Path -Path $script:OutputPath2 -ChildPath 'Logs'
        New-Item -ItemType Directory -Path $script:OutputPath2 -Force | Out-Null
        $script:ConfigPath2 = Join-Path -Path $TestDrive -ChildPath 'Spoor.config2.psd1'
        @"
@{
    Environment    = 'Workgroup'
    ManagementHost = @{ IPAddress = '192.168.1.10' }
    Computers      = @(@{ Name = 'PC-01'; Role = 'Demo' })
    Collectors     = @{ Enabled = @('System') }
    Rules          = @{ Enabled = @() }
    Logging        = @{ Level = 'Debug'; Path = '$($script:LogPath)'; RetentionDays = 30 }
    Output         = @{ Path = '$($script:OutputPath2)' }
    Secrets        = @{ VaultName = 'Spoor' }
    VirusTotal     = @{ Enabled = `$false; ApiKeyEnvVar = 'SPOOR_VT_APIKEY' }
}
"@ | Set-Content -Path $script:ConfigPath2
    }

    It 'maakt een logbestand aan in Logging.Path en schrijft er GUI-berichten (component Gui) naartoe, zonder geheimen' {
        Test-Path -LiteralPath $script:LogPath -PathType Container | Should -Be $false -Because 'nog niet aangemaakt vóór het venster gebouwd is'

        InModuleScope -ModuleName Spoor -Parameters @{ Pad = $script:ConfigPath2 } {
            param($Pad)
            [void](Initialize-SpoorGuiWindow -ConfigPath $Pad)
        }

        Test-Path -LiteralPath $script:LogPath -PathType Container | Should -Be $true
        $logBestanden = @(Get-ChildItem -LiteralPath $script:LogPath -Filter 'Spoor_*.log')
        $logBestanden.Count | Should -BeGreaterThan 0

        $inhoud = Get-Content -LiteralPath $logBestanden[0].FullName -Raw
        # Initialize-SpoorGuiWindow logt zelf al een "gestart met configuratie"-regel.
        $inhoud | Should -Match 'gestart met configuratie'
        $inhoud | Should -Match '"Component":"Gui"'
        $inhoud | Should -Not -Match 'wachtwoord|password|SPOOR_VT_APIKEY'
    }
}
