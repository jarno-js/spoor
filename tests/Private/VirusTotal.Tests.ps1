BeforeAll {
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1') -Force

    $script:EchteHash = 'a' * 64

    function New-VTConfig {
        param(
            [string]$OutputPath = (Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString())),
            [bool]$Enabled = $true,
            [int]$RequestsPerMinute = 4,
            [int]$DailyLimit = 500,
            [int]$CacheDays = 7,
            [int]$NotFoundCacheDays = 1
        )
        @{
            Output     = @{ Path = $OutputPath }
            VirusTotal = @{
                Enabled = $Enabled; ApiKeyEnvVar = 'SPOOR_VT_APIKEY_TEST'; RequestsPerMinute = $RequestsPerMinute
                DailyLimit = $DailyLimit; CacheDays = $CacheDays; NotFoundCacheDays = $NotFoundCacheDays; TimeoutSeconds = 20
            }
        }
    }

    function Invoke-VTRequestInModule {
        param([string]$Sha256, [string]$ApiKey, [scriptblock]$SleepCommand = { param($s) })
        InModuleScope -ModuleName Spoor -Parameters @{ H = $Sha256; K = $ApiKey; S = $SleepCommand } {
            param($H, $K, $S)
            Invoke-SpoorVirusTotalRequest -Sha256 $H -ApiKey $K -TimeoutSeconds 5 -SleepCommand $S
        }
    }

    function Request-VTInModule {
        param([string[]]$Sha256, [hashtable]$Config, [scriptblock]$SleepCommand = { param($s) })
        InModuleScope -ModuleName Spoor -Parameters @{ H = $Sha256; C = $Config; S = $SleepCommand } {
            param($H, $C, $S)
            Request-SpoorVirusTotalReport -Sha256 $H -Config $C -SleepCommand $S
        }
    }

    function Get-VTSignalInModule {
        param([object[]]$Signal, [hashtable]$Data, [hashtable]$Config, [switch]$Skip)
        InModuleScope -ModuleName Spoor -Parameters @{ Sig = $Signal; D = $Data; C = $Config; Sk = [bool]$Skip } {
            param($Sig, $D, $C, $Sk)
            Get-SpoorVirusTotalSignal -Signal $Sig -Data $D -Config $C -Skip:$Sk
        }
    }

    function New-VTAntwoord {
        param([int]$Malicious = 0, [int]$Suspicious = 0, [int]$Harmless = 60, [int]$Undetected = 10, [string]$Naam = 'x.exe', [long]$EersteKeer = 1577836800)
        [PSCustomObject]@{
            data = [PSCustomObject]@{
                attributes = [PSCustomObject]@{
                    last_analysis_stats = [PSCustomObject]@{ malicious = $Malicious; suspicious = $Suspicious; harmless = $Harmless; undetected = $Undetected }
                    meaningful_name = $Naam
                    first_submission_date = $EersteKeer
                }
            }
        }
    }
}

