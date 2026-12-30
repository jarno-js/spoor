BeforeAll {
    $script:Map = Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Rules\UnusualPort'

    function New-NetworkItem {
        param(
            [string]$Direction = 'Outbound', [string]$State = 'Established', [int]$LocalPort = 51000, [int]$RemotePort = 443,
            [string]$LocalAddress = '192.168.1.50', [string]$RemoteAddress = '8.8.8.8', [bool]$IsPrivateRemote = $false,
            [bool]$IsLoopback = $false, [bool]$IsSpoorFootprint = $false, [int]$OwningProcess = 1000,
            [string]$ProcessName = 'test.exe', [string]$ProcessPath = 'C:\Users\jan\AppData\test.exe', [string]$Key = 'tcp|key|1'
        )
        [PSCustomObject]@{
            Protocol = 'TCP'; State = $State; LocalAddress = $LocalAddress; LocalPort = $LocalPort
            RemoteAddress = $RemoteAddress; RemotePort = $RemotePort; OwningProcess = $OwningProcess
            ProcessName = $ProcessName; ProcessPath = $ProcessPath; ProcessCreated = $null
            IsLoopback = $IsLoopback; IsPrivateRemote = $IsPrivateRemote; Direction = $Direction
            IsSpoorFootprint = $IsSpoorFootprint; Key = $Key
        }
    }

    function Invoke-Regel {
        param([object[]]$Network, [hashtable]$AllowedPorts = @{}, [hashtable]$ExtraOptions = @{})
        Set-StrictMode -Version Latest
        $metadata = Import-PowerShellDataFile -Path (Join-Path -Path $script:Map -ChildPath 'Rule.psd1')
        $opties = $metadata.DefaultOptions.Clone()
        foreach ($sleutel in $ExtraOptions.Keys) { $opties[$sleutel] = $ExtraOptions[$sleutel] }
        & (Join-Path -Path $script:Map -ChildPath 'Evaluate.ps1') -Context @{
            ComputerName = 'PC-01'; Collectors = @{ Network = $Network }; BaselineDiff = $null; Options = $opties; AllowedPorts = $AllowedPorts; TrustedPublishers = @()
        }
    }
}

