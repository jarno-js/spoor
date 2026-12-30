BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '..\Helpers\SpoorTestHelpers.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '..\Helpers\SpoorRunHelpers.ps1')
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1') -Force

    $script:Malware = 'C:\Users\Jan\AppData\Local\Temp\updater.exe'

    # Een run met een niet-ondertekende autostart, die ook in baseline-diff.json staat
    function New-AnalyseRun {
        param([string[]]$Pc = 'PC-01', [string]$StatusAutostarts = 'OK', [switch]$ZonderAutostarts, [switch]$ZonderBaseline)
        $run = Join-Path -Path $TestDrive -ChildPath "$([guid]::NewGuid())\20261216-100000_11111111"
        $autostart = [PSCustomObject]@{
            Category = 'Logon'; Location = 'HKCU\Run'; Entry = 'Updater'; ImagePath = $script:Malware; LaunchString = 'updater.exe'
            SignatureStatus = 'NotSigned'; Signer = $null; Sha256 = ('A' * 64); LastModified = '2026-12-16T09:00:00Z'; Key = 'logon|updater'; Error = $null
        }
        $global:SpoorTestAutostart = @{ Item = $autostart; Status = $StatusAutostarts; Weg = [bool]$ZonderAutostarts }
        foreach ($naam in $Pc) {
            New-SpoorTestComputer -Run $run -Naam $naam -Collectors {
                param($Map)
                if (-not $global:SpoorTestAutostart.Weg) {
                    New-SpoorTestEnvelope -Map $Map -Id 'C2' -Naam 'Autostarts' -Data @($global:SpoorTestAutostart.Item) -Status $global:SpoorTestAutostart.Status
                }
            }
            if (-not $ZonderBaseline) {
                [PSCustomObject]@{
                    ComputerName = $naam; Status = 'OK'; Message = ''; Skipped = @()
                    Changes = @([PSCustomObject]@{ CollectorId = 'C2'; CollectorName = 'Autostarts'; ChangeType = 'Nieuw'; Key = 'logon|updater'; Summary = 'Updater'; Changes = @(); Before = $null; After = $autostart })
                } | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path -Path $run -ChildPath "$naam\baseline-diff.json")
            }
        }
        $run
    }

    function Read-Analyse {
        param([string]$Map, [string]$Pc = 'PC-01')
        Get-Content -LiteralPath (Join-Path -Path $Map -ChildPath "$Pc\analysis.json") -Raw | ConvertFrom-Json
    }
}

