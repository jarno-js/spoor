<#
    Smoke-test (tag 'Gui'): laadt de XAML van Show-SpoorConsole en controleert dat elke
    benoemde control bestaat. Toont het venster NOOIT (geen .Show()/.ShowDialog()): dat zou
    deze testrun laten hangen op een niet-interactieve CI-/testmachine.
#>

BeforeDiscovery {
    $script:KanWpf = $IsWindows
}

Describe 'SpoorConsole.xaml' -Tag 'Gui' -Skip:(-not $script:KanWpf) {
    BeforeAll {
        Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
        $script:XamlPath = Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Gui\SpoorConsole.xaml'
    }

    It 'bestaat' {
        Test-Path -LiteralPath $script:XamlPath -PathType Leaf | Should -Be $true
    }

    It 'laadt zonder fout met XamlReader' {
        $xamlTekst = Get-Content -LiteralPath $script:XamlPath -Raw
        [xml]$xamlXml = $xamlTekst
        $reader = [System.Xml.XmlNodeReader]::new($xamlXml)
        { $script:Venster = [System.Windows.Markup.XamlReader]::Load($reader) } | Should -Not -Throw
        $script:Venster | Should -Not -BeNullOrEmpty
        $script:Venster.GetType().Name | Should -Be 'Window'
    }

    It 'wordt NOOIT getoond door deze test (geen Show/ShowDialog-aanroep in dit bestand)' {
        $tokens = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($PSCommandPath, [ref]$tokens, [ref]$null)
        $tokens | Where-Object { $_.Text -in @('Show', 'ShowDialog') } | Should -BeNullOrEmpty
    }

    Context 'benoemde controls' {
        BeforeAll {
            $xamlTekst = Get-Content -LiteralPath $script:XamlPath -Raw
            [xml]$xamlXml = $xamlTekst
            $reader = [System.Xml.XmlNodeReader]::new($xamlXml)
            $script:Venster = [System.Windows.Markup.XamlReader]::Load($reader)
        }

        It 'vindt <Naam>' -ForEach @(
            # Bovenaan: configbestand en pc-lijst
            @{ Naam = 'TxtConfigPath' }, @{ Naam = 'BtnChangeConfig' }, @{ Naam = 'LstComputers' }
            @{ Naam = 'BtnSelectAllComputers' }, @{ Naam = 'BtnSelectNoComputers' }
            # Tabbladen zelf
            @{ Naam = 'TabHoofd' }, @{ Naam = 'TabStatus' }, @{ Naam = 'TabNetwerk' }, @{ Naam = 'TabLogging' }
            @{ Naam = 'TabBaseline' }, @{ Naam = 'TabVerzamelen' }, @{ Naam = 'TabBevindingen' }
            @{ Naam = 'TabQuarantaine' }, @{ Naam = 'TabBeheer' }
            # 1. Status
            @{ Naam = 'BtnCheckAll' }, @{ Naam = 'DgPrerequisite' }, @{ Naam = 'TxtPrerequisiteEmpty' }
            @{ Naam = 'DgConnection' }, @{ Naam = 'TxtConnectionEmpty' }
            # 2. Netwerk
            @{ Naam = 'TxtManagementIp' }, @{ Naam = 'BtnChangeManagementIp' }, @{ Naam = 'LstLocalAddresses' }
            @{ Naam = 'TxtManagementWarning' }, @{ Naam = 'BtnReOnboard' }, @{ Naam = 'DgClientRegistrations' }
            @{ Naam = 'TxtRegistrationsEmpty' }
            # 3. Logging
            @{ Naam = 'BtnRefreshLogging' }, @{ Naam = 'BtnEnableLogging' }, @{ Naam = 'BtnDisableLogging' }
            @{ Naam = 'DgLogging' }, @{ Naam = 'TxtLoggingEmpty' }
            # 4. Baseline
            @{ Naam = 'BtnRefreshBaseline' }, @{ Naam = 'BtnTakeBaseline' }, @{ Naam = 'DgBaseline' }
            @{ Naam = 'TxtBaselineEmpty' }
            # 5. Verzamelen
            @{ Naam = 'LstCollectors' }, @{ Naam = 'ChkNoVirusTotal' }, @{ Naam = 'ChkNoBaselineCompare' }
            @{ Naam = 'BtnStartCollection' }, @{ Naam = 'DgCollectionProgress' }, @{ Naam = 'TxtCollectionEmpty' }
            # 6. Bevindingen
            @{ Naam = 'BtnRefreshRuns' }, @{ Naam = 'LstRuns' }, @{ Naam = 'TxtRunsEmpty' }
            @{ Naam = 'BtnOpenReport' }, @{ Naam = 'BtnCheckEvidence' }, @{ Naam = 'BtnOpenRunFolder' }
            @{ Naam = 'DgFindings' }, @{ Naam = 'TxtFindingsEmpty' }, @{ Naam = 'TxtFindingDetail' }
            # 7. Quarantaine
            @{ Naam = 'BtnRefreshContainment' }, @{ Naam = 'DgContainment' }, @{ Naam = 'TxtContainmentEmpty' }
            @{ Naam = 'TxtIsolateReason' }, @{ Naam = 'BtnIsolate' }, @{ Naam = 'BtnLiftContainment' }
            # 8. Beheer
            @{ Naam = 'PwdVirusTotalKey' }, @{ Naam = 'BtnSetVirusTotalKey' }, @{ Naam = 'BtnClearVirusTotalKey' }
            @{ Naam = 'TxtPackageDestination' }, @{ Naam = 'BtnBrowsePackageDestination' }, @{ Naam = 'BtnCreateClientPackage' }
            @{ Naam = 'TxtRegistrationPath' }, @{ Naam = 'BtnBrowseRegistrationPath' }, @{ Naam = 'BtnRegisterClient' }
            @{ Naam = 'BtnUnregisterClient' }, @{ Naam = 'ChkTestsIncludeIntegration' }, @{ Naam = 'BtnRunTests' }
            # Log en statusbalk
            @{ Naam = 'TxtLog' }, @{ Naam = 'BtnCopyLog' }, @{ Naam = 'TxtStatusBar' }, @{ Naam = 'PbBezig' }
            @{ Naam = 'BtnCancelAction' }
        ) {
            $script:Venster.FindName($Naam) | Should -Not -BeNullOrEmpty
        }
    }

    Context 'TxtFindingsEmpty blijft altijd zichtbaar (punt 1)' {
        BeforeAll {
            $xamlTekst = Get-Content -LiteralPath $script:XamlPath -Raw
            [xml]$xamlXml = $xamlTekst
            $reader = [System.Xml.XmlNodeReader]::new($xamlXml)
            $script:Venster = [System.Windows.Markup.XamlReader]::Load($reader)
        }

        It 'staat in een Grid-rij met Height="Auto" (niet langer onder een DataGrid met vaste Height in een StackPanel)' {
            # REGRESSIETEST: met een StackPanel en een DataGrid met een VASTE Height="340" viel
            # TxtFindingsEmpty (erna) buiten beeld zodra het venster niet hoog genoeg was - een
            # StackPanel-kind krijgt altijd zijn natuurlijke hoogte, ongeacht de beschikbare
            # ruimte. Een Grid-rij met Height="Auto" blijft daarentegen ALTIJD haar volledige,
            # natuurlijke hoogte behouden, ongeacht hoeveel ruimte de andere rijen ("*") krijgen.
            $txtFindingsEmpty = $script:Venster.FindName('TxtFindingsEmpty')
            $ouder = [System.Windows.Media.VisualTreeHelper]::GetParent($txtFindingsEmpty)
            $ouder | Should -BeOfType ([System.Windows.Controls.Grid])
            $ouder.GetType().Name | Should -Not -Be 'StackPanel'

            $rijIndex = [System.Windows.Controls.Grid]::GetRow($txtFindingsEmpty)
            $ouder.RowDefinitions[$rijIndex].Height.GridUnitType | Should -Be ([System.Windows.GridUnitType]::Auto)
        }

        It 'DgFindings zit in dezelfde Grid, op een andere rij dan TxtFindingsEmpty' {
            $dgFindings = $script:Venster.FindName('DgFindings')
            $txtFindingsEmpty = $script:Venster.FindName('TxtFindingsEmpty')
            $ouderDg = [System.Windows.Media.VisualTreeHelper]::GetParent($dgFindings)
            $ouderTxt = [System.Windows.Media.VisualTreeHelper]::GetParent($txtFindingsEmpty)
            [object]::ReferenceEquals($ouderDg, $ouderTxt) | Should -Be $true
            [System.Windows.Controls.Grid]::GetRow($dgFindings) | Should -Not -Be ([System.Windows.Controls.Grid]::GetRow($txtFindingsEmpty))
        }
    }
}
