BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '..\Helpers\SpoorTestHelpers.ps1')
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1') -Force

    function New-NepCollector {
        param([string]$Id, [string]$Naam, [int]$Order, [string]$Script)
        [PSCustomObject]@{
            Id = $Id; Name = $Naam; DisplayName = $Naam; Description = ''; Order = $Order; RequiresAdmin = $false
            Version = '1.0.0'; DefaultOptions = @{}; Path = ''; ReportProperties = @(); ReportMaxRows = 50; RequiredTools = @(); OptionalTools = @(); SkipToolsWhen = @{}
            BaselineKeyProperty = $null; BaselineCompareProperties = @(); BaselineSourceProperty = $null
            ScriptBlock = [scriptblock]::Create("[CmdletBinding()] param([hashtable]`$Options) $Script")
        }
    }

    function Read-Json {
        param([string]$Run, [string]$Pad)
        Get-Content -Path (Join-Path -Path $Run -ChildPath $Pad) -Raw | ConvertFrom-Json
    }
}

AfterAll {
    Remove-Variable -Name SpoorTestConfig, SpoorTestCollectors, SpoorTestDodePc, SpoorTestSessie, SpoorTestCredential -Scope Global -ErrorAction SilentlyContinue
    Remove-SpoorTestStub
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Invoke-SpoorCollection' {
    BeforeEach {
        $global:SpoorTestConfig = New-SpoorTestConfig -OutputPath (Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString()))
        $global:SpoorTestConfig.Collectors = @{ Enabled = @('Traag', 'Snel') }
        $global:SpoorTestCollectors = @(
            New-NepCollector 'C1' 'Snel' 10 '[PSCustomObject]@{ A = 1 }; [PSCustomObject]@{ A = 2 }'
            New-NepCollector 'C6' 'Traag' 90 '[PSCustomObject]@{ CurrentTimeUtc = [datetime]::UtcNow.AddSeconds(120).ToString("o") }'
            New-NepCollector 'C9' 'NietGekozen' 95 'throw "mag niet draaien"'
        )
        $global:SpoorTestDodePc = @()
        $global:SpoorTestSessie = [System.Runtime.CompilerServices.RuntimeHelpers]::GetUninitializedObject([System.Management.Automation.Runspaces.PSSession])
        $global:SpoorTestCredential = [pscredential]::new('spoor-admin', (ConvertTo-SecureString -String 'x' -AsPlainText -Force))

        Mock -ModuleName Spoor -CommandName Get-SpoorConfig -MockWith { $global:SpoorTestConfig }
        Mock -ModuleName Spoor -CommandName Write-Information
        Mock -ModuleName Spoor -CommandName Write-Warning
        Mock -ModuleName Spoor -CommandName Write-Progress
        # Test-SpoorPrerequisite roept echte omgevingscontroles aan (geïnstalleerde modules, een
        # certificaat, een kluis, ...): dat hoort hier niet thuis, deze tests gaan over het
        # verzamelen zelf. Zie Test-SpoorPrerequisite.Tests.ps1 en de aparte It's hieronder voor
        # het starten/stoppen op basis van die controles.
        Mock -ModuleName Spoor -CommandName Test-SpoorPrerequisite -MockWith { @() }
        Mock -ModuleName Spoor -CommandName Get-SpoorCollector -MockWith { $global:SpoorTestCollectors }
        Mock -ModuleName Spoor -CommandName Get-SpoorEnvironmentCommand -MockWith {
            {
                [CmdletBinding()] param([hashtable]$Config, [string]$ComputerName, [pscredential]$Credential)
                if ($ComputerName -in $global:SpoorTestDodePc) { Write-Error "$ComputerName is niet bereikbaar." } else { $global:SpoorTestSessie }
            }
        } -ParameterFilter { $Operation -eq 'NewSession' }
        # Elke pc krijgt hier dezelfde (nep)credential: deze tests gaan niet over de kluis zelf
        # (zie EnableDisableGetLogging/LoggingCommands voor die kant), enkel over wie ze ophaalt.
        Mock -ModuleName Spoor -CommandName Get-SpoorEnvironmentCommand -MockWith {
            {
                [CmdletBinding()] param([hashtable]$Config, [string[]]$ComputerName)
                foreach ($naam in $ComputerName) {
                    [PSCustomObject]@{ ComputerName = $naam; Credential = $global:SpoorTestCredential; Status = 'OK'; Message = '' }
                }
            }
        } -ParameterFilter { $Operation -eq 'GetCredentials' }
        # "Remote" uitvoeren betekent hier: het meegestuurde scriptblock draaien via
        # Start-ThreadJob, zodat Invoke-SpoorCollectorRun's -AsJob (Fix 4) een ECHTE job krijgt
        # (Receive-Job/Stop-Job/Remove-Job werken enkel op een echte job)
        Mock -ModuleName Spoor -CommandName Invoke-Command -MockWith { Start-ThreadJob -ScriptBlock $ScriptBlock -ArgumentList $ArgumentList }
        Mock -ModuleName Spoor -CommandName Remove-PSSession

        # Invoke-SpoorParallelCollection importeert de module opnieuw in een ECHTE thread job
        # (zie Invoke-SpoorParallelCollection.ps1): die nieuwe runspace kent GEEN van de mocks
        # hierboven, en zou bovendien de ECHTE Get-SpoorCollector (de map Collectors/ op
        # schijf) gebruiken in plaats van de nepcollectors hierboven. Voor deze tests (die de
        # VOLLEDIGE pijplijn met nepcollectors doorlopen) draaien we Invoke-SpoorComputerCollection
        # daarom rechtstreeks in DEZE (gemockte) runspace, en verpakken enkel het resultaat in
        # een echte, al-voltooide thread job: Invoke-SpoorParallelCollection's eigen
        # Receive-Job/Remove-Job/.State-afhandeling blijft zo wel degelijk echt getest (zie
        # Invoke-SpoorParallelCollection.Tests.ps1 voor de throttle/volgorde/isolatie-tests zelf).
        $script:EchteStartThreadJob = Get-Command -Name Start-ThreadJob -Module Microsoft.PowerShell.ThreadJob
        Mock -ModuleName Spoor -CommandName Start-ThreadJob -MockWith {
            # Invoke-SpoorComputerCollection is een PRIVATE functie van de module: vanuit het
            # testbestand (buiten de module) niet rechtstreeks bij naam op te roepen, vandaar
            # InModuleScope.
            $resultaat = InModuleScope -ModuleName Spoor -Parameters @{ A = $ArgumentList } {
                param($A)
                Invoke-SpoorComputerCollection -Config $A[1] -ComputerName $A[2] -Collector $A[3] -Path $A[4] -RunId $A[5] -Credential $A[6]
            }
            & $script:EchteStartThreadJob -ScriptBlock { param($R) $R } -ArgumentList (, @($resultaat))
        }
    }

    It 'maakt per pc een map met per collector een JSON-bestand en een collection.json' {
        $run = Invoke-SpoorCollection

        $run.Path | Should -Match 'Collections\\\d{8}-\d{6}_[0-9a-f]{8}$'
        Split-Path -Path $run.Path -Leaf | Should -BeLike "*_$($run.RunId.Substring(0, 8))"
        foreach ($pc in 'PC-01', 'PC-02') {
            @(Get-ChildItem -Path (Join-Path -Path $run.Path -ChildPath $pc) | Sort-Object -Property Name).Name -join ',' |
                Should -Be 'analysis.json,C1-Snel.json,C6-Traag.json,collection.json'
        }

        $envelop = Read-Json $run.Path 'PC-01\C1-Snel.json'
        $envelop.ItemCount | Should -Be 2
        $envelop.Data[1].A | Should -Be 2

        $overzicht = Read-Json $run.Path 'PC-01\collection.json'
        $overzicht.RunId | Should -Be $run.RunId
        $overzicht.Status | Should -Be 'OK'
        $overzicht.ManagementHost.ComputerName | Should -Be $env:COMPUTERNAME
        $overzicht.Collectors[0].Status | Should -Be 'OK'
        $overzicht.Collectors[0].ItemCount | Should -Be 2
        $run.Results.Count | Should -Be 4
    }

    It 'volgt de volgorde van Order en niet die van de configuratie' {
        (Invoke-SpoorCollection -ComputerName 'PC-01').Results.Collector -join ',' | Should -Be 'Snel,Traag'
    }

    It 'berekent de klokafwijking en waarschuwt boven 60 seconden' {
        $run = Invoke-SpoorCollection -ComputerName 'PC-01'
        (Read-Json $run.Path 'PC-01\collection.json').ClockOffsetSeconds | Should -BeGreaterThan 115
        (Read-Json $run.Path 'PC-01\collection.json').ClockOffsetSeconds | Should -BeLessThan 121
        Should -Invoke -ModuleName Spoor -CommandName Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -match 'klok van PC-01' }
    }

    It 'gaat door met de volgende pc als een sessie niet lukt, en legt dat vast' {
        $global:SpoorTestDodePc = @('PC-01')
        $run = Invoke-SpoorCollection
        $run.Results[0].ComputerName | Should -Be 'PC-01'
        $run.Results[0].Status | Should -Be 'Fout'
        $run.Results[0].Message | Should -Match 'niet bereikbaar'
        @($run.Results | Where-Object { $_.ComputerName -eq 'PC-02' -and $_.Status -eq 'OK' }).Count | Should -Be 2
        (Read-Json $run.Path 'PC-01\collection.json').Status | Should -Be 'Fout'
        Should -Invoke -ModuleName Spoor -CommandName Remove-PSSession -Times 1 -Exactly
    }

    It 'gaat door met de volgende collector als er een faalt' {
        $global:SpoorTestCollectors[0] = New-NepCollector 'C1' 'Snel' 10 'throw "boem"'
        $run = Invoke-SpoorCollection -ComputerName 'PC-01'
        $run.Results.Status -join ',' | Should -Be 'Fout,OK'
        (Read-Json $run.Path 'PC-01\C1-Snel.json').Message | Should -Match 'boem'
        (Read-Json $run.Path 'PC-01\collection.json').Status | Should -Be 'Onvolledig'
    }

    It 'sluit elke sessie, ook als er onverwacht iets misgaat' {
        Mock -ModuleName Spoor -CommandName Invoke-SpoorCollectorRun -MockWith { throw 'onverwacht' }
        $run = Invoke-SpoorCollection
        Should -Invoke -ModuleName Spoor -CommandName Remove-PSSession -Times 2 -Exactly
        $run.Results.Status | Should -Not -Contain 'OK'
    }

    It 'werkt met maar een collector; zonder tijd blijft de klokafwijking leeg' {
        $run = Invoke-SpoorCollection -ComputerName 'PC-01' -Collector 'Snel'
        @($run.Results).Count | Should -Be 1
        $overzicht = Read-Json $run.Path 'PC-01\collection.json'
        @($overzicht.Collectors).Count | Should -Be 1
        $overzicht.ClockOffsetSeconds | Should -BeNullOrEmpty
        Test-Path -Path (Join-Path -Path $run.Path -ChildPath 'PC-01\C6-Traag.json') | Should -Be $false
    }

    It 'verzamelt met -Local op deze pc, zonder sessie' {
        $run = Invoke-SpoorCollection -Local
        $run.Results[0].ComputerName | Should -Be $env:COMPUTERNAME
        Test-Path -Path (Join-Path -Path $run.Path -ChildPath "$env:COMPUTERNAME\C1-Snel.json") | Should -Be $true
        Should -Invoke -ModuleName Spoor -CommandName Get-SpoorEnvironmentCommand -Times 0
        Should -Invoke -ModuleName Spoor -CommandName Invoke-Command -Times 0
    }

    It 'weigert een onbekende collector en toont welke er wel zijn' {
        { Invoke-SpoorCollection -Collector 'Bestaatniet' } | Should -Throw -ExpectedMessage '*Bestaatniet*Beschikbaar: Snel, Traag*'
    }

    It 'maakt automatisch een rapport en verzegelt daarna, zodat het rapport in het manifest staat' {
        $configBestand = Join-Path -Path $TestDrive -ChildPath 'Spoor.config.psd1'
        '@{}' | Set-Content -LiteralPath $configBestand
        $global:SpoorTestConfig.ConfigPath = $configBestand

        $run = Invoke-SpoorCollection -ComputerName 'PC-01'

        $manifest = Read-Json $run.Path 'manifest.json'
        $manifest.Files.RelativePath | Should -Contain 'report.html'
        $manifest.RunId | Should -Be $run.RunId
        $manifest.ConfigSha256 | Should -Be (Get-FileHash -LiteralPath $configBestand -Algorithm SHA256).Hash
        Test-Path -LiteralPath $run.ReportPath | Should -Be $true
        Test-Path -LiteralPath $run.ZipPath | Should -Be $true
        (Test-SpoorEvidencePackage -Path $run.Path -ExpectedManifestSha256 $run.ManifestSha256).IsIntact | Should -Be $true
    }

    It 'vergelijkt met de baseline voor het verzegelen: diff in het manifest en in het rapport' {
        $global:SpoorTestCollectors[0].BaselineKeyProperty = 'A'
        $basis = New-SpoorBaseline -ComputerName 'PC-01'
        $basis.Collectors | Should -Be 'Snel'

        $global:SpoorTestCollectors[0].ScriptBlock = [scriptblock]::Create('[CmdletBinding()] param([hashtable]$Options) [PSCustomObject]@{ A = 1 }; [PSCustomObject]@{ A = "<script>alert(1)</script>" }')
        $run = Invoke-SpoorCollection

        ($run.BaselineChanges | ForEach-Object { "$($_.ComputerName) $($_.ChangeType) $($_.Key)" }) -join ',' | Should -Be 'PC-01 Nieuw <script>alert(1)</script>,PC-01 Verdwenen 2'
        (Read-Json $run.Path 'PC-01\baseline-diff.json').Changes.Count | Should -Be 2
        (Read-Json $run.Path 'manifest.json').Files.RelativePath | Should -Contain 'PC-01/baseline-diff.json'
        (Test-SpoorEvidencePackage -Path $run.Path).IsIntact | Should -Be $true

        $html = Get-Content -LiteralPath $run.ReportPath -Raw
        $html | Should -Match 'Nieuw: 1, Gewijzigd: 0, Verdwenen: 1'
        $html | Should -Match '<td class="nieuw">Nieuw</td>'
        # Eén vertrouwd, eigen tijdlijn-script hoort er sinds deel 12 wél in; de aanvalstekst
        # "<script>alert(1)</script>" uit de baseline-key mag enkel HTML-gecodeerd verschijnen.
        ([regex]::Matches($html, '<script')).Count | Should -Be 1
        $html | Should -Match '&lt;script&gt;alert\(1\)&lt;/script&gt;'
        # PC-02 heeft geen baseline
        Test-Path -LiteralPath (Join-Path -Path $run.Path -ChildPath 'PC-02\baseline-diff.json') | Should -Be $false
        $html | Should -Match 'Geen baseline'
    }

    It 'vergelijkt niet met -NoBaselineCompare' {
        $global:SpoorTestCollectors[0].BaselineKeyProperty = 'A'
        New-SpoorBaseline -ComputerName 'PC-01' | Out-Null
        $run = Invoke-SpoorCollection -ComputerName 'PC-01' -NoBaselineCompare
        Test-Path -LiteralPath (Join-Path -Path $run.Path -ChildPath 'PC-01\baseline-diff.json') | Should -Be $false
    }

    It 'toont in het rapport dat een baseline geweigerd is' {
        $global:SpoorTestCollectors[0].BaselineKeyProperty = 'A'
        $basis = New-SpoorBaseline -ComputerName 'PC-01'
        'extra' | Set-Content -LiteralPath (Join-Path -Path $basis.RunPath -ChildPath 'extra.txt')
        $run = Invoke-SpoorCollection -ComputerName 'PC-01'
        Get-Content -LiteralPath $run.ReportPath -Raw | Should -Match 'NIET betrouwbaar'
        $run.BaselineChanges.Count | Should -Be 0
    }

    It 'analyseert voor het verzegelen, zodat analysis.json in het manifest staat' {
        $run = Invoke-SpoorCollection -ComputerName 'PC-01'
        (Read-Json $run.Path 'manifest.json').Files.RelativePath | Should -Contain 'PC-01/analysis.json'
        (Test-SpoorEvidencePackage -Path $run.Path).IsIntact | Should -Be $true
        @($run.Findings).Count | Should -Be 0
    }

    It 'analyseert niet met -NoAnalysis, en het rapport vermeldt dat' {
        $run = Invoke-SpoorCollection -ComputerName 'PC-01' -NoAnalysis
        Test-Path -LiteralPath (Join-Path -Path $run.Path -ChildPath 'PC-01\analysis.json') | Should -Be $false
        Get-Content -LiteralPath $run.ReportPath -Raw | Should -Match 'Niet geanalyseerd'
    }

    It 'verzegelt het bewijs ook als de analyse mislukt' {
        Mock -ModuleName Spoor -CommandName Invoke-SpoorComputerAnalysis -MockWith { throw 'analyse stuk' }
        $run = Invoke-SpoorCollection -ComputerName 'PC-01' 2>$null
        $run.ManifestSha256 | Should -Match '^[0-9A-F]{64}$'
    }

    It 'slaat rapport en pakket over met -NoPackage' {
        $run = Invoke-SpoorCollection -ComputerName 'PC-01' -NoPackage
        $run.ReportPath | Should -BeNullOrEmpty
        $run.ManifestSha256 | Should -BeNullOrEmpty
        @(Get-ChildItem -LiteralPath $run.Path -File).Count | Should -Be 0
        Test-Path -LiteralPath "$($run.Path).zip" | Should -Be $false
    }

    It 'verzegelt het bewijs ook als het rapport mislukt' {
        Mock -ModuleName Spoor -CommandName New-SpoorReport -MockWith { throw 'rapport stuk' }
        $run = Invoke-SpoorCollection -ComputerName 'PC-01' 2>$null
        $run.ReportPath | Should -BeNullOrEmpty
        $run.ManifestSha256 | Should -Match '^[0-9A-F]{64}$'
    }

    Context 'Controles bij de start (Test-SpoorPrerequisite)' {
        It 'stopt VOOR het verzamelen bij een Fout, en verzamelt dan niets' {
            Mock -ModuleName Spoor -CommandName Test-SpoorPrerequisite -MockWith {
                [PSCustomObject]@{ Name = 'Secretkluis'; Status = 'Fout'; Detail = 'Bestaat nog niet.'; Fix = 'Initialize-SpoorWorkgroupVault' }
            }
            { Invoke-SpoorCollection -ComputerName 'PC-01' } | Should -Throw -ExpectedMessage '*Secretkluis*Bestaat nog niet*'
            Should -Invoke -ModuleName Spoor -CommandName Get-SpoorCollector -Times 0 -Exactly
        }

        It 'verzamelt wel gewoon door bij enkel een Waarschuwing' {
            Mock -ModuleName Spoor -CommandName Test-SpoorPrerequisite -MockWith {
                [PSCustomObject]@{ Name = 'Administrator'; Status = 'Waarschuwing'; Detail = 'Geen adminrechten.'; Fix = '' }
            }
            $run = Invoke-SpoorCollection -ComputerName 'PC-01'
            $run.Results.Count | Should -BeGreaterThan 0
        }

        It 'slaat de controle over met -SkipPrerequisiteCheck' {
            Mock -ModuleName Spoor -CommandName Test-SpoorPrerequisite -MockWith { throw 'mag niet aangeroepen worden' }
            $run = Invoke-SpoorCollection -ComputerName 'PC-01' -SkipPrerequisiteCheck
            $run.Results.Count | Should -BeGreaterThan 0
            Should -Invoke -ModuleName Spoor -CommandName Test-SpoorPrerequisite -Times 0 -Exactly
        }
    }

    It 'noemt geen enkele bestaande collector of regel in de code van de kern' {
        $bron = Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor'
        $namen = (Get-ChildItem -Path (Join-Path -Path $bron -ChildPath 'Collectors'), (Join-Path -Path $bron -ChildPath 'Rules') -Directory).Name
        $gevonden = foreach ($bestand in Get-ChildItem -Path (Join-Path -Path $bron -ChildPath 'Public'), (Join-Path -Path $bron -ChildPath 'Private') -Filter '*.ps1') {
            $tokens = $null
            [System.Management.Automation.Language.Parser]::ParseFile($bestand.FullName, [ref]$tokens, [ref]$null) | Out-Null
            # Commentaar (voorbeelden in de help) telt niet mee
            $tokens | Where-Object { $_.Kind -ne 'Comment' -and $_.Text.Trim("'", '"') -in $namen } | ForEach-Object { "$($bestand.Name): $($_.Text)" }
        }
        $gevonden | Should -BeNullOrEmpty
    }
}
