<#
    ECHTE klik-tests (tag 'Gui', enkel Windows): bouwt het venster (Initialize-SpoorGuiWindow)
    ZONDER het ooit te tonen, en laat knoppen echt "klikken" via RaiseEvent(ClickEvent) - net
    zoals een gebruiker dat zou doen. Dit is de regressietest voor de bug waarbij de
    hulpfuncties van de GUI (Write-SpoorGuiLog, Start-SpoorGuiAction, Update-SpoorGui*Tab, ...)
    als GENESTE functies binnen Show-SpoorConsoleWindow stonden: een klik riep dan een
    scriptblock aan dat WPF zelf los van de PowerShell-aanroepstack afvuurt, en dat scriptblock
    vond die geneste functies niet terug ("... is not recognized"). Dit bestand MOET falen op
    die oude code (elke knop faalde toen meteen), en slaagt nu omdat alle hulpfuncties echte,
    private modulefuncties zijn.

    Start-SpoorGuiAction wordt zelf gemockt om het -Action-scriptblock SYNCHROON in dit proces
    uit te voeren (in plaats van in een echte nieuwe runspace): een nieuwe runspace zou de
    publieke-functiemocks hieronder (-ModuleName Spoor) onbereikbaar maken, want ze doet zelf
    een Import-Module -Force van de ECHTE module - exact dezelfde afweging als in
    Invoke-SpoorParallelCollection.Tests.ps1 (daar met Start-ThreadJob). Dat mockt NIET de
    klik-naar-hulpfunctie-koppeling die deze test net moet bewijzen: die loopt nog altijd via de
    echte Get-SpoorGuiSelectedComputerName/Write-SpoorGuiLog/enz.
#>

BeforeDiscovery {
    $script:KanWpf = $IsWindows
}

BeforeAll {
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1') -Force

    # Unlock-SecretStore komt uit Microsoft.PowerShell.SecretStore, dat niet overal geïnstalleerd
    # is (ook niet op deze testmachine): zonder een echte (of hier: een stub-)functie met die
    # naam heeft Pester niets om te mocken ("Could not find Command"). De stub doet niets; de
    # mock hieronder (per test) vervangt haar toch.
    function global:Unlock-SecretStore {
        param([securestring]$Password)
    }
}