AfterAll {
    Remove-Item -LiteralPath Env:\SPOOR_VT_APIKEY_TEST -ErrorAction SilentlyContinue
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Invoke-SpoorVirusTotalRequest' {
    BeforeEach {
        Mock -ModuleName Spoor -CommandName Write-SpoorLog
    }

    It 'geeft Status Gevonden met de statistieken van VirusTotal' {
        Mock -ModuleName Spoor -CommandName Invoke-RestMethod -MockWith { New-VTAntwoord -Malicious 5 -Suspicious 1 -Harmless 60 -Undetected 4 -Naam 'kwaad.exe' }
        $rapport = Invoke-VTRequestInModule -Sha256 $script:EchteHash -ApiKey 'sleutel'
        $rapport.Status | Should -Be 'Gevonden'
        $rapport.Malicious | Should -Be 5
        $rapport.Suspicious | Should -Be 1
        $rapport.Harmless | Should -Be 60
        $rapport.Undetected | Should -Be 4
        $rapport.MeaningfulName | Should -Be 'kwaad.exe'
        $rapport.FirstSeen | Should -Match '^2020-01-01'
    }

    It 'geeft Status Onbekend bij HTTP 404' {
        Mock -ModuleName Spoor -CommandName Invoke-RestMethod -MockWith {
            $fout = [System.Exception]::new('Not Found')
            $fout | Add-Member -NotePropertyName Response -NotePropertyValue ([PSCustomObject]@{ StatusCode = 404 })
            throw $fout
        }
        $rapport = Invoke-VTRequestInModule -Sha256 $script:EchteHash -ApiKey 'sleutel'
        $rapport.Status | Should -Be 'Onbekend'
    }

    It 'geeft Status Fout bij een andere mislukking (bv. timeout, geen internet)' {
        Mock -ModuleName Spoor -CommandName Invoke-RestMethod -MockWith { throw [System.Exception]::new('De bewerking is verlopen.') }
        $rapport = Invoke-VTRequestInModule -Sha256 $script:EchteHash -ApiKey 'sleutel'
        $rapport.Status | Should -Be 'Fout'
        $rapport.ErrorMessage | Should -Match 'verlopen'
    }

    It 'probeert bij HTTP 429 één keer opnieuw en slaagt dan' {
        $script:Pogingen = 0
        Mock -ModuleName Spoor -CommandName Invoke-RestMethod -MockWith {
            $script:Pogingen++
            if ($script:Pogingen -eq 1) {
                $fout = [System.Exception]::new('Too Many Requests')
                $fout | Add-Member -NotePropertyName Response -NotePropertyValue ([PSCustomObject]@{ StatusCode = 429 })
                throw $fout
            }
            New-VTAntwoord
        }
        $script:Wachten = [System.Collections.Generic.List[int]]::new()
        $rapport = Invoke-VTRequestInModule -Sha256 $script:EchteHash -ApiKey 'sleutel' -SleepCommand { param($s) $script:Wachten.Add($s) }
        $rapport.Status | Should -Be 'Gevonden'
        $script:Pogingen | Should -Be 2
        $script:Wachten.Count | Should -Be 1
    }

    It 'geeft Fout als HTTP 429 blijft duren na de ene herkansing' {
        Mock -ModuleName Spoor -CommandName Invoke-RestMethod -MockWith {
            $fout = [System.Exception]::new('Too Many Requests')
            $fout | Add-Member -NotePropertyName Response -NotePropertyValue ([PSCustomObject]@{ StatusCode = 429 })
            throw $fout
        }
        $rapport = Invoke-VTRequestInModule -Sha256 $script:EchteHash -ApiKey 'sleutel' -SleepCommand { param($s) }
        $rapport.Status | Should -Be 'Fout'
    }

    It 'laat de API-sleutel nooit in de foutmelding terechtkomen' {
        Mock -ModuleName Spoor -CommandName Invoke-RestMethod -MockWith { throw [System.Exception]::new('mislukt') }
        $rapport = Invoke-VTRequestInModule -Sha256 $script:EchteHash -ApiKey 'GEHEIME-TEST-SLEUTEL-999'
        $rapport.ErrorMessage | Should -Not -Match 'GEHEIME-TEST-SLEUTEL-999'
    }
}