AfterAll {
    Remove-Variable -Name SpoorTestConfig, SpoorTestAutostart -Scope Global -ErrorAction SilentlyContinue
    Remove-SpoorTestStub
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Invoke-SpoorAnalysis' {
    BeforeEach {
        $global:SpoorTestConfig = New-SpoorTestConfig -OutputPath (Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString()))
        $global:SpoorTestConfig.Rules = @{ Enabled = @('UserPathExecutable', 'NewSinceBaseline') }
        Mock -ModuleName Spoor -CommandName Get-SpoorConfig -MockWith { $global:SpoorTestConfig }
        Mock -ModuleName Spoor -CommandName Write-Information
        Mock -ModuleName Spoor -CommandName Write-Warning
    }

    It 'combineert R1 en R2 over hetzelfde bestand tot een kritieke bevinding, in de run-map' {
        $run = New-AnalyseRun
        $bevinding = @(Invoke-SpoorAnalysis -RunPath $run)
        $bevinding.Count | Should -Be 1
        $bevinding[0].Severity | Should -Be 'Kritiek'
        $bevinding[0].Subject | Should -Be $script:Malware
        $bevinding[0].Rules -join ',' | Should -Be 'R1,R2'

        $analyse = Read-Analyse -Map $run
        $analyse.Severity | Should -Be 'Kritiek'
        $analyse.RuleResults.Status -join ',' | Should -Be 'OK,OK'
        $analyse.RuleResults[0].SignalCount | Should -Be 1
        # De regel heeft Processes niet gekregen, en dat mag niet verborgen blijven
        $analyse.RuleResults[0].Reason | Should -Be 'collector Processes niet actief'
        $analyse.Signals.Count | Should -Be 2
        Test-Path -LiteralPath (Join-Path -Path $global:SpoorTestConfig.Output.Path -ChildPath 'Analyses') | Should -Be $false
    }

    It 'slaat regels over met de juiste reden: <Wat>' -ForEach @(
        @{ Wat = 'collector staat uit'; Opties = @{ ZonderAutostarts = $true }; Nr = 0; Reden = 'collector Autostarts niet actief' }
        @{ Wat = 'collector mislukt'; Opties = @{ StatusAutostarts = 'Fout' }; Nr = 0; Reden = 'collector Autostarts mislukt' }
        @{ Wat = 'collector overgeslagen'; Opties = @{ StatusAutostarts = 'Overgeslagen' }; Nr = 0; Reden = 'collector Autostarts overgeslagen' }
        @{ Wat = 'geen baseline'; Opties = @{ ZonderBaseline = $true }; Nr = 1; Reden = 'geen baseline voor PC-01' }
    ) {
        $run = New-AnalyseRun @Opties
        Invoke-SpoorAnalysis -RunPath $run | Out-Null
        $uitslag = (Read-Analyse -Map $run).RuleResults[$Nr]
        $uitslag.Status | Should -Be 'Overgeslagen'
        $uitslag.Reason | Should -Match $Reden
    }

    It 'zegt niet "geen bevindingen" als geen enkele regel kon draaien' {
        $run = New-AnalyseRun -ZonderAutostarts -ZonderBaseline
        @(Invoke-SpoorAnalysis -RunPath $run).Count | Should -Be 0
        (Read-Analyse -Map $run).Severity | Should -Be 'Niet beoordeeld'
    }

    It 'gaat door met de andere regels als er een faalt, en gebruikt geen halve resultaten' {
        Mock -ModuleName Spoor -CommandName Get-SpoorRule -MockWith {
            $basis = @{ DisplayName = 'x'; Version = '1'; RequiredCollectors = @('Autostarts'); RequiredCollectorsMode = 'All'; UsesBaseline = $false; DefaultOptions = @{}; DefaultWeight = 7; Recommendation = 'r' }
            $signaal = "[PSCustomObject]@{ RuleId = 'ID'; SubjectType = 'File'; SubjectKey = 'ID'; Title = 't'; Detail = 'd'; MitreAttack = @('T1036'); Evidence = @(); Timestamp = '' }"
            [PSCustomObject]($basis + @{ Id = 'R1'; Name = 'UserPathExecutable'; ScriptBlock = [scriptblock]::Create("[CmdletBinding()] param(`$Context) $($signaal.Replace('ID', 'R1')); throw 'boem'") })
            [PSCustomObject]($basis + @{ Id = 'R2'; Name = 'NewSinceBaseline'; ScriptBlock = [scriptblock]::Create("[CmdletBinding()] param(`$Context) $($signaal.Replace('ID', 'R2'))") })
        }
        $run = New-AnalyseRun
        $bevinding = @(Invoke-SpoorAnalysis -RunPath $run 2>$null)
        $bevinding.SubjectKey | Should -Be 'R2'
        # Zonder eigen Weight geldt DefaultWeight
        $bevinding[0].Score | Should -Be 7
        $uitslagen = (Read-Analyse -Map $run).RuleResults
        $uitslagen.Status -join ',' | Should -Be 'Fout,OK'
        $uitslagen[0].Reason | Should -Match 'boem'
    }

    It 'weigert een signaal dat zich voor een andere regel uitgeeft' {
        Mock -ModuleName Spoor -CommandName Get-SpoorRule -MockWith {
            [PSCustomObject]@{ Id = 'R1'; Name = 'UserPathExecutable'; DisplayName = 'x'; Version = '1'; RequiredCollectors = @('Autostarts'); RequiredCollectorsMode = 'All'; UsesBaseline = $false; DefaultOptions = @{}; DefaultWeight = 1; Recommendation = 'r'
                ScriptBlock = { [CmdletBinding()] param($Context) [PSCustomObject]@{ RuleId = 'R2'; SubjectType = 'File'; SubjectKey = $Context.ComputerName; Title = 't'; Detail = 'd'; MitreAttack = @(); Evidence = @(); Timestamp = '' } }
            }
        }
        $run = New-AnalyseRun
        Invoke-SpoorAnalysis -RunPath $run 2>$null | Should -BeNullOrEmpty
        (Read-Analyse -Map $run).RuleResults[0].Reason | Should -Match "RuleId 'R2' in plaats van 'R1'"
    }

    It 'verplaatst signalen die in de allowlist staan naar Suppressed, met de reden' {
        $global:SpoorTestConfig.Allowlist = @(@{ Path = '*\updater.exe'; Reason = 'Demo' })
        $run = New-AnalyseRun
        Invoke-SpoorAnalysis -RunPath $run | Should -BeNullOrEmpty
        $analyse = Read-Analyse -Map $run
        $analyse.Severity | Should -Be 'Geen bevindingen'
        $analyse.Suppressed.Count | Should -Be 2
        $analyse.Suppressed[0].Reason | Should -Be 'Demo'
        $analyse.Suppressed[0].Allowlist.Path | Should -Be '*\updater.exe'
        $analyse.Signals.Count | Should -Be 0
    }

    It 'blijft bij een Waarschuwing als enkel R1 onderdrukt is' {
        $global:SpoorTestConfig.Allowlist = @(@{ Path = '*\updater.exe'; Reason = 'Demo'; Rules = @('R1') })
        (Invoke-SpoorAnalysis -RunPath (New-AnalyseRun)).Severity | Should -Be 'Waarschuwing'
    }

    It 'onderdrukt de eigen voetafdruk van het Spoor-account (standaard spoor-admin), zichtbaar in Suppressed' {
        $script:Malware = 'C:\Users\spoor-admin\AppData\Local\Microsoft\OneDrive\OneDriveStandaloneUpdater.exe'
        $run = New-AnalyseRun
        Invoke-SpoorAnalysis -RunPath $run | Should -BeNullOrEmpty
        $analyse = Read-Analyse -Map $run
        $analyse.Severity | Should -Be 'Geen bevindingen'
        $analyse.Suppressed.Count | Should -Be 2
        $analyse.Suppressed.Reason | Should -Match 'Spoor-voetafdruk.*spoor-admin'
        $analyse.Signals.Count | Should -Be 0
    }

    It 'gebruikt SpoorAccount.Name uit de configuratie in plaats van de standaardnaam spoor-admin' {
        $script:Malware = 'C:\Users\beheer\AppData\Local\Microsoft\OneDrive\OneDriveStandaloneUpdater.exe'
        $global:SpoorTestConfig.SpoorAccount = @{ Name = 'beheer' }
        Invoke-SpoorAnalysis -RunPath (New-AnalyseRun) | Should -BeNullOrEmpty
    }

    It 'laat een gewone gebruikersmap (geen Spoor-account) wel een signaal geven' {
        $script:Malware = 'C:\Users\spoor-admin-maar-dan-anders\AppData\Local\Temp\updater.exe'
        @(Invoke-SpoorAnalysis -RunPath (New-AnalyseRun)).Count | Should -Be 1
    }

    It 'schrijft bij een verzegelde run in Analyses\ en laat de run intact' {
        $run = New-AnalyseRun
        $pakket = New-SpoorEvidencePackage -Path $run -Confirm:$false
        $voor = (Get-ChildItem -LiteralPath $run -Recurse -File | Where-Object { $_.Name -ne 'custody.jsonl' } | Get-FileHash).Hash -join ','

        Invoke-SpoorAnalysis -RunPath $run | Out-Null
        Invoke-SpoorAnalysis -RunPath $run | Out-Null

        Test-Path -LiteralPath (Join-Path -Path $run -ChildPath 'PC-01\analysis.json') | Should -Be $false
        (Get-ChildItem -LiteralPath $run -Recurse -File | Where-Object { $_.Name -ne 'custody.jsonl' } | Get-FileHash).Hash -join ',' | Should -Be $voor
        (Test-SpoorEvidencePackage -Path $run -ExpectedManifestSha256 $pakket.ManifestSha256).IsIntact | Should -Be $true

        # Twee analyses kort na elkaar overschrijven elkaar niet
        $mappen = @(Get-ChildItem -LiteralPath (Join-Path -Path $global:SpoorTestConfig.Output.Path -ChildPath 'Analyses') -Directory)
        $mappen.Count | Should -Be 2
        $mappen[0].Name | Should -Match '^11111111-2222-3333-4444-555555555555_\d{8}-\d{6}'
        (Read-Analyse -Map $mappen[0].FullName).Severity | Should -Be 'Kritiek'

        $keten = @(Get-Content -LiteralPath (Join-Path -Path $run -ChildPath 'custody.jsonl') | ConvertFrom-Json | Where-Object { $_.Action -eq 'Geanalyseerd' })
        $keten.Count | Should -Be 2
        $keten[0].ManifestSha256 | Should -Be $pakket.ManifestSha256
    }

    It 'beoordeelt enkel de gevraagde pc en weigert een onbekende' {
        $run = New-AnalyseRun -Pc 'PC-01', 'PC-02'
        (Invoke-SpoorAnalysis -RunPath $run -ComputerName 'PC-02').ComputerName | Should -Be 'PC-02'
        Test-Path -LiteralPath (Join-Path -Path $run -ChildPath 'PC-01\analysis.json') | Should -Be $false
        { Invoke-SpoorAnalysis -RunPath $run -ComputerName 'PC-99' } | Should -Throw -ExpectedMessage '*PC-99*'
    }

    It 'zet alles in het rapport: risiconiveau, bevinding, ATT&CK-link en regels' {
        $run = New-AnalyseRun
        Invoke-SpoorAnalysis -RunPath $run | Out-Null
        $html = Get-Content -LiteralPath (New-SpoorReport -Path $run).FullName -Raw
        $html | Should -Match '<p class="risico kritiek">Risiconiveau: Kritiek</p>'
        $html | Should -Match 'R1 Programma in een gebruikersmap, R2 Nieuw sinds de baseline'
        $html | Should -Match '<a href="https://attack.mitre.org/techniques/T1036/">T1036</a>'
        $html | Should -Match 'Aanbeveling: '
        $html.IndexOf('Risiconiveau') | Should -BeLessThan $html.IndexOf('Verschillen met de baseline')
    }
}

