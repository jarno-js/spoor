BeforeAll {
    $script:Map = Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Rules\NewSinceBaseline'

    function New-Verschil {
        param([string]$Collector, [string]$Soort, [hashtable]$Item, [object[]]$Wijzigingen = @())
        $object = [PSCustomObject]$Item
        [PSCustomObject]@{
            CollectorId = $(if ($Collector -eq 'Accounts') { 'C3' } else { 'C2' }); CollectorName = $Collector; ChangeType = $Soort; Key = 'de-sleutel'
            Changes = $Wijzigingen; Before = $(if ($Soort -ne 'Nieuw') { $object }); After = $(if ($Soort -ne 'Verdwenen') { $object })
        }
    }
    function New-Autostart {
        param([string]$Pad = 'C:\App\A.exe', [string]$Categorie = 'Logon')
        @{ Category = $Categorie; Entry = 'App'; Location = 'HKLM\Run'; LaunchString = 'a.exe'; ImagePath = $Pad; LastModified = $null }
    }
    function New-Lid {
        param([string]$GroepSid)
        @{ RecordType = 'GroupMember'; GroupName = 'Beheerders'; GroupSid = $GroepSid; MemberName = 'PC\boef'; MemberSid = 'S-1-5-21-1-2-3-1005' }
    }
    function Invoke-Regel {
        param([object[]]$Diff)
        Set-StrictMode -Version Latest
        $opties = (Import-PowerShellDataFile -Path (Join-Path -Path $script:Map -ChildPath 'Rule.psd1')).DefaultOptions
        & (Join-Path -Path $script:Map -ChildPath 'Evaluate.ps1') -Context @{ ComputerName = 'PC-01'; Collectors = @{}; BaselineDiff = $Diff; Options = $opties; TrustedPublishers = @() }
    }
}

Describe 'Regel R2 NewSinceBaseline' {
    It 'meldt een nieuwe autostart op het bestand, zodat hij met andere regels combineert' {
        $signaal = Invoke-Regel (New-Verschil 'Autostarts' 'Nieuw' (New-Autostart))
        $signaal.SubjectType | Should -Be 'File'
        $signaal.SubjectKey | Should -BeExactly 'c:\app\a.exe'
        $signaal.Weight | Should -Be 2
        $signaal.Evidence[0].Key | Should -Be 'de-sleutel'
    }

    It 'gebruikt de Key als het bestand niet bekend is' {
        $signaal = Invoke-Regel (New-Verschil 'Autostarts' 'Nieuw' (New-Autostart -Pad ''))
        $signaal.SubjectType | Should -Be 'Autostart'
        $signaal.SubjectKey | Should -Be 'de-sleutel'
    }

    It 'kiest de techniek bij de soort: <Categorie> is <Techniek>' -ForEach @(
        @{ Categorie = 'Services'; Techniek = 'T1543' }, @{ Categorie = 'Drivers'; Techniek = 'T1543' }
        @{ Categorie = 'ScheduledTasks'; Techniek = 'T1053' }, @{ Categorie = 'Logon'; Techniek = 'T1547' }
    ) {
        (Invoke-Regel (New-Verschil 'Autostarts' 'Nieuw' (New-Autostart -Categorie $Categorie))).MitreAttack | Should -Be $Techniek
    }

    It 'geeft een autostart met een andere <_> het hogere gewicht' -ForEach @('Sha256', 'ImagePath') {
        $signaal = Invoke-Regel (New-Verschil 'Autostarts' 'Gewijzigd' (New-Autostart) @([PSCustomObject]@{ Property = $_; Before = 'oud'; After = 'nieuw' }))
        $signaal.Weight | Should -Be 3
        $signaal.Detail | Should -Match "'oud' -> 'nieuw'"
    }

    It 'zwijgt over <Wat>' -ForEach @(
        @{ Wat = 'een andere wijziging'; Soort = 'Gewijzigd'; W = @([PSCustomObject]@{ Property = 'Enabled'; Before = $true; After = $false }) }
        @{ Wat = 'een verdwenen autostart'; Soort = 'Verdwenen'; W = @() }
    ) {
        Invoke-Regel (New-Verschil 'Autostarts' $Soort (New-Autostart) $W) | Should -BeNullOrEmpty
    }

    It 'geeft een nieuw account dat admin is twee signalen met dezelfde SubjectKey' {
        $signalen = @(Invoke-Regel @(
                New-Verschil 'Accounts' 'Nieuw' @{ RecordType = 'Account'; Name = 'boef'; Sid = 'S-1-5-21-1-2-3-1005'; Enabled = $true }
                New-Verschil 'Accounts' 'Nieuw' (New-Lid 'S-1-5-32-544')
            ))
        $signalen.Weight -join ',' | Should -Be '2,4'
        $signalen.SubjectType | Select-Object -Unique | Should -Be 'Account'
        $signalen.SubjectKey | Select-Object -Unique | Should -Be 'S-1-5-21-1-2-3-1005'
    }

    It 'geeft een lid van een andere groep een laag gewicht' {
        (Invoke-Regel (New-Verschil 'Accounts' 'Nieuw' (New-Lid 'S-1-5-32-545'))).Weight | Should -Be 1
    }

    It 'geeft niets terug zonder verschillen' {
        Invoke-Regel @() | Should -BeNullOrEmpty
    }
}