AfterAll {
    Remove-Item -Path 'function:global:Unlock-SecretStore' -ErrorAction SilentlyContinue
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Show-SpoorConsole - knoppen klikken echt' -Tag 'Gui' -Skip:(-not $script:KanWpf) {
    BeforeAll {
        Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms -ErrorAction Stop

        function Invoke-SpoorTestClick {
            <#
            .SYNOPSIS
                Simuleert een echte muisklik op een knop (RaiseEvent met ClickEvent), net zoals
                een gebruiker dat zou doen - geen rechtstreekse aanroep van de achterliggende
                functie.
            #>
            param([string]$Naam)
            $script:Controls[$Naam].RaiseEvent([System.Windows.RoutedEventArgs]::new([System.Windows.Controls.Button]::ClickEvent))
        }

        function Find-SpoorTestDescendant {
            <#
            .SYNOPSIS
                Zoekt recursief een afstammeling van het opgegeven type in de VISUELE boom (niet
                de logische boom: een DataGridTemplateColumn se CellTemplate-inhoud, zoals een
                CheckBox, zit enkel in de visuele boom).
            #>
            param($Parent, [type]$Type)
            if ($null -eq $Parent) { return }
            $aantal = [System.Windows.Media.VisualTreeHelper]::GetChildrenCount($Parent)
            for ($i = 0; $i -lt $aantal; $i++) {
                $kind = [System.Windows.Media.VisualTreeHelper]::GetChild($Parent, $i)
                if ($kind -is $Type) { $kind }
                Find-SpoorTestDescendant -Parent $kind -Type $Type
            }
        }

        $script:OutputPath = Join-Path -Path $TestDrive -ChildPath 'Output'
        New-Item -ItemType Directory -Path (Join-Path -Path $script:OutputPath -ChildPath 'Baselines') -Force | Out-Null
        @{ ComputerName = 'PC-01'; CreatedAtUtc = '2026-01-01T00:00:00Z'; RunId = 'r1'; ManifestSha256 = 'aaa' } |
            ConvertTo-Json | Set-Content -Path (Join-Path -Path $script:OutputPath -ChildPath 'Baselines\PC-01.json')
        @{ ComputerName = 'PC-02'; CreatedAtUtc = '2026-01-01T00:00:00Z'; RunId = 'r2'; ManifestSha256 = 'bbb' } |
            ConvertTo-Json | Set-Content -Path (Join-Path -Path $script:OutputPath -ChildPath 'Baselines\PC-02.json')

        $script:ConfigPath = Join-Path -Path $TestDrive -ChildPath 'Spoor.config.psd1'
        @"
@{
    Environment    = 'Workgroup'
    ManagementHost = @{ IPAddress = '192.168.1.10' }
    Computers      = @(
        @{ Name = 'PC-01'; Role = 'Demo' }
        @{ Name = 'PC-02'; Role = 'Demo' }
    )
    Collectors     = @{ Enabled = @('System') }
    Rules          = @{ Enabled = @() }
    Logging        = @{ Level = 'Debug'; Path = '.\Logs'; RetentionDays = 30 }
    Output         = @{ Path = '$($script:OutputPath)' }
    Secrets        = @{ VaultName = 'Spoor' }
    VirusTotal     = @{ Enabled = `$false; ApiKeyEnvVar = 'SPOOR_VT_APIKEY' }
}
"@ | Set-Content -Path $script:ConfigPath
    }

    BeforeEach {
        $global:SpoorTestAanroepen = [System.Collections.Generic.List[PSCustomObject]]::new()

        # Start-SpoorGuiAction NIET laten doen alsof ze dat niet is: ze bestaat wel degelijk
        # (en wordt dus ook getest door de andere knoppen hieronder gewoon aan te roepen), maar
        # haar ECHTE, thread-job-mechanisme wordt hier vervangen door een synchrone uitvoering
        # in dit proces (zie de WAAROM-uitleg bovenaan dit bestand): een echte Start-ThreadJob
        # zou de mocks hieronder (-ModuleName Spoor) onbereikbaar maken, want ze doet zelf een
        # Import-Module -Force van de ECHTE module.
        #
        # @(...): de echte Start-SpoorGuiAction geeft $Resultaat ALTIJD als array door (alle
        # verzamelde pipeline-items, niet enkel de laatste - zie de WAAROM-uitleg in
        # Gui.BackgroundAction.ps1), dus deze mock doet hetzelfde, anders zouden bestaande
        # OnComplete-afhandelaars die $Resultaat als array doorgeven (Where-Object/ForEach-Object)
        # hier iets anders krijgen dan in de echte GUI.
        Mock -ModuleName Spoor -CommandName Start-SpoorGuiAction -MockWith {
            $resultaat = $null
            $fout = $null
            try {
                $resultaat = @(& $Action @ArgumentList)
            } catch {
                $fout = $_
            }
            if ($OnComplete) { & $OnComplete $resultaat $fout }
        }

        # Geen echte WPF-dialogen tijdens de test (die zouden blijven hangen tot een mens ze
        # sluit): de kluisdialoog en bevestigingsdialoog worden hier gesimuleerd alsof de
        # gebruiker het wachtwoord intikt / op Ja klikt.
        Mock -ModuleName Spoor -CommandName Show-SpoorGuiVaultPasswordDialog -MockWith {
            ConvertTo-SecureString -String 'test-wachtwoord' -AsPlainText -Force
        }
        Mock -ModuleName Spoor -CommandName Confirm-SpoorGuiAction -MockWith { $true }
        Mock -ModuleName Spoor -CommandName Show-SpoorGuiMessage -MockWith { }
        Mock -ModuleName Spoor -CommandName Unlock-SecretStore -MockWith { }

        Mock -ModuleName Spoor -CommandName Test-SpoorPrerequisite -MockWith {
            $global:SpoorTestAanroepen.Add([PSCustomObject]@{ Functie = 'Test-SpoorPrerequisite'; ComputerName = @() })
            [PSCustomObject]@{ Name = 'PowerShell'; Status = 'OK'; Detail = ''; Fix = '' }
        }
        Mock -ModuleName Spoor -CommandName Test-SpoorConnection -MockWith {
            $global:SpoorTestAanroepen.Add([PSCustomObject]@{ Functie = 'Test-SpoorConnection'; ComputerName = @($ComputerName) })
            foreach ($naam in $ComputerName) {
                [PSCustomObject]@{ ComputerName = $naam; Status = 'OK'; PortOpen = $true; SessionOk = $true; IsAdmin = $true; Message = '' }
            }
        }
        Mock -ModuleName Spoor -CommandName Get-SpoorLoggingStatus -MockWith {
            $global:SpoorTestAanroepen.Add([PSCustomObject]@{ Functie = 'Get-SpoorLoggingStatus'; ComputerName = @($ComputerName) })
            foreach ($naam in $ComputerName) {
                [PSCustomObject]@{ ComputerName = $naam; Status = 'OK'; Message = '' }
            }
        }
        Mock -ModuleName Spoor -CommandName Enable-SpoorLogging -MockWith {
            $global:SpoorTestAanroepen.Add([PSCustomObject]@{ Functie = 'Enable-SpoorLogging'; ComputerName = @($ComputerName) })
        }
        Mock -ModuleName Spoor -CommandName Disable-SpoorLogging -MockWith {
            $global:SpoorTestAanroepen.Add([PSCustomObject]@{ Functie = 'Disable-SpoorLogging'; ComputerName = @($ComputerName) })
        }
        Mock -ModuleName Spoor -CommandName New-SpoorBaseline -MockWith {
            $global:SpoorTestAanroepen.Add([PSCustomObject]@{ Functie = 'New-SpoorBaseline'; ComputerName = @($ComputerName) })
        }
        Mock -ModuleName Spoor -CommandName Invoke-SpoorCollection -MockWith {
            $global:SpoorTestAanroepen.Add([PSCustomObject]@{ Functie = 'Invoke-SpoorCollection'; ComputerName = @($ComputerName) })
            [PSCustomObject]@{
                Path    = (Join-Path -Path $script:OutputPath -ChildPath 'Collections\20260101-000000_test')
                Results = @($ComputerName | ForEach-Object { [PSCustomObject]@{ ComputerName = $_; Status = 'OK'; Collector = 'System'; DurationMs = 10; Message = '' } })
            }
        }
        Mock -ModuleName Spoor -CommandName Get-SpoorContainmentStatus -MockWith {
            $global:SpoorTestAanroepen.Add([PSCustomObject]@{ Functie = 'Get-SpoorContainmentStatus'; ComputerName = @($ComputerName) })
            foreach ($naam in $ComputerName) {
                [PSCustomObject]@{ ComputerName = $naam; Status = 'OK'; IsIsolated = $false; IsolatedAtUtc = $null; IsolatedBy = ''; Message = '' }
            }
        }
        Mock -ModuleName Spoor -CommandName Invoke-SpoorContainment -MockWith {
            $global:SpoorTestAanroepen.Add([PSCustomObject]@{ Functie = 'Invoke-SpoorContainment'; ComputerName = @($ComputerName) })
        }
        Mock -ModuleName Spoor -CommandName Undo-SpoorContainment -MockWith {
            $global:SpoorTestAanroepen.Add([PSCustomObject]@{ Functie = 'Undo-SpoorContainment'; ComputerName = @($ComputerName) })
        }
        Mock -ModuleName Spoor -CommandName Register-SpoorClient -MockWith {
            $global:SpoorTestAanroepen.Add([PSCustomObject]@{ Functie = 'Register-SpoorClient'; ComputerName = @($ComputerName) })
        }
        Mock -ModuleName Spoor -CommandName Unregister-SpoorClient -MockWith {
            $global:SpoorTestAanroepen.Add([PSCustomObject]@{ Functie = 'Unregister-SpoorClient'; ComputerName = @($ComputerName) })
        }
        Mock -ModuleName Spoor -CommandName New-SpoorClientPackage -MockWith {
            $global:SpoorTestAanroepen.Add([PSCustomObject]@{ Functie = 'New-SpoorClientPackage'; ComputerName = @() })
        }
        Mock -ModuleName Spoor -CommandName Test-SpoorEvidencePackage -MockWith {
            $global:SpoorTestAanroepen.Add([PSCustomObject]@{ Functie = 'Test-SpoorEvidencePackage'; ComputerName = @() })
            [PSCustomObject]@{ IsIntact = $true; Summary = 'OK' }
        }

        # [void](...): Initialize-SpoorGuiWindow geeft het venster zelf terug ([OutputType]); zonder
        # [void] zou dat venster ÉÉN als deze hashtable in de pipeline van dit scriptblock belanden,
        # en zou $script:Controls hieronder het VENSTER worden in plaats van de controls-hashtable.
        $script:Controls = InModuleScope -ModuleName Spoor -Parameters @{ Pad = $script:ConfigPath } {
            param($Pad)
            [void](Initialize-SpoorGuiWindow -ConfigPath $Pad)
            $script:SpoorGui.Controls
        }
    }

    AfterEach {
        Remove-Variable -Name SpoorTestAanroepen -Scope Global -ErrorAction SilentlyContinue
    }

    It 'bouwt het venster zonder fouten (de oorspronkelijke bug gooide hier al "is not recognized")' {
        $script:Controls | Should -Not -BeNullOrEmpty
        $script:Controls.BtnTakeBaseline | Should -Not -BeNullOrEmpty
    }

    It 'BtnCheckAll roept Test-SpoorPrerequisite EN Test-SpoorConnection aan voor de aangevinkte pc''s' {
        { Invoke-SpoorTestClick -Naam 'BtnCheckAll' } | Should -Not -Throw
        $global:SpoorTestAanroepen.Functie | Should -Contain 'Test-SpoorPrerequisite'
        $aanroep = $global:SpoorTestAanroepen | Where-Object Functie -EQ 'Test-SpoorConnection'
        @($aanroep.ComputerName) | Sort-Object | Should -Be @('PC-01', 'PC-02')
    }

    It 'BtnCheckAll ontgrendelt eerst de kluis (Request-SpoorGuiVaultUnlock) VOOR Test-SpoorConnection, want die heeft credentials nodig' {
        { Invoke-SpoorTestClick -Naam 'BtnCheckAll' } | Should -Not -Throw
        # Request-SpoorGuiVaultUnlock zelf draait echt (niet gemockt); Show-SpoorGuiVaultPasswordDialog
        # (haar enige WPF-afhankelijkheid) is wel gemockt - een aanroep daarvan bewijst dus dat de
        # kluis-ontgrendeling echt geprobeerd werd, vóór de achtergrondactie (die Test-SpoorConnection
        # aanroept) synchroon gemockt wordt uitgevoerd.
        Should -Invoke -ModuleName Spoor -CommandName Show-SpoorGuiVaultPasswordDialog -Times 1
        $global:SpoorTestAanroepen.Functie | Should -Contain 'Test-SpoorConnection'
    }

    It 'BtnRefreshBaseline/TabBaseline tonen de bestaande Baselines\*.json (regel ~903 in het bugrapport)' {
        { Invoke-SpoorTestClick -Naam 'BtnRefreshBaseline' } | Should -Not -Throw
        $rijen = @($script:Controls.DgBaseline.ItemsSource)
        $rijen.Count | Should -Be 2
        $rijen.ComputerName | Sort-Object | Should -Be @('PC-01', 'PC-02')
        $script:Controls.TxtBaselineEmpty.Visibility | Should -Be 'Collapsed'
    }

    It 'BtnTakeBaseline roept New-SpoorBaseline aan voor de aangevinkte pc''s (regel ~906-907 in het bugrapport)' {
        { Invoke-SpoorTestClick -Naam 'BtnTakeBaseline' } | Should -Not -Throw
        $aanroep = $global:SpoorTestAanroepen | Where-Object Functie -EQ 'New-SpoorBaseline'
        $aanroep | Should -Not -BeNullOrEmpty
        @($aanroep.ComputerName) | Sort-Object | Should -Be @('PC-01', 'PC-02')
    }

    It 'BtnRefreshLogging roept Get-SpoorLoggingStatus aan' {
        { Invoke-SpoorTestClick -Naam 'BtnRefreshLogging' } | Should -Not -Throw
        $global:SpoorTestAanroepen.Functie | Should -Contain 'Get-SpoorLoggingStatus'
        $rijen = @($script:Controls.DgLogging.ItemsSource)
        $rijen.Count | Should -Be 2
    }

    It 'BtnEnableLogging roept Enable-SpoorLogging aan voor de aangevinkte pc''s ("Logging aanzetten" uit het bugrapport)' {
        { Invoke-SpoorTestClick -Naam 'BtnEnableLogging' } | Should -Not -Throw
        $aanroep = $global:SpoorTestAanroepen | Where-Object Functie -EQ 'Enable-SpoorLogging'
        $aanroep | Should -Not -BeNullOrEmpty
        @($aanroep.ComputerName) | Sort-Object | Should -Be @('PC-01', 'PC-02')
    }

    It 'BtnDisableLogging vraagt eerst bevestiging en roept dan Disable-SpoorLogging aan' {
        { Invoke-SpoorTestClick -Naam 'BtnDisableLogging' } | Should -Not -Throw
        Should -Invoke -ModuleName Spoor -CommandName Confirm-SpoorGuiAction -Times 1
        $global:SpoorTestAanroepen.Functie | Should -Contain 'Disable-SpoorLogging'
    }

    It 'BtnStartCollection roept Invoke-SpoorCollection aan met de aangevinkte collectors' {
        { Invoke-SpoorTestClick -Naam 'BtnStartCollection' } | Should -Not -Throw
        $aanroep = $global:SpoorTestAanroepen | Where-Object Functie -EQ 'Invoke-SpoorCollection'
        $aanroep | Should -Not -BeNullOrEmpty
        $rijen = @($script:Controls.DgCollectionProgress.ItemsSource)
        $rijen.Count | Should -Be 2
    }

    It 'PC-02 uitvinken bovenaan geeft enkel PC-01 door aan Logging/Baseline/Verzamelen (punt c)' {
        # Bevestigt dat de pc-vinkjes bovenaan (LstComputers) écht een DEELselectie doorgeven aan
        # deze tabbladen, en niet stilzwijgend toch alle pc's gebruiken.
        ($script:Controls.LstComputers.ItemsSource | Where-Object Name -EQ 'PC-02').IsChecked = $false

        { Invoke-SpoorTestClick -Naam 'BtnEnableLogging' } | Should -Not -Throw
        @(($global:SpoorTestAanroepen | Where-Object Functie -EQ 'Enable-SpoorLogging').ComputerName) | Should -Be @('PC-01')

        { Invoke-SpoorTestClick -Naam 'BtnTakeBaseline' } | Should -Not -Throw
        @(($global:SpoorTestAanroepen | Where-Object Functie -EQ 'New-SpoorBaseline').ComputerName) | Should -Be @('PC-01')

        { Invoke-SpoorTestClick -Naam 'BtnStartCollection' } | Should -Not -Throw
        @(($global:SpoorTestAanroepen | Where-Object Functie -EQ 'Invoke-SpoorCollection').ComputerName) | Should -Be @('PC-01')
    }

    It 'BtnRefreshContainment/BtnIsolate/BtnLiftContainment roepen de juiste functies aan, voor de AANGEVINKTE rij(en) in de tabel' {
        { Invoke-SpoorTestClick -Naam 'BtnRefreshContainment' } | Should -Not -Throw
        $global:SpoorTestAanroepen.Functie | Should -Contain 'Get-SpoorContainmentStatus'
        # Standaard staat niets aangevinkt in de tabel zelf (punt "quarantaine per pc") - enkel
        # voor DEZE test alle rijen aanvinken, om het bestaande, algemene gedrag te bevestigen.
        foreach ($rij in @($script:Controls.DgContainment.ItemsSource)) { $rij.IsChecked = $true }

        $script:Controls.TxtIsolateReason.Text = 'Test: verdacht gedrag'
        { Invoke-SpoorTestClick -Naam 'BtnIsolate' } | Should -Not -Throw
        $global:SpoorTestAanroepen.Functie | Should -Contain 'Invoke-SpoorContainment'

        # Isoleren vernieuwt de tabel nadien zelf (Update-SpoorGuiContainment): de vinkjes staan
        # dan weer allemaal uit (standaardgedrag, zie hierboven), dus opnieuw aanvinken.
        foreach ($rij in @($script:Controls.DgContainment.ItemsSource)) { $rij.IsChecked = $true }
        { Invoke-SpoorTestClick -Naam 'BtnLiftContainment' } | Should -Not -Throw
        $global:SpoorTestAanroepen.Functie | Should -Contain 'Undo-SpoorContainment'
    }

    It 'BtnIsolate: niets aangevinkt in de tabel geeft een melding en roept Invoke-SpoorContainment NIET aan' {
        { Invoke-SpoorTestClick -Naam 'BtnRefreshContainment' } | Should -Not -Throw
        @($script:Controls.DgContainment.ItemsSource).IsChecked | Should -Not -Contain $true -Because 'standaard staat niets aangevinkt in de tabel'

        $script:Controls.TxtIsolateReason.Text = 'Test: verdacht gedrag'
        { Invoke-SpoorTestClick -Naam 'BtnIsolate' } | Should -Not -Throw
        $global:SpoorTestAanroepen.Functie | Should -Not -Contain 'Invoke-SpoorContainment'
        Should -Invoke -ModuleName Spoor -CommandName Show-SpoorGuiMessage -Times 1 -Exactly -ParameterFilter { $Icon -eq 'Warning' }
    }

    It 'BtnIsolate: enkel PC-01 aangevinkt in de tabel isoleert UITSLUITEND PC-01, ook al staan beide pc-vinkjes bovenaan aan (punt "quarantaine per pc")' {
        # REGRESSIETEST: Isoleren/Opheffen gebruikten voorheen Get-SpoorGuiSelectedComputerName
        # (de pc-vinkjes BOVENAAN, LstComputers) in plaats van de tabel zelf - die stonden hier
        # standaard allebei aan, dus Isoleren raakte altijd BEIDE pc's, ongeacht wat de gebruiker
        # in de tabel probeerde te kiezen.
        { Invoke-SpoorTestClick -Naam 'BtnRefreshContainment' } | Should -Not -Throw
        @($script:Controls.LstComputers.ItemsSource).IsChecked | Should -Not -Contain $false -Because 'de pc-vinkjes bovenaan staan hier allebei aan'

        ($script:Controls.DgContainment.ItemsSource | Where-Object ComputerName -EQ 'PC-01').IsChecked = $true

        $script:Controls.TxtIsolateReason.Text = 'Test: verdacht gedrag'
        { Invoke-SpoorTestClick -Naam 'BtnIsolate' } | Should -Not -Throw
        $aanroep = $global:SpoorTestAanroepen | Where-Object Functie -EQ 'Invoke-SpoorContainment'
        $aanroep | Should -Not -BeNullOrEmpty
        @($aanroep.ComputerName) | Should -Be @('PC-01')
    }

    It 'een ECHTE klik op het "Kiezen"-vinkje in DgContainment (via de gerenderde CheckBox, niet rechtstreeks op het object) werkt door tot Isoleren' {
        # REGRESSIETEST: PC-01 stond in de ECHTE GUI zichtbaar aangevinkt, maar Isoleren zei toch
        # "Vink minstens één pc aan" - de vorige tests zetten IsChecked rechtstreeks op het
        # PSCustomObject (gaat LANGS de WPF-binding heen) en konden dit daarom niet opmerken. De
        # binding (CheckBox.IsChecked, TwoWay) in een DataGridTemplateColumn schreef zonder
        # UpdateSourceTrigger=PropertyChanged niet terug naar de bron: het vinkje stond enkel
        # VISUEEL aan, het onderliggende item bleef IsChecked = $false. Deze test zoekt de
        # ECHTE, door WPF gegenereerde CheckBox op in de visuele boom (Measure/Arrange/
        # UpdateLayout forceert het renderen, zonder het venster ooit te tonen) en "klikt" daar
        # rechtstreeks op, exact zoals een gebruiker dat zou doen.
        { Invoke-SpoorTestClick -Naam 'BtnRefreshContainment' } | Should -Not -Throw

        $script:Controls.DgContainment.Measure([System.Windows.Size]::new(800, 600))
        $script:Controls.DgContainment.Arrange([System.Windows.Rect]::new(0, 0, 800, 600))
        $script:Controls.DgContainment.UpdateLayout()

        $rijPc01 = $script:Controls.DgContainment.ItemsSource | Where-Object ComputerName -EQ 'PC-01'
        $container = $script:Controls.DgContainment.ItemContainerGenerator.ContainerFromItem($rijPc01)
        $container | Should -Not -BeNullOrEmpty -Because 'de rij moet echt gerenderd zijn (DataGridRow-container)'

        $checkBoxen = @(Find-SpoorTestDescendant -Parent $container -Type ([System.Windows.Controls.CheckBox]))
        $checkBoxen.Count | Should -BeGreaterThan 0 -Because 'de "Kiezen"-kolom moet een echte CheckBox gerenderd hebben'
        $checkBoxen[0].IsChecked = $true

        $rijPc01.IsChecked | Should -Be $true -Because 'de binding moet terugschrijven naar het item, niet enkel visueel aanvinken'
        $selectie = InModuleScope -ModuleName Spoor { Get-SpoorGuiSelectedContainmentComputerName }
        $selectie | Should -Be 'PC-01'

        $script:Controls.TxtIsolateReason.Text = 'Test: verdacht gedrag'
        { Invoke-SpoorTestClick -Naam 'BtnIsolate' } | Should -Not -Throw
        $aanroep = $global:SpoorTestAanroepen | Where-Object Functie -EQ 'Invoke-SpoorContainment'
        $aanroep | Should -Not -BeNullOrEmpty -Because 'anders zou dit, net als de bugmelding, "Vink minstens één pc aan" tonen'
        @($aanroep.ComputerName) | Should -Be @('PC-01')
    }

    It 'BtnCheckEvidence roept Test-SpoorEvidencePackage aan nadat een run gekozen is' {
        InModuleScope -ModuleName Spoor { $script:SpoorGui.SelectedRun = 'C:\nep\run' }
        { Invoke-SpoorTestClick -Naam 'BtnCheckEvidence' } | Should -Not -Throw
        $global:SpoorTestAanroepen.Functie | Should -Contain 'Test-SpoorEvidencePackage'
    }

    It 'BtnUnregisterClient vraagt eerst bevestiging en roept dan Unregister-SpoorClient aan voor elke aangevinkte pc' {
        { Invoke-SpoorTestClick -Naam 'BtnUnregisterClient' } | Should -Not -Throw
        $aanroepen = @($global:SpoorTestAanroepen | Where-Object Functie -EQ 'Unregister-SpoorClient')
        $aanroepen.Count | Should -Be 2
    }

    It 'BtnSetVirusTotalKey/BtnClearVirusTotalKey wijzigen de omgevingsvariabele zonder dialoog' {
        $omgevingsvariabele = 'SPOOR_VT_APIKEY_TEST'
        InModuleScope -ModuleName Spoor -Parameters @{ Naam = $omgevingsvariabele } { param($Naam) $script:SpoorGui.Config.VirusTotal.ApiKeyEnvVar = $Naam }
        $script:Controls.PwdVirusTotalKey.Password = 'geheime-sleutel'
        { Invoke-SpoorTestClick -Naam 'BtnSetVirusTotalKey' } | Should -Not -Throw
        [System.Environment]::GetEnvironmentVariable($omgevingsvariabele, [System.EnvironmentVariableTarget]::Process) | Should -Be 'geheime-sleutel'

        { Invoke-SpoorTestClick -Naam 'BtnClearVirusTotalKey' } | Should -Not -Throw
        [System.Environment]::GetEnvironmentVariable($omgevingsvariabele, [System.EnvironmentVariableTarget]::Process) | Should -BeNullOrEmpty
    }

    It 'het KIEZEN van het tabblad Quarantaine vernieuwt de status, maar een selectie BINNENIN dat tabblad (bv. DgContainment) niet nogmaals' {
        # REGRESSIETEST voor punt 1: TabItem.GotFocus (de oude aanpak, zie Initialize-
        # SpoorGuiQuarantaineTab in eerdere versies) borrelde ook op bij een gebeurtenis van een
        # KIND-element, niet enkel bij het kiezen van het tabblad zelf - elke klik in het Reden-
        # veld startte zo een nieuwe Get-SpoorContainmentStatus-aanroep. TabControl.
        # SelectionChanged (de nieuwe aanpak, zie Initialize-SpoorGuiTabSwitching) bubbelt
        # evenzeer op: een DataGrid/ListBox/ComboBox ergens binnenin een tabblad roept ook zelf
        # een SelectionChanged op. Hier nagebootst met DgContainment, dat al gevuld is na het
        # kiezen van het tabblad (via de mock van Get-SpoorContainmentStatus hierboven).
        InModuleScope -ModuleName Spoor { $script:SpoorGui.Controls.TabHoofd.SelectedItem = $script:SpoorGui.Controls.TabQuarantaine }
        $aantalNaTabwissel = @($global:SpoorTestAanroepen | Where-Object Functie -EQ 'Get-SpoorContainmentStatus').Count
        $aantalNaTabwissel | Should -Be 1 -Because 'het kiezen van het tabblad zelf moet de status wel vernieuwen'
        @($script:Controls.DgContainment.ItemsSource).Count | Should -BeGreaterThan 0 -Because 'anders kan deze test SelectedIndex niet zinvol zetten'

        $script:Controls.DgContainment.SelectedIndex = 0
        @($global:SpoorTestAanroepen | Where-Object Functie -EQ 'Get-SpoorContainmentStatus').Count | Should -Be $aantalNaTabwissel -Because 'een selectie BINNENIN het tabblad mag de status niet opnieuw ophalen'
    }

    It 'het KIEZEN van het tabblad Baseline vernieuwt de tabel, maar een selectie in DgBaseline niet nogmaals' {
        InModuleScope -ModuleName Spoor { $script:SpoorGui.Controls.TabHoofd.SelectedItem = $script:SpoorGui.Controls.TabBaseline }
        @($script:Controls.DgBaseline.ItemsSource).Count | Should -Be 2

        Mock -ModuleName Spoor -CommandName Get-Content
        $script:Controls.DgBaseline.SelectedIndex = 0
        Should -Invoke -ModuleName Spoor -CommandName Get-Content -Times 0 -Because 'een selectie BINNENIN het tabblad mag Update-SpoorGuiBaselineTab niet opnieuw aanroepen'
    }

    It 'Update-SpoorGuiRunList bewaart de gekozen run bij een vernieuwing' {
        # REGRESSIETEST voor punt 1: elke vernieuwing van LstRuns verving ItemsSource, waardoor
        # de gekozen run verloren ging en de bevindingentabel leeg bleef ("Rapport openen" zei
        # dan "Kies eerst een run").
        $collectionsPad = Join-Path -Path $script:OutputPath -ChildPath 'Collections'
        New-Item -ItemType Directory -Path (Join-Path -Path $collectionsPad -ChildPath '20260101-000000_aaa') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path -Path $collectionsPad -ChildPath '20260102-000000_bbb') -Force | Out-Null

        InModuleScope -ModuleName Spoor { Update-SpoorGuiRunList }
        $script:Controls.LstRuns.SelectedItem = '20260101-000000_aaa'

        InModuleScope -ModuleName Spoor { Update-SpoorGuiRunList }
        $script:Controls.LstRuns.SelectedItem | Should -Be '20260101-000000_aaa'
    }
}