Describe 'Invoke-SpoorAnalysis - VirusTotal (deel 10)' {
    BeforeEach {
        $global:SpoorTestConfig = New-SpoorTestConfig -OutputPath (Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString()))
        $global:SpoorTestConfig.Rules = @{ Enabled = @('UserPathExecutable') }
        $global:SpoorTestConfig.VirusTotal = @{ Enabled = $true; ApiKeyEnvVar = 'SPOOR_VT_APIKEY_ANALYSE' }
        Mock -ModuleName Spoor -CommandName Get-SpoorConfig -MockWith { $global:SpoorTestConfig }
        Mock -ModuleName Spoor -CommandName Write-Information
        Mock -ModuleName Spoor -CommandName Write-Warning
    }

    AfterEach {
        Remove-Variable -Name SpoorTestConfig -Scope Global -ErrorAction SilentlyContinue
    }

    It 'combineert R1 met een kwaadaardig VirusTotal-resultaat tot Kritiek' {
        Mock -ModuleName Spoor -CommandName Request-SpoorVirusTotalReport -MockWith {
            @([PSCustomObject]@{ Sha256 = $Sha256[0]; Status = 'Gevonden'; Malicious = 10; Suspicious = 0; Harmless = 50; Undetected = 10; MeaningfulName = 'updater.exe'; FirstSeen = $null; Link = 'https://www.virustotal.com/gui/file/x'; FromCache = $false; CheckedAtUtc = (Get-Date).ToString('o') })
        }
        $run = New-AnalyseRun
        $bevinding = @(Invoke-SpoorAnalysis -RunPath $run)
        $bevinding.Count | Should -Be 1
        $bevinding[0].Severity | Should -Be 'Kritiek'
        $bevinding[0].Rules -join ',' | Should -Be 'R1,VT'

        $analyse = Read-Analyse -Map $run
        $analyse.VirusTotal.Status | Should -Be 'OK'
        $analyse.VirusTotal.Requested | Should -Be 1
        ($analyse.RuleResults | Where-Object Id -eq 'VT').DisplayName | Should -Be 'VirusTotal'
    }

    It 'geeft geen VT-signaal bij 0 detecties, maar toont het resultaat in het rapport' {
        Mock -ModuleName Spoor -CommandName Request-SpoorVirusTotalReport -MockWith {
            @([PSCustomObject]@{ Sha256 = $Sha256[0]; Status = 'Gevonden'; Malicious = 0; Suspicious = 0; Harmless = 68; Undetected = 2; MeaningfulName = 'updater.exe'; FirstSeen = $null; Link = 'https://www.virustotal.com/gui/file/x'; FromCache = $false; CheckedAtUtc = (Get-Date).ToString('o') })
        }
        $run = New-AnalyseRun
        $bevinding = @(Invoke-SpoorAnalysis -RunPath $run)
        $bevinding.Count | Should -Be 1
        $bevinding[0].Severity | Should -Be 'Waarschuwing'
        $bevinding[0].Rules -join ',' | Should -Be 'R1'

        $html = Get-Content -LiteralPath (New-SpoorReport -Path $run).FullName -Raw
        $html | Should -Match 'VirusTotal: 0/70'
    }

    It 'slaat de controle over met -NoVirusTotal, en de analyse gaat gewoon door' {
        Mock -ModuleName Spoor -CommandName Request-SpoorVirusTotalReport
        $run = New-AnalyseRun
        Invoke-SpoorAnalysis -RunPath $run -NoVirusTotal | Out-Null
        Should -Invoke -ModuleName Spoor -CommandName Request-SpoorVirusTotalReport -Times 0 -Exactly
        $analyse = Read-Analyse -Map $run
        $analyse.VirusTotal.Status | Should -Be 'Overgeslagen'
        ($analyse.RuleResults | Where-Object Id -eq 'VT').Reason | Should -Match 'NoVirusTotal'
    }

    It 'laat de analyse gewoon doorgaan als VirusTotal mislukt (bv. geen API-sleutel)' {
        Mock -ModuleName Spoor -CommandName Request-SpoorVirusTotalReport -MockWith { throw "Spoor: geen VirusTotal-API-sleutel gevonden. Zet de omgevingsvariabele 'SPOOR_VT_APIKEY_ANALYSE'." }
        $run = New-AnalyseRun
        { Invoke-SpoorAnalysis -RunPath $run } | Should -Not -Throw
        $analyse = Read-Analyse -Map $run
        $analyse.VirusTotal.Status | Should -Be 'Overgeslagen'
        $analyse.VirusTotal.Reason | Should -Match 'API-sleutel'
    }

    It 'verandert niets als VirusTotal niet in de configuratie staat (bestaande configuraties blijven werken)' {
        $global:SpoorTestConfig.Remove('VirusTotal')
        Mock -ModuleName Spoor -CommandName Request-SpoorVirusTotalReport
        $run = New-AnalyseRun
        Invoke-SpoorAnalysis -RunPath $run | Out-Null
        Should -Invoke -ModuleName Spoor -CommandName Request-SpoorVirusTotalReport -Times 0 -Exactly
        $analyse = Read-Analyse -Map $run
        ($analyse.RuleResults | Where-Object Id -eq 'VT') | Should -BeNullOrEmpty
    }
}

