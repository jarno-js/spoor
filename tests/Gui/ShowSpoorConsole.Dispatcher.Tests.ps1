<#
    REGRESSIETEST (tag 'Gui', enkel Windows) voor de bug: Start-SpoorGuiAction's DispatcherTimer-
    Tick-handler gebruikte .GetNewClosure(), wat het scriptblock aan een NIEUWE, geïsoleerde
    dynamische module bindt waarin Write-SpoorGuiLog/Set-SpoorGuiBusy (private Spoor-functies)
    niet bestaan (zie GetNewClosure.Proof.Tests.ps1). Op de laptop verscheen daardoor NA "Alles
    controleren" NOOIT een logregel of resultaat (>80 s): de Tick faalde stil bij elke tik, de
    actie leek daardoor nooit klaar.

    In tegenstelling tot ShowSpoorConsole.Clicks.Tests.ps1 (dat Start-SpoorGuiAction zelf MOCKT om
    synchroon te draaien) roept DIT bestand de ECHTE Start-SpoorGuiAction aan, met een ECHTE
    DispatcherTimer. Een WPF-venster verwerkt zijn DispatcherTimer-tikken normaal enkel binnenin
    Window.ShowDialog()'s eigen boodschappenlus; om de Tick toch te laten afgaan zonder het venster
    te tonen, pompt deze test de Dispatcher zelf met een DispatcherFrame (Dispatcher.PushFrame),
    met een harde timeout zodat een falende test niet blijft hangen.

    Dit bestand MOET falen op de oude .GetNewClosure()-vorm van de Tick-handler (tijdelijk
    gereproduceerd en teruggedraaid tijdens het schrijven van deze test, zie de PR-commentaar).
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
                $frame = [System.Windows.Threading.DispatcherFrame]::new()
                $deadline = [datetime]::UtcNow.AddSeconds($TimeoutSeconds)
                $bewakingstimer = [System.Windows.Threading.DispatcherTimer]::new()
                $bewakingstimer.Interval = [timespan]::FromMilliseconds(20)
                $bewakingstimer.Add_Tick({
                        param($sender, $e)
                        if ((& $ConditieGereed) -or [datetime]::UtcNow -ge $deadline) {
                            $sender.Stop()
                            $frame.Continue = $false
                        }
                    }.GetNewClosure())
                # .GetNewClosure() hierboven mag: deze bewakingstimer-tik roept GEEN private
                # Spoor-functie aan, enkel $ConditieGereed/$deadline/$frame - lokale variabelen van
                # DEZE testhulpfunctie (zie Gui.Dialogs.ps1 voor hetzelfde toegestane gebruik).
                $bewakingstimer.Start()
                [System.Windows.Threading.Dispatcher]::PushFrame($frame)
                $bewakingstimer.Stop()
            } finally {
                $dispatcher.remove_UnhandledException($handler)
            }

            return $onverwachteFouten
        }
    }

    It 'een echte achtergrondactie meldt een logregel EN roept OnComplete aan (faalt op de oude .GetNewClosure()-Tick)' {
        $script:Controls = InModuleScope -ModuleName Spoor -Parameters @{ Pad = $script:ConfigPath } {
            param($Pad)
            [void](Initialize-SpoorGuiWindow -ConfigPath $Pad)
            $script:SpoorGui.Controls
        }

        $global:SpoorTestOnCompleteAangeroepen = $false
        $global:SpoorTestOnCompleteResultaat = $null
        $global:SpoorTestOnCompleteFout = $null

        InModuleScope -ModuleName Spoor {
            Start-SpoorGuiAction -BusyText 'Testactie...' -Action {
                param($Log)
                & $Log 'actie-logregel-123'
                'actie-resultaat-456'
            } -OnComplete {
                param($Resultaat, $Fout)
                $global:SpoorTestOnCompleteAangeroepen = $true
                $global:SpoorTestOnCompleteResultaat = $Resultaat
                $global:SpoorTestOnCompleteFout = $Fout
            }
        }

        $onverwachteFouten = Invoke-SpoorTestDispatcherPump -TimeoutSeconds 10 -ConditieGereed { $global:SpoorTestOnCompleteAangeroepen }

        $onverwachteFouten | Should -BeNullOrEmpty -Because 'de Tick-handler mag nooit "is not recognized" (of enige andere fout) gooien'
        $global:SpoorTestOnCompleteAangeroepen | Should -Be $true -Because 'OnComplete moet uiteindelijk aangeroepen worden; bij de oude .GetNewClosure()-Tick gebeurde dat nooit (>80s niets op de laptop)'
        $global:SpoorTestOnCompleteFout | Should -BeNullOrEmpty
        $global:SpoorTestOnCompleteResultaat | Should -Be 'actie-resultaat-456'
        $script:Controls.TxtLog.Text | Should -Match 'actie-logregel-123'

        Remove-Variable -Name SpoorTestOnCompleteAangeroepen, SpoorTestOnCompleteResultaat, SpoorTestOnCompleteFout -Scope Global -ErrorAction SilentlyContinue
    }
}