Describe 'Request-SpoorVirusTotalReport' {
    BeforeEach {
        $env:SPOOR_VT_APIKEY_TEST = 'GEHEIME-TEST-SLEUTEL-999'
        Mock -ModuleName Spoor -CommandName Write-SpoorLog -MockWith { $script:Logs.Add($Message) }
        $script:Logs = [System.Collections.Generic.List[string]]::new()
    }

    AfterEach {
        Remove-Item -LiteralPath Env:\SPOOR_VT_APIKEY_TEST -ErrorAction SilentlyContinue
    }

    It 'gooit een duidelijke fout zonder sleutel, en crasht niet' {
        Remove-Item -LiteralPath Env:\SPOOR_VT_APIKEY_TEST -ErrorAction SilentlyContinue
        $config = New-VTConfig
        { Request-VTInModule -Sha256 @($script:EchteHash) -Config $config } | Should -Throw -ExpectedMessage '*SPOOR_VT_APIKEY_TEST*'
    }

    It 'vraagt elke hash op en cachet Gevonden/Onbekend, maar niet Fout' {
        Mock -ModuleName Spoor -CommandName Invoke-SpoorVirusTotalRequest -MockWith {
            param($Sha256, $ApiKey, $TimeoutSeconds, $SleepCommand)
            switch ($Sha256) {
                ('a' * 64) { [PSCustomObject]@{ Sha256 = $Sha256; Status = 'Gevonden'; Malicious = 2; Suspicious = 0; Harmless = 60; Undetected = 8; MeaningfulName = 'x'; FirstSeen = $null; ErrorMessage = $null } }
                ('b' * 64) { [PSCustomObject]@{ Sha256 = $Sha256; Status = 'Onbekend'; Malicious = $null; Suspicious = $null; Harmless = $null; Undetected = $null; MeaningfulName = $null; FirstSeen = $null; ErrorMessage = $null } }
                ('c' * 64) { [PSCustomObject]@{ Sha256 = $Sha256; Status = 'Fout'; Malicious = $null; Suspicious = $null; Harmless = $null; Undetected = $null; MeaningfulName = $null; FirstSeen = $null; ErrorMessage = 'boem' } }
            }
        }
        $config = New-VTConfig
        $resultaten = Request-VTInModule -Sha256 @(('a' * 64), ('b' * 64), ('c' * 64)) -Config $config
        $resultaten.Status -join ',' | Should -Be 'Gevonden,Onbekend,Fout'
        $resultaten[0].Link | Should -Be "https://www.virustotal.com/gui/file/$('a' * 64)"
        $resultaten.FromCache | Should -Be @($false, $false, $false)

        $cachePad = Join-Path -Path $config.Output.Path -ChildPath 'Cache\virustotal.json'
        Test-Path -LiteralPath $cachePad | Should -Be $true
        $cache = Get-Content -LiteralPath $cachePad -Raw | ConvertFrom-Json
        @($cache.Entries.PSObject.Properties.Name | Sort-Object) | Should -Be @(('a' * 64), ('b' * 64))
        $cache.DailyCounter.Count | Should -Be 3
    }

    It 'gebruikt een verse cache zonder nieuwe aanvraag, en vraagt opnieuw als ze verlopen is' {
        Mock -ModuleName Spoor -CommandName Invoke-SpoorVirusTotalRequest -MockWith {
            [PSCustomObject]@{ Sha256 = $Sha256; Status = 'Gevonden'; Malicious = 0; Suspicious = 0; Harmless = 10; Undetected = 2; MeaningfulName = $null; FirstSeen = $null; ErrorMessage = $null }
        }
        $config = New-VTConfig -CacheDays 7
        Request-VTInModule -Sha256 @($script:EchteHash) -Config $config | Out-Null
        Should -Invoke -ModuleName Spoor -CommandName Invoke-SpoorVirusTotalRequest -Times 1 -Exactly

        $resultaat = Request-VTInModule -Sha256 @($script:EchteHash) -Config $config
        Should -Invoke -ModuleName Spoor -CommandName Invoke-SpoorVirusTotalRequest -Times 1 -Exactly
        $resultaat.FromCache | Should -Be $true

        # Cachebestand kunstmatig verouderen
        $cachePad = Join-Path -Path $config.Output.Path -ChildPath 'Cache\virustotal.json'
        $cache = Get-Content -LiteralPath $cachePad -Raw | ConvertFrom-Json
        $cache.Entries.$($script:EchteHash).CheckedAtUtc = [datetime]::UtcNow.AddDays(-8).ToString('o')
        $cache | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $cachePad -Encoding utf8

        $resultaatNa = Request-VTInModule -Sha256 @($script:EchteHash) -Config $config
        Should -Invoke -ModuleName Spoor -CommandName Invoke-SpoorVirusTotalRequest -Times 2 -Exactly
        $resultaatNa.FromCache | Should -Be $false
    }

    It 'laat een Onbekend-resultaat sneller verlopen dan een Gevonden-resultaat (NotFoundCacheDays)' {
        Mock -ModuleName Spoor -CommandName Invoke-SpoorVirusTotalRequest -MockWith {
            [PSCustomObject]@{ Sha256 = $Sha256; Status = 'Onbekend'; Malicious = $null; Suspicious = $null; Harmless = $null; Undetected = $null; MeaningfulName = $null; FirstSeen = $null; ErrorMessage = $null }
        }
        $config = New-VTConfig -NotFoundCacheDays 1
        Request-VTInModule -Sha256 @($script:EchteHash) -Config $config | Out-Null

        $cachePad = Join-Path -Path $config.Output.Path -ChildPath 'Cache\virustotal.json'
        $cache = Get-Content -LiteralPath $cachePad -Raw | ConvertFrom-Json
        $cache.Entries.$($script:EchteHash).CheckedAtUtc = [datetime]::UtcNow.AddHours(-30).ToString('o')
        $cache | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $cachePad -Encoding utf8

        Request-VTInModule -Sha256 @($script:EchteHash) -Config $config | Out-Null
        Should -Invoke -ModuleName Spoor -CommandName Invoke-SpoorVirusTotalRequest -Times 2 -Exactly
    }

    It 'wacht precies één keer als de snelheidslimiet overschreden wordt (5 aanvragen, 4/min)' {
        Mock -ModuleName Spoor -CommandName Invoke-SpoorVirusTotalRequest -MockWith {
            [PSCustomObject]@{ Sha256 = $Sha256; Status = 'Gevonden'; Malicious = 0; Suspicious = 0; Harmless = 1; Undetected = 1; MeaningfulName = $null; FirstSeen = $null; ErrorMessage = $null }
        }
        $config = New-VTConfig -RequestsPerMinute 4
        $hashes = 0..4 | ForEach-Object { "$_" * 64 }
        $script:Wachten = [System.Collections.Generic.List[int]]::new()
        $resultaten = Request-VTInModule -Sha256 $hashes -Config $config -SleepCommand { param($s) $script:Wachten.Add($s) }
        $resultaten.Count | Should -Be 5
        $script:Wachten.Count | Should -Be 1
        Should -Invoke -ModuleName Spoor -CommandName Invoke-SpoorVirusTotalRequest -Times 5 -Exactly
    }

    It 'toont voortgang met de wachttijd en de limiet, zonder de slaapfunctie echt aan te roepen in de tests' {
        Mock -ModuleName Spoor -CommandName Invoke-SpoorVirusTotalRequest -MockWith {
            [PSCustomObject]@{ Sha256 = $Sha256; Status = 'Gevonden'; Malicious = 0; Suspicious = 0; Harmless = 1; Undetected = 1; MeaningfulName = $null; FirstSeen = $null; ErrorMessage = $null }
        }
        $config = New-VTConfig -RequestsPerMinute 2
        $hashes = 0..2 | ForEach-Object { "$_" * 64 }
        Request-VTInModule -Sha256 $hashes -Config $config -SleepCommand { param($s) } | Out-Null
        ($script:Logs -join ' ') | Should -Match 'VirusTotal: \d+/\d+, wacht \d+ s \(limiet 2/min\)'
    }

    It 'stopt met opvragen zodra de daglimiet bereikt is, en gaat niet verder' {
        Mock -ModuleName Spoor -CommandName Invoke-SpoorVirusTotalRequest -MockWith {
            [PSCustomObject]@{ Sha256 = $Sha256; Status = 'Gevonden'; Malicious = 0; Suspicious = 0; Harmless = 1; Undetected = 1; MeaningfulName = $null; FirstSeen = $null; ErrorMessage = $null }
        }
        $config = New-VTConfig -DailyLimit 2
        $hashes = 0..2 | ForEach-Object { "$_" * 64 }
        $resultaten = Request-VTInModule -Sha256 $hashes -Config $config
        Should -Invoke -ModuleName Spoor -CommandName Invoke-SpoorVirusTotalRequest -Times 2 -Exactly
        $resultaten[2].Status | Should -Be 'Overgeslagen'
    }

    It 'laat de API-sleutel nooit in een logregel terechtkomen' {
        Mock -ModuleName Spoor -CommandName Invoke-SpoorVirusTotalRequest -MockWith {
            [PSCustomObject]@{ Sha256 = $Sha256; Status = 'Gevonden'; Malicious = 0; Suspicious = 0; Harmless = 1; Undetected = 1; MeaningfulName = $null; FirstSeen = $null; ErrorMessage = $null }
        }
        $config = New-VTConfig -RequestsPerMinute 1
        $hashes = 0..1 | ForEach-Object { "$_" * 64 }
        Request-VTInModule -Sha256 $hashes -Config $config -SleepCommand { param($s) } | Out-Null
        ($script:Logs -join ' ') | Should -Not -Match 'GEHEIME-TEST-SLEUTEL-999'
    }
}

