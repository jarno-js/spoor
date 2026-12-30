BeforeAll {
    $script:Map = Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Rules\EventLogCleared'
    # Enkel voor de "combineert tot Kritiek"-test: Merge-SpoorSignal zelf heeft zijn eigen
    # tests (Private/Analysis.Tests.ps1); hier gaat het enkel om het samenspel met R3.
    . (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Private\Merge-SpoorSignal.ps1')
    # Invoke-Regel hieronder roept Evaluate.ps1 via Invoke-SpoorRule aan (niet rechtstreeks):
    # enkel zo vult een signaal zonder eigen Weight automatisch DefaultWeight in, exact zoals
    # in productie (zie Invoke-SpoorRule.ps1 en het gewiste-logboeksignaal in Evaluate.ps1).
    . (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Private\Invoke-SpoorRule.ps1')

    function New-EventItem {
        param(
            [string]$Category = 'LogCleared', [string]$LogName = 'Security', [int]$EventId = 1102, [string]$RecordId = '100',
            [string]$SubjectUserName, [string]$SubjectUserSid, [string]$Summary = 'Logboek Security gewist.',
            [string]$TimeCreatedUtc = (Get-Date).ToUniversalTime().ToString('o')
        )
        [PSCustomObject]@{
            RecordType = 'Event'; TimeCreatedUtc = $TimeCreatedUtc; LogName = $LogName; EventId = $EventId; RecordId = $RecordId
            Category = $Category; SubjectUserName = $SubjectUserName; SubjectUserSid = $SubjectUserSid
            TargetUserName = $null; TargetUserSid = $null; LogonType = $null; SourceIp = $null; ProcessName = $null
            CommandLine = $null; ServiceName = $null; ImagePath = $null; TaskName = $null; GroupName = $null
            Summary = $Summary; Key = "$LogName|$RecordId".ToLowerInvariant()
        }
    }

    function New-AuditStatusItem {
        param([string]$Guid, [bool]$Success = $true, [bool]$Failure = $true)
        [PSCustomObject]@{ RecordType = 'AuditStatus'; Guid = $Guid; Name = 'Test'; Success = $Success; Failure = $Failure }
    }

    function Invoke-Regel {
        param([object[]]$Events)
        Set-StrictMode -Version Latest
        $metadata = Import-PowerShellDataFile -Path (Join-Path -Path $script:Map -ChildPath 'Rule.psd1')
        $rule = [PSCustomObject]@{
            Id = $metadata.Id; DefaultWeight = $metadata.DefaultWeight
            ScriptBlock = [scriptblock]::Create((Get-Content -LiteralPath (Join-Path -Path $script:Map -ChildPath 'Evaluate.ps1') -Raw))
        }
        $context = @{ ComputerName = 'PC-01'; Collectors = @{ Events = $Events }; BaselineDiff = $null; Options = $metadata.DefaultOptions; TrustedPublishers = @() }
        Invoke-SpoorRule -Rule $rule -Context $context
    }

    # Alle zes verwachte subcategorieën als AAN, zodat een test die enkel het gewiste
    # logboek wil beoordelen niet ook (onbedoeld) zes audit-uit-signalen krijgt.
    function Get-AlleAuditAan {
        $opties = (Import-PowerShellDataFile -Path (Join-Path -Path $script:Map -ChildPath 'Rule.psd1')).DefaultOptions
        @($opties.RequiredAuditSubcategories | ForEach-Object { New-AuditStatusItem -Guid $_.Guid })
    }
}

Describe 'Regel R3 EventLogCleared' {
    It 'geeft een signaal voor een gewist logboek, met SubjectKey = SubjectUserSid' {
        $events = @(New-EventItem -SubjectUserName 'jan' -SubjectUserSid 'S-1-5-21-1-1001') + (Get-AlleAuditAan)
        $signalen = @(Invoke-Regel -Events $events | Where-Object SubjectType -EQ 'Account')
        $signalen.Count | Should -Be 1
        $signalen[0].SubjectType | Should -Be 'Account'
        $signalen[0].SubjectKey | Should -Be 'S-1-5-21-1-1001'
        $signalen[0].Title | Should -Match 'Security'
        $signalen[0].Title | Should -Match 'jan'
        $signalen[0].MitreAttack | Should -Contain 'T1070.001'
    }

    It 'valt terug op de naam als er geen SID is (EventId 104 heeft die niet)' {
        $events = @(New-EventItem -LogName 'System' -EventId 104 -SubjectUserName 'jan' -SubjectUserSid $null) + (Get-AlleAuditAan)
        $signalen = @(Invoke-Regel -Events $events | Where-Object SubjectType -EQ 'Account')
        $signalen.Count | Should -Be 1
        $signalen[0].SubjectKey | Should -Be 'jan'
    }

    It 'geeft toch een signaal (SubjectType Log, niet Account) als er geen SID en geen naam bekend is' {
        # Een gewist logboek is ALTIJD verdacht, ook als niet bekend is WIE het deed: dat mag
        # nooit stilzwijgend vervallen (zie Evaluate.ps1 en Rules/README.md).
        $events = @(New-EventItem -SubjectUserName $null -SubjectUserSid $null -LogName 'Security') + (Get-AlleAuditAan)
        @(Invoke-Regel -Events $events | Where-Object SubjectType -EQ 'Account') | Should -BeNullOrEmpty
        $signalen = @(Invoke-Regel -Events $events | Where-Object SubjectType -EQ 'Log' | Where-Object SubjectKey -EQ 'security')
        $signalen.Count | Should -Be 1
        $signalen[0].Subject | Should -Be 'Logboek Security'
        $signalen[0].Weight | Should -Be 4
        $signalen[0].MitreAttack | Should -Contain 'T1070.001'
    }

    It 'geeft bij 104 (System) zonder account ook een signaal (SubjectType Log), met hetzelfde gewicht' {
        $events = @(New-EventItem -LogName 'System' -EventId 104 -SubjectUserName $null -SubjectUserSid $null -Summary 'Logboek Application gewist.') + (Get-AlleAuditAan)
        $signalen = @(Invoke-Regel -Events $events | Where-Object SubjectType -EQ 'Log' | Where-Object SubjectKey -EQ 'system')
        $signalen.Count | Should -Be 1
        $signalen[0].Weight | Should -Be 4
    }

    It 'combineert met een R2-signaal over hetzelfde account tot Kritiek (Merge-SpoorSignal)' {
        $events = @(New-EventItem -SubjectUserName 'jan' -SubjectUserSid 'S-1-5-21-1-1001') + (Get-AlleAuditAan)
        $r3 = @(Invoke-Regel -Events $events | Where-Object SubjectType -EQ 'Account')
        $r2 = [PSCustomObject]@{
            RuleId = 'R2'; SubjectType = 'Account'; SubjectKey = 'S-1-5-21-1-1001'; Subject = 'jan'
            Title = 'Nieuwe administrator sinds de baseline'; Detail = ''; Weight = 4; MitreAttack = @('T1098')
            Evidence = @(); Timestamp = $null
        }
        $bevindingen = Merge-SpoorSignal -Signal ($r3 + $r2) -ComputerName 'PC-01'
        $bevindingen.Count | Should -Be 1
        $bevindingen[0].Severity | Should -Be 'Kritiek'
        $bevindingen[0].Rules | Should -Be @('R2', 'R3')
    }

    It 'blijft Waarschuwing met enkel dit ene signaal (één regel = max Waarschuwing)' {
        $events = @(New-EventItem -SubjectUserName 'jan' -SubjectUserSid 'S-1-5-21-1-1001') + (Get-AlleAuditAan)
        $r3 = @(Invoke-Regel -Events $events | Where-Object SubjectType -EQ 'Account')
        $bevindingen = Merge-SpoorSignal -Signal $r3 -ComputerName 'PC-01'
        $bevindingen[0].Severity | Should -Be 'Waarschuwing'
    }

    It 'geeft een gewicht-0 Info-signaal (SubjectType Log) als een verwachte subcategorie uitstaat' {
        $opties = (Import-PowerShellDataFile -Path (Join-Path -Path $script:Map -ChildPath 'Rule.psd1')).DefaultOptions
        $alleAanBehalveEen = @($opties.RequiredAuditSubcategories | Select-Object -Skip 1 | ForEach-Object { New-AuditStatusItem -Guid $_.Guid })
        $signalen = @(Invoke-Regel -Events $alleAanBehalveEen | Where-Object SubjectType -EQ 'Log')

        $signalen.Count | Should -Be 1
        $signalen[0].Weight | Should -Be 0
        $signalen[0].Title | Should -Match 'staat uit'
    }

    It 'geeft geen audit-uit-signaal als alle verwachte subcategorieën aanstaan' {
        @(Invoke-Regel -Events (Get-AlleAuditAan) | Where-Object SubjectType -EQ 'Log') | Should -BeNullOrEmpty
    }

    It 'behandelt een ontbrekende AuditStatus (bv. geen adminrechten) ook als "staat uit"' {
        $signalen = @(Invoke-Regel -Events @() | Where-Object SubjectType -EQ 'Log')
        $signalen.Count | Should -Be 6
    }
}