Describe 'Invoke-SpoorAnalysis - Analysis.VirusTotal doorgeven aan Merge-SpoorSignal (regressietest deel 12)' {
    # Config.Analysis bevat sinds deel 10 ook de sub-hashtable VirusTotal (voor
    # Get-SpoorVirusTotalSignal, zie Invoke-SpoorComputerAnalysis.ps1). Die rechtstreeks mee
    # SPLATTEN naar Merge-SpoorSignal (die enkel CriticalMinRules/WarningMinWeight kent) gaf
    # "A parameter cannot be found that matches parameter name 'VirusTotal'" — bij ELKE analyse
    # met een configuratie zoals config/Spoor.config.example.psd1.
    BeforeEach {
        $global:SpoorTestConfig = New-SpoorTestConfig -OutputPath (Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString()))
        $global:SpoorTestConfig.Rules = @{ Enabled = @('UserPathExecutable', 'NewSinceBaseline') }
        Mock -ModuleName Spoor -CommandName Get-SpoorConfig -MockWith { $global:SpoorTestConfig }
        Mock -ModuleName Spoor -CommandName Write-Information
        Mock -ModuleName Spoor -CommandName Write-Warning
    }

    AfterEach {
        Remove-Variable -Name SpoorTestConfig -Scope Global -ErrorAction SilentlyContinue
    }

    It 'analyseert zonder fout als Analysis.VirusTotal in de configuratie staat, en past de drempels toch toe' {
        $global:SpoorTestConfig.Analysis = @{
            CriticalMinRules = 2; WarningMinWeight = 1
            VirusTotal       = @{ MaliciousThreshold = 3; MaliciousWeight = 5; LowDetectionWeight = 2 }
        }
        $run = New-AnalyseRun
        { Invoke-SpoorAnalysis -RunPath $run -NoVirusTotal } | Should -Not -Throw
        # Niet enkel "geen fout": R1 + R2 over hetzelfde bestand is met CriticalMinRules 2 (de
        # waarde UIT de configuratie hierboven) nog altijd Kritiek, dus de drempel werd ook
        # effectief TOEGEPAST, niet zomaar overgeslagen.
        (Read-Analyse -Map $run).Severity | Should -Be 'Kritiek'
    }

    It 'past een strengere CriticalMinRules uit diezelfde configuratie ook echt toe (bewijst dat de drempel niet genegeerd wordt)' {
        $global:SpoorTestConfig.Analysis = @{
            CriticalMinRules = 3; WarningMinWeight = 1
            VirusTotal       = @{ MaliciousThreshold = 3; MaliciousWeight = 5; LowDetectionWeight = 2 }
        }
        $run = New-AnalyseRun
        Invoke-SpoorAnalysis -RunPath $run -NoVirusTotal | Out-Null
        # R1 + R2 is maar 2 verschillende regels: met CriticalMinRules 3 is dat nu Waarschuwing
        # in plaats van Kritiek. Zou Analysis.VirusTotal de drempel stil laten vallen (bv. door
        # ze ergens onderweg leeg te filteren), dan zou hier nog altijd de standaardwaarde 2
        # gelden en de test dit niet opmerken.
        (Read-Analyse -Map $run).Severity | Should -Be 'Waarschuwing'
    }

    It 'leest de ECHTE voorbeeldconfiguratie in en analyseert daarmee zonder fout (config en code mogen niet uit elkaar lopen)' {
        $voorbeeldPad = Join-Path -Path $PSScriptRoot -ChildPath '..\..\config\Spoor.config.example.psd1'
        $echteConfig = Import-PowerShellDataFile -Path $voorbeeldPad
        # Enkel de PADEN voor deze test naar $TestDrive laten wijzen (anders zou de test in de
        # echte repo-map schrijven): de rest van de configuratie — Rules, Analysis (met
        # VirusTotal erin, precies zoals in het echte bestand), TrustedPublishers, Allowlist,
        # AllowedPorts, ... — blijft woordelijk zoals in het echte bestand, want dat is precies
        # wat deze test moet bewaken: dat configuratie en code nooit meer uit elkaar lopen.
        $echteConfig.Logging.Path = Join-Path -Path $TestDrive -ChildPath 'Logs'
        $echteConfig.Output.Path = Join-Path -Path $TestDrive -ChildPath 'Output'
        $echteConfig.Tools.Path = Join-Path -Path $TestDrive -ChildPath 'Tools'
        $global:SpoorTestConfig = $echteConfig

        $run = New-AnalyseRun
        { Invoke-SpoorAnalysis -RunPath $run -NoVirusTotal } | Should -Not -Throw
        (Read-Analyse -Map $run).Severity | Should -Not -BeNullOrEmpty
    }
}
