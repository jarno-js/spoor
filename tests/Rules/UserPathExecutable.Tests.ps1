BeforeAll {
    $script:Map = Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Rules\UserPathExecutable'
    $script:Pad = 'C:\Users\Jan\AppData\Local\App\App.exe'

    function New-Proces {
        param([string]$Pad = $script:Pad, $Status = 'NotSigned', $Signer = $null, [int]$Id = 100)
        [PSCustomObject]@{ ProcessId = $Id; ExecutablePath = $Pad; SignatureStatus = $Status; Signer = $Signer; CreationDate = '2026-12-16T10:00:00Z'; Error = $null }
    }
    function New-Autostart {
        param([string]$Pad = $script:Pad, $Status = 'NotSigned', $Signer = $null, [string]$Key = 'k')
        [PSCustomObject]@{ Key = $Key; ImagePath = $Pad; SignatureStatus = $Status; Signer = $Signer; LastModified = $null; Error = $null }
    }
    function Invoke-Regel {
        param([hashtable]$Collectors)
        Set-StrictMode -Version Latest
        $context = @{
            ComputerName = 'PC-01'; Collectors = $Collectors; BaselineDiff = $null
            Options = (Import-PowerShellDataFile -Path (Join-Path -Path $script:Map -ChildPath 'Rule.psd1')).DefaultOptions
            TrustedPublishers = @('Microsoft Corporation', 'Discord Inc.')
        }
        & (Join-Path -Path $script:Map -ChildPath 'Evaluate.ps1') -Context $context
    }
}

Describe 'Regel R1 UserPathExecutable' {
    It 'geeft gewicht 3 voor een niet-ondertekend programma in AppData' {
        $signaal = @(Invoke-Regel @{ Processes = @(New-Proces) })
        $signaal.Count | Should -Be 1
        $signaal[0].Weight | Should -Be 3
        $signaal[0].SubjectType | Should -Be 'File'
        $signaal[0].SubjectKey | Should -BeExactly 'c:\users\jan\appdata\local\app\app.exe'
        $signaal[0].Title | Should -Match 'Niet-ondertekend'
        $signaal[0].Evidence[0].ProcessId | Should -Be 100
    }

    It 'geeft gewicht 1 voor een geldige handtekening van een onbekende uitgever' {
        $signaal = Invoke-Regel @{ Processes = @(New-Proces -Status 'Valid' -Signer 'CN="Onbekend, BV", O="Onbekend, BV", C=BE') }
        $signaal.Weight | Should -Be 1
        $signaal.Detail | Should -Match 'Onbekend, BV'
    }

    It 'zwijgt over <Wat>' -ForEach @(
        @{ Wat = 'Microsoft in System32'; P = 'C:\Windows\System32\svchost.exe'; S = 'Valid'; U = 'CN=Microsoft Windows, O=Microsoft Corporation' }
        @{ Wat = 'Discord in AppData (volledige naam)'; P = 'C:\Users\Jan\AppData\Local\Discord\Discord.exe'; S = 'Valid'; U = 'CN=Discord Inc., O=Discord Inc., C=US' }
        @{ Wat = 'Discord in AppData (enkel de naam)'; P = 'C:\Users\Jan\AppData\Local\Discord\Discord.exe'; S = 'Valid'; U = 'Discord Inc.' }
        @{ Wat = 'een proces zonder pad'; P = ''; S = $null; U = $null }
    ) {
        Invoke-Regel @{ Processes = @(New-Proces -Pad $P -Status $S -Signer $U) } | Should -BeNullOrEmpty
    }

    It 'vertrouwt een bekende naam niet als de handtekening ongeldig is' {
        (Invoke-Regel @{ Processes = @(New-Proces -Status 'HashMismatch' -Signer 'CN=Microsoft Corporation') }).Weight | Should -Be 3
    }

    It 'beweert niet dat een bestand niet ondertekend is als dat niet gecontroleerd kon worden' {
        (Invoke-Regel @{ Processes = @(New-Proces -Status $null) }).Title | Should -Match 'niet te controleren'
    }

    It 'geeft gewicht 1 (MissingFileWeight) aan een autostart die naar een ontbrekend bestand verwijst' {
        $autostart = New-Autostart -Status $null
        $autostart.Error = 'Het bestand bestaat niet'
        $signaal = Invoke-Regel @{ Autostarts = @($autostart) }
        $signaal.Weight | Should -Be 1
        $signaal.Title | Should -Match 'ontbrekend bestand'
    }

    It 'blijft UnsignedWeight geven als de handtekening om een andere reden niet te controleren was' {
        $autostart = New-Autostart -Status $null
        $autostart.Error = 'Toegang geweigerd'
        (Invoke-Regel @{ Autostarts = @($autostart) }).Weight | Should -Be 3
    }

    It 'maakt van 20 processen van hetzelfde bestand een signaal' {
        $processen = 1..20 | ForEach-Object { New-Proces -Id $_ -Pad $(if ($_ % 2) { $script:Pad } else { "\\?\$($script:Pad.ToUpperInvariant())" }) }
        $signaal = @(Invoke-Regel @{ Processes = $processen })
        $signaal.Count | Should -Be 1
        $signaal[0].Detail | Should -Match '20 proces'
        $signaal[0].Evidence.Count | Should -Be 20
    }

    It 'werkt met enkel Autostarts, en geeft met beide bronnen dezelfde SubjectKey' {
        @(Invoke-Regel @{ Autostarts = @(New-Autostart) }).Count | Should -Be 1
        $beide = @(Invoke-Regel @{ Processes = @(New-Proces); Autostarts = @(New-Autostart) })
        $beide.Count | Should -Be 2
        @($beide.SubjectKey | Select-Object -Unique).Count | Should -Be 1
    }
}