Describe 'Get-SpoorVirusTotalSignal' {
    BeforeAll {
        function New-FileSignaal {
            param([string]$Regel = 'R1', [string]$Pad = 'C:\Users\Jan\AppData\Local\App\x.exe')
            [PSCustomObject]@{
                RuleId = $Regel; SubjectType = 'File'; SubjectKey = $Pad.ToLowerInvariant(); Subject = $Pad
                Title = 't'; Detail = 'd'; Weight = 1; MitreAttack = @(); Evidence = @([PSCustomObject]@{ CollectorId = 'C1'; ProcessId = 1 }); Timestamp = $null
            }
        }
        $script:Data = @{ C1 = @([PSCustomObject]@{ ProcessId = 1; ExecutablePath = 'C:\Users\Jan\AppData\Local\App\x.exe'; Sha256 = ('a' * 64); SignatureStatus = 'Valid'; Signer = 'S' }) }
    }

    BeforeEach {
        Mock -ModuleName Spoor -CommandName Write-SpoorLog
    }

    It 'geeft $null als VirusTotal niet in de configuratie staat' {
        Get-VTSignalInModule -Signal @(New-FileSignaal) -Data $script:Data -Config @{} | Should -BeNullOrEmpty
    }

    It 'geeft $null als VirusTotal.Enabled op $false staat' {
        Get-VTSignalInModule -Signal @(New-FileSignaal) -Data $script:Data -Config @{ VirusTotal = @{ Enabled = $false } } | Should -BeNullOrEmpty
    }

    It 'slaat over met reden bij -Skip (-NoVirusTotal), maar blijft wel zichtbaar' {
        $resultaat = Get-VTSignalInModule -Signal @(New-FileSignaal) -Data $script:Data -Config @{ VirusTotal = @{ Enabled = $true } } -Skip
        $resultaat.Status | Should -Be 'Overgeslagen'
        $resultaat.Reason | Should -Match 'NoVirusTotal'
        $resultaat.RuleResult.Id | Should -Be 'VT'
    }

    It 'slaat een bestand zonder bekende hash over' {
        $data = @{ C1 = @([PSCustomObject]@{ ProcessId = 1; ExecutablePath = 'C:\Users\Jan\AppData\Local\App\x.exe'; Sha256 = $null; SignatureStatus = 'Valid'; Signer = 'S' }) }
        $resultaat = Get-VTSignalInModule -Signal @(New-FileSignaal) -Data $data -Config @{ VirusTotal = @{ Enabled = $true } }
        $resultaat.Status | Should -Be 'OK'
        $resultaat.Requested | Should -Be 0
        $resultaat.Signals.Count | Should -Be 0
    }

    It 'geeft gewicht 5 (MaliciousWeight) vanaf de drempel, en combineert met R1 tot Kritiek' {
        Mock -ModuleName Spoor -CommandName Request-SpoorVirusTotalReport -MockWith {
            @([PSCustomObject]@{ Sha256 = ('a' * 64); Status = 'Gevonden'; Malicious = 5; Suspicious = 0; Harmless = 60; Undetected = 5; MeaningfulName = 'x'; FirstSeen = $null; Link = 'https://www.virustotal.com/gui/file/a'; FromCache = $false; CheckedAtUtc = (Get-Date).ToString('o') })
        }
        $resultaat = Get-VTSignalInModule -Signal @(New-FileSignaal) -Data $script:Data -Config @{ VirusTotal = @{ Enabled = $true } }
        $resultaat.Signals.Count | Should -Be 1
        $resultaat.Signals[0].RuleId | Should -Be 'VT'
        $resultaat.Signals[0].Weight | Should -Be 5
        $resultaat.Reports[0].Malicious | Should -Be 5

        $r1 = New-FileSignaal
        $bevinding = @(InModuleScope -ModuleName Spoor -Parameters @{ S = @($r1, $resultaat.Signals[0]) } {
                param($S)
                Merge-SpoorSignal -Signal $S -ComputerName 'PC-01' -Rule @([PSCustomObject]@{ Id = 'R1'; Recommendation = 'r1' }, [PSCustomObject]@{ Id = 'VT'; Recommendation = 'vt' })
            })
        $bevinding.Count | Should -Be 1
        $bevinding[0].Severity | Should -Be 'Kritiek'
        $bevinding[0].Rules -join ',' | Should -Be 'R1,VT'
    }

    It 'geeft gewicht 2 (LowDetectionWeight) bij 1-2 kwaadaardig of minstens 1 verdacht' {
        Mock -ModuleName Spoor -CommandName Request-SpoorVirusTotalReport -MockWith {
            @([PSCustomObject]@{ Sha256 = ('a' * 64); Status = 'Gevonden'; Malicious = 1; Suspicious = 0; Harmless = 60; Undetected = 5; MeaningfulName = 'x'; FirstSeen = $null; Link = 'link'; FromCache = $false; CheckedAtUtc = (Get-Date).ToString('o') })
        }
        $resultaat = Get-VTSignalInModule -Signal @(New-FileSignaal) -Data $script:Data -Config @{ VirusTotal = @{ Enabled = $true } }
        $resultaat.Signals[0].Weight | Should -Be 2
    }

    It 'geeft GEEN signaal bij 0 detecties, maar toont het rapport wel' {
        Mock -ModuleName Spoor -CommandName Request-SpoorVirusTotalReport -MockWith {
            @([PSCustomObject]@{ Sha256 = ('a' * 64); Status = 'Gevonden'; Malicious = 0; Suspicious = 0; Harmless = 68; Undetected = 2; MeaningfulName = 'x'; FirstSeen = $null; Link = 'link'; FromCache = $false; CheckedAtUtc = (Get-Date).ToString('o') })
        }
        $resultaat = Get-VTSignalInModule -Signal @(New-FileSignaal) -Data $script:Data -Config @{ VirusTotal = @{ Enabled = $true } }
        $resultaat.Signals.Count | Should -Be 0
        $resultaat.Reports.Count | Should -Be 1
        $resultaat.Reports[0].Harmless | Should -Be 68
    }

    It 'geeft gewicht 0 bij Onbekend, en telt NIET mee als aparte regel voor Kritiek (louter informatief)' {
        Mock -ModuleName Spoor -CommandName Request-SpoorVirusTotalReport -MockWith {
            @([PSCustomObject]@{ Sha256 = ('a' * 64); Status = 'Onbekend'; Malicious = $null; Suspicious = $null; Harmless = $null; Undetected = $null; MeaningfulName = $null; FirstSeen = $null; Link = 'link'; FromCache = $false; CheckedAtUtc = (Get-Date).ToString('o') })
        }
        $resultaat = Get-VTSignalInModule -Signal @(New-FileSignaal) -Data $script:Data -Config @{ VirusTotal = @{ Enabled = $true } }
        $resultaat.Signals.Count | Should -Be 1
        $resultaat.Signals[0].Weight | Should -Be 0

        # R1 (gewicht 1) + VT Onbekend (gewicht 0): geen TWEE regels met een echt signaal, dus
        # Waarschuwing, niet Kritiek. Het VT-signaal blijft wel gewoon in de bevinding staan.
        $r1 = New-FileSignaal
        $bevinding = @(InModuleScope -ModuleName Spoor -Parameters @{ S = @($r1, $resultaat.Signals[0]) } {
                param($S)
                Merge-SpoorSignal -Signal $S -ComputerName 'PC-01' -Rule @([PSCustomObject]@{ Id = 'R1'; Recommendation = 'r1' }, [PSCustomObject]@{ Id = 'VT'; Recommendation = 'vt' })
            })
        $bevinding[0].Severity | Should -Be 'Waarschuwing'
        $bevinding[0].Score | Should -Be 1
        $bevinding[0].Signals.RuleId | Should -Contain 'VT'
    }

    It 'gebruikt de drempels uit Analysis.VirusTotal' {
        Mock -ModuleName Spoor -CommandName Request-SpoorVirusTotalReport -MockWith {
            @([PSCustomObject]@{ Sha256 = ('a' * 64); Status = 'Gevonden'; Malicious = 2; Suspicious = 0; Harmless = 60; Undetected = 5; MeaningfulName = 'x'; FirstSeen = $null; Link = 'link'; FromCache = $false; CheckedAtUtc = (Get-Date).ToString('o') })
        }
        $config = @{ VirusTotal = @{ Enabled = $true }; Analysis = @{ VirusTotal = @{ MaliciousThreshold = 2; MaliciousWeight = 9; LowDetectionWeight = 1 } } }
        $resultaat = Get-VTSignalInModule -Signal @(New-FileSignaal) -Data $script:Data -Config $config
        $resultaat.Signals[0].Weight | Should -Be 9
    }

    It 'laat de analyse gewoon doorgaan als VirusTotal faalt (bv. geen sleutel)' {
        Mock -ModuleName Spoor -CommandName Request-SpoorVirusTotalReport -MockWith { throw 'Spoor: geen VirusTotal-API-sleutel gevonden.' }
        $resultaat = Get-VTSignalInModule -Signal @(New-FileSignaal) -Data $script:Data -Config @{ VirusTotal = @{ Enabled = $true } }
        $resultaat.Status | Should -Be 'Overgeslagen'
        $resultaat.Reason | Should -Match 'API-sleutel'
        $resultaat.Signals.Count | Should -Be 0
        $resultaat.Skipped | Should -Be 1
    }

    It 'kopieert de Evidence van het oorspronkelijke signaal, zodat de allowlist ook het VT-signaal onderdrukt' {
        Mock -ModuleName Spoor -CommandName Request-SpoorVirusTotalReport -MockWith {
            @([PSCustomObject]@{ Sha256 = ('a' * 64); Status = 'Gevonden'; Malicious = 5; Suspicious = 0; Harmless = 60; Undetected = 5; MeaningfulName = 'x'; FirstSeen = $null; Link = 'link'; FromCache = $false; CheckedAtUtc = (Get-Date).ToString('o') })
        }
        $origineel = New-FileSignaal
        $resultaat = Get-VTSignalInModule -Signal @($origineel) -Data $script:Data -Config @{ VirusTotal = @{ Enabled = $true } }
        $resultaat.Signals[0].Evidence[0].ProcessId | Should -Be $origineel.Evidence[0].ProcessId
    }
}