Describe 'Regel R4 UnusualPort' {
    It 'geeft een signaal voor een niet-toegelaten uitgaande poort' {
        $signalen = @(Invoke-Regel -Network @(New-NetworkItem))
        $signalen.Count | Should -Be 1
        $signalen[0].SubjectType | Should -Be 'File'
        $signalen[0].SubjectKey | Should -Be 'c:\users\jan\appdata\test.exe'
        $signalen[0].MitreAttack | Should -Contain 'T1571'
    }

    It 'geeft niets voor een poort die globaal toegelaten is' {
        @(Invoke-Regel -Network @(New-NetworkItem -RemotePort 443) -AllowedPorts @{ Global = @(443) }) | Should -BeNullOrEmpty
    }

    It 'geeft niets voor een poort die enkel voor dit proces toegelaten is (niet hoofdlettergevoelig)' {
        $netwerk = @(New-NetworkItem -RemotePort 3478 -ProcessName 'Teams.exe')
        @(Invoke-Regel -Network $netwerk -AllowedPorts @{ PerProcess = @{ 'teams.exe' = @(3478) } }) | Should -BeNullOrEmpty
    }

    It 'geeft een hoger gewicht als de externe poort niet privaat is' {
        $privaat = @(Invoke-Regel -Network @(New-NetworkItem -IsPrivateRemote $true))
        $publiek = @(Invoke-Regel -Network @(New-NetworkItem -IsPrivateRemote $false))
        $publiek[0].Weight | Should -BeGreaterThan $privaat[0].Weight
    }

    It 'geeft een signaal voor een niet-toegelaten luisterende poort, met de Listen-titel' {
        $signalen = @(Invoke-Regel -Network @(New-NetworkItem -Direction 'Listen' -State 'Listen' -LocalPort 4444 -RemoteAddress $null -RemotePort $null))
        $signalen.Count | Should -Be 1
        $signalen[0].Title | Should -Match 'achterdeur'
    }

    It 'geeft niets voor een loopback-verbinding (IgnoreLoopback)' {
        @(Invoke-Regel -Network @(New-NetworkItem -IsLoopback $true)) | Should -BeNullOrEmpty
    }

    It 'geeft niets voor een proces onder C:\Windows (IgnoreProcessPaths)' {
        @(Invoke-Regel -Network @(New-NetworkItem -ProcessPath 'C:\Windows\System32\svchost.exe')) | Should -BeNullOrEmpty
    }

    It 'geeft niets voor Spoor''s eigen voetafdruk' {
        @(Invoke-Regel -Network @(New-NetworkItem -IsSpoorFootprint $true)) | Should -BeNullOrEmpty
    }

    It 'geeft niets voor een inkomende (Inbound) verbinding: de externe poort is toeval' {
        @(Invoke-Regel -Network @(New-NetworkItem -Direction 'Inbound' -RemotePort 55000)) | Should -BeNullOrEmpty
    }

    It 'groepeert meerdere verbindingen van hetzelfde proces naar dezelfde poort tot één signaal' {
        $netwerk = @(
            (New-NetworkItem -RemoteAddress '8.8.8.8' -Key 'tcp|a|1')
            (New-NetworkItem -RemoteAddress '8.8.4.4' -Key 'tcp|a|2')
        )
        $signalen = @(Invoke-Regel -Network $netwerk)
        $signalen.Count | Should -Be 1
        $signalen[0].Detail | Should -Match '8\.8\.8\.8'
        $signalen[0].Detail | Should -Match '8\.8\.4\.4'
        $signalen[0].Evidence.Count | Should -Be 2
    }

    It 'combineert met een R1-signaal over hetzelfde bestand tot Kritiek (Merge-SpoorSignal)' {
        . (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Private\Merge-SpoorSignal.ps1')
        $pad = 'c:\users\jan\appdata\test.exe'
        $r4 = @(Invoke-Regel -Network @(New-NetworkItem -ProcessPath $pad))
        $r1 = [PSCustomObject]@{
            RuleId = 'R1'; SubjectType = 'File'; SubjectKey = $pad; Subject = $pad
            Title = 'Niet-ondertekend programma in een gebruikersmap'; Detail = ''; Weight = 3; MitreAttack = @('T1036')
            Evidence = @(); Timestamp = $null
        }
        $bevindingen = Merge-SpoorSignal -Signal ($r4 + $r1) -ComputerName 'PC-01'
        $bevindingen.Count | Should -Be 1
        $bevindingen[0].Severity | Should -Be 'Kritiek'
    }

    It 'geeft een gewicht-0 Info-signaal (geen Waarschuwing) als het procespad onbekend blijft' {
        # Niet langer een normale Waarschuwing op basis van enkel de procesnaam: malware kan
        # zich net zo goed "svchost.exe" noemen (zie Collectors/Network/Collect.ps1 en
        # Rules/README.md voor de volledige WHY).
        $signalen = @(Invoke-Regel -Network @(New-NetworkItem -ProcessPath $null -ProcessName 'raar.exe' -OwningProcess 4321))
        $signalen.Count | Should -Be 1
        $signalen[0].SubjectType | Should -Be 'Process'
        $signalen[0].SubjectKey | Should -Be 'raar.exe|4321'
        $signalen[0].Weight | Should -Be 0
        $signalen[0].Title | Should -Match 'niet bepaald worden'
    }

    It 'geeft nog steeds een normale Waarschuwing voor een bekend, niet-Windows pad op een ongebruikelijke poort' {
        # Regressie-vangnet: de nieuwe "pad onbekend"-afhandeling mag de gewone detectie voor een
        # ECHT bekend pad niet verzwakken.
        $signalen = @(Invoke-Regel -Network @(New-NetworkItem -Direction 'Listen' -State 'Listen' -LocalPort 4444 -RemoteAddress $null -RemotePort $null -ProcessPath 'C:\Users\jan\AppData\Roaming\raar.exe'))
        $signalen.Count | Should -Be 1
        $signalen[0].SubjectType | Should -Be 'File'
        $signalen[0].Weight | Should -BeGreaterThan 0
        $signalen[0].Title | Should -Match 'achterdeur'
    }
}
