BeforeAll {
    $script:Collect = Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Collectors\Events\Collect.ps1'

    # Bouwt een nepevent met een ToXml() die écht XML teruggeeft (met Data-velden bij naam, zoals
    # de echte Windows Event Log), plus een Nederlandse .Message die de collector NOOIT mag
    # gebruiken (vertaald, traag om op te halen; zie Collect.ps1's uitleg bij
    # Get-SpoorEventDataTable).
    function New-TestEvent {
        param(
            [string]$LogName, [int]$EventId, [int64]$RecordId = 1, [datetime]$TimeCreated = (Get-Date).ToUniversalTime(),
            [hashtable]$Fields = @{},
            [string]$Message = 'Een Nederlandse boodschap die de collector moet negeren.'
        )
        $dataXml = (($Fields.GetEnumerator() | ForEach-Object { "<Data Name='$($_.Key)'>$($_.Value)</Data>" }) -join '')
        $xml = "<Event xmlns='http://schemas.microsoft.com/win/2004/08/events/event'><System><EventID>$EventId</EventID></System><EventData>$dataXml</EventData></Event>"
        $event = [PSCustomObject]@{ TimeCreated = $TimeCreated; LogName = $LogName; Id = $EventId; RecordId = $RecordId; Message = $Message }
        $event | Add-Member -MemberType ScriptMethod -Name ToXml -Value ([scriptblock]::Create("'$($xml -replace "'", "''")'").GetNewClosure()) -Force
        return $event
    }

    # Bouwt een nepevent rond een ECHTE, opgeslagen event-XML (zie tests\Collectors\Fixtures):
    # in tegenstelling tot New-TestEvent hierboven (die altijd zelf EventData opbouwt) test dit
    # ook de vorm van het event zelf, niet enkel de velden erin. Zie Event-1102-LogCleared.xml
    # voor de WHY: 1102 bewaart zijn velden in UserData, niet in EventData.
    function New-TestEventFromFixture {
        param([string]$FixtureFile, [string]$LogName, [int]$EventId, [int64]$RecordId = 1, [datetime]$TimeCreated = (Get-Date).ToUniversalTime())
        $xmlTekst = Get-Content -LiteralPath (Join-Path -Path $PSScriptRoot -ChildPath "Fixtures\$FixtureFile") -Raw
        $event = [PSCustomObject]@{ TimeCreated = $TimeCreated; LogName = $LogName; Id = $EventId; RecordId = $RecordId; Message = 'Een Nederlandse boodschap die de collector moet negeren.' }
        $event | Add-Member -MemberType ScriptMethod -Name ToXml -Value ([scriptblock]::Create("'$($xmlTekst -replace "'", "''")'").GetNewClosure()) -Force
        return $event
    }
}

Describe 'Collector C4 - Events' {
    BeforeEach {
        # Standaardmock: geen events voor een log/id-combinatie die hieronder niet apart
        # ingesteld wordt. "No events were found" is GEEN fout (zie Collect.ps1).
        Mock -CommandName Get-WinEvent -ParameterFilter { $FilterHashtable } -MockWith { throw 'No events were found matching the specified selection criteria.' }
        Mock -CommandName Get-WinEvent -ParameterFilter { $ListLog } -MockWith {
            [PSCustomObject]@{ IsEnabled = $true; MaximumSizeInBytes = 20MB; RecordCount = 123 }
        }
        Mock -CommandName Get-WinEvent -ParameterFilter { $LogName -and $Oldest } -MockWith {
            throw 'No events were found matching the specified selection criteria.'
        }
        Mock -CommandName auditpol -MockWith {
            $global:LASTEXITCODE = 0
            'Machine Name,Policy Target,Subcategory,Subcategory GUID,Inclusion Setting,Exclusion Setting'
            'PC01,System,Logon,{0CCE9215-69AE-11D9-BED3-505054503030},Success and Failure,'
            'PC01,System,Process Creation,{0CCE922B-69AE-11D9-BED3-505054503030},No Auditing,'
        }
    }

    It 'leest een 4624-aanmelding met de juiste velden, en negeert .Message' {
        Mock -CommandName Get-WinEvent -ParameterFilter { $FilterHashtable.LogName -eq 'Security' -and $FilterHashtable.Id -eq 4624 } -MockWith {
            New-TestEvent -LogName 'Security' -EventId 4624 -RecordId 100 -Fields @{
                SubjectUserName = 'SYSTEM'; SubjectUserSid = 'S-1-5-18'
                TargetUserName  = 'jan'; TargetUserSid = 'S-1-5-21-1-1001'
                LogonType       = '2'; IpAddress = '192.168.1.50'
            }
        }
        $events = @(& $script:Collect -Options @{} | Where-Object RecordType -EQ 'Event')
        $events.Count | Should -Be 1
        $events[0].Category | Should -Be 'Logon'
        $events[0].TargetUserName | Should -Be 'jan'
        $events[0].TargetUserSid | Should -Be 'S-1-5-21-1-1001'
        $events[0].LogonType | Should -Be '2'
        $events[0].SourceIp | Should -Be '192.168.1.50'
        $events[0].Key | Should -Be 'security|100'
        $events[0].Summary | Should -Not -Match 'Nederlandse boodschap'
    }

    It 'wisselt bij 4732 de velden om: TargetUserName is de GROEP, niet het nieuwe lid' {
        Mock -CommandName Get-WinEvent -ParameterFilter { $FilterHashtable.LogName -eq 'Security' -and $FilterHashtable.Id -eq 4732 } -MockWith {
            New-TestEvent -LogName 'Security' -EventId 4732 -Fields @{
                SubjectUserName = 'admin'; SubjectUserSid = 'S-1-5-21-1-500'
                TargetUserName  = 'Administrators'; MemberName = 'jan'; MemberSid = 'S-1-5-21-1-1001'
            }
        }
        $event = @(& $script:Collect -Options @{} | Where-Object Category -EQ 'GroupMemberAdded')
        $event.Count | Should -Be 1
        $event[0].GroupName | Should -Be 'Administrators'
        $event[0].TargetUserName | Should -Be 'jan'
        $event[0].TargetUserSid | Should -Be 'S-1-5-21-1-1001'
    }

    It 'leest bij 1102 het gewiste logboek (altijd Security) en het account' {
        Mock -CommandName Get-WinEvent -ParameterFilter { $FilterHashtable.LogName -eq 'Security' -and $FilterHashtable.Id -eq 1102 } -MockWith {
            New-TestEvent -LogName 'Security' -EventId 1102 -Fields @{ SubjectUserName = 'jan'; SubjectUserSid = 'S-1-5-21-1-1001' }
        }
        $event = @(& $script:Collect -Options @{} | Where-Object Category -EQ 'LogCleared')
        $event.Count | Should -Be 1
        $event[0].SubjectUserName | Should -Be 'jan'
        $event[0].SubjectUserSid | Should -Be 'S-1-5-21-1-1001'
        $event[0].Summary | Should -Match 'Security'
    }

    It 'leest bij een ECHTE 1102-gebeurtenis (UserData/LogFileCleared) het account uit UserData, niet EventData' {
        Mock -CommandName Get-WinEvent -ParameterFilter { $FilterHashtable.LogName -eq 'Security' -and $FilterHashtable.Id -eq 1102 } -MockWith {
            New-TestEventFromFixture -FixtureFile 'Event-1102-LogCleared.xml' -LogName 'Security' -EventId 1102 -RecordId 123456
        }
        $event = @(& $script:Collect -Options @{} | Where-Object Category -EQ 'LogCleared')
        $event.Count | Should -Be 1
        $event[0].SubjectUserName | Should -Be 'jan'
        $event[0].SubjectUserSid | Should -Be 'S-1-5-21-1111111111-2222222222-3333333333-1001'
        $event[0].Summary | Should -Match 'Security'
        $event[0].Summary | Should -Match 'jan'
    }

    It 'leest bij 104 het gewiste logboek uit Channel (geen SID-veld)' {
        Mock -CommandName Get-WinEvent -ParameterFilter { $FilterHashtable.LogName -eq 'System' -and $FilterHashtable.Id -eq 104 } -MockWith {
            New-TestEvent -LogName 'System' -EventId 104 -Fields @{ SubjectUserName = 'jan'; Channel = 'Application' }
        }
        # Eerst op RecordType filteren (elk record heeft dat veld): LogInfo/AuditStatus/
        # CollectionSummary hebben geen Category, en dat gooit een fout onder StrictMode
        # (kan aanstaan door een andere testfile eerder in dezelfde Pester-run).
        $event = @(& $script:Collect -Options @{} | Where-Object RecordType -EQ 'Event' | Where-Object Category -EQ 'LogCleared' | Where-Object LogName -EQ 'System')
        $event.Count | Should -Be 1
        $event[0].SubjectUserSid | Should -BeNullOrEmpty
        $event[0].Summary | Should -Match 'Application'
    }

    It 'telt een uitgesloten logontype mee als Uitgesloten, niet als event' {
        Mock -CommandName Get-WinEvent -ParameterFilter { $FilterHashtable.LogName -eq 'Security' -and $FilterHashtable.Id -eq 4624 } -MockWith {
            New-TestEvent -LogName 'Security' -EventId 4624 -Fields @{ TargetUserName = 'SYSTEM'; LogonType = '5' }
        }
        $resultaat = @(& $script:Collect -Options @{})
        @($resultaat | Where-Object RecordType -EQ 'Event').Count | Should -Be 0
        (@($resultaat | Where-Object RecordType -EQ 'CollectionSummary')[0]).ExcludedCount | Should -Be 1
    }

    It 'telt het Spoor-account zelf apart, als Spoor-voetafdruk' {
        Mock -CommandName Get-WinEvent -ParameterFilter { $FilterHashtable.LogName -eq 'Security' -and $FilterHashtable.Id -eq 4624 } -MockWith {
            New-TestEvent -LogName 'Security' -EventId 4624 -Fields @{ TargetUserName = 'spoor-admin'; LogonType = '3' }
        }
        $resultaat = @(& $script:Collect -Options @{ SpoorAccountName = 'spoor-admin' })
        @($resultaat | Where-Object RecordType -EQ 'Event').Count | Should -Be 0
        (@($resultaat | Where-Object RecordType -EQ 'CollectionSummary')[0]).SpoorFootprintCount | Should -Be 1
    }

    It '"geen events" voor een log/id is geen fout' {
        { & $script:Collect -Options @{} } | Should -Not -Throw
    }

    It 'crasht niet onder Set-StrictMode zonder SpoorAccountName, ook aangeroepen als scriptblock (zoals Invoke-SpoorCollectorRun doet)' {
        # Get-SpoorCollector/Invoke-SpoorCollectorRun laden dit bestand NIET via zijn PAD (zoals
        # $script:Collect hierboven in alle andere tests van dit bestand), maar als TEKST in een
        # ANONIEM scriptblock (zie Get-SpoorCollector.ps1: [scriptblock]::Create(Get-Content ...))
        # en roepen dát aan met &. Een gewone, ONGESCOPEERDE toekenning op het hoogste niveau (zoals
        # $spoorAccountNaam = $null zonder 'script:') komt in zo'n anoniem scriptblock WEL terecht
        # in de lokale scope van die ene aanroep, maar NIET in de 'script:'-scope die
        # Test-SpoorEventUitgesloten hieronder leest - verrassend genoeg zijn dat twee andere
        # scopes. Dit bestand zelf zet StrictMode nergens aan (zie de collectors-conventie:
        # standalone scripts draaien op de doel-pc in 5.1, niet in de module), dus de crash komt
        # enkel bovendrijven als de AANROEPER al StrictMode aan heeft staan - en dat is precies
        # wat er in het echt gebeurt: Invoke-SpoorCollectorRun roept dit scriptblock aan van
        # BINNEN de Spoor-module, die zelf overal Set-StrictMode -Version Latest zet (zie
        # memory/Spoor-conventies). Daarom hier expliciet nabootsen. Alle andere tests hierboven
        # roepen dit bestand via zijn PAD aan, zonder StrictMode in de aanroeper: die hadden deze
        # echte bug (gevonden via de integratietest op een echt toestel) dus NOOIT kunnen vangen.
        Mock -CommandName Get-WinEvent -ParameterFilter { $FilterHashtable.LogName -eq 'Security' -and $FilterHashtable.Id -eq 4624 } -MockWith {
            New-TestEvent -LogName 'Security' -EventId 4624 -Fields @{ TargetUserName = 'jan'; LogonType = '2' }
        }
        Set-StrictMode -Version Latest
        $alsScriptblock = [scriptblock]::Create((Get-Content -LiteralPath $script:Collect -Raw))
        # $resultaat BUITEN de { } van Should -Not -Throw vullen: die scriptblock draait in zijn
        # EIGEN scope, dus een toekenning erbinnen zou de $resultaat hier nooit bereiken.
        { & $alsScriptblock -Options @{} } | Should -Not -Throw
        $resultaat = @(& $alsScriptblock -Options @{})
        @($resultaat | Where-Object RecordType -EQ 'Event').Count | Should -Be 1
    }

    It 'geeft AuditStatus-records bij GUID terug' {
        $status = @(& $script:Collect -Options @{} | Where-Object RecordType -EQ 'AuditStatus')
        ($status | Where-Object Guid -EQ '{0CCE9215-69AE-11D9-BED3-505054503030}').Success | Should -Be $true
        ($status | Where-Object Guid -EQ '{0CCE922B-69AE-11D9-BED3-505054503030}').Success | Should -Be $false
    }

    It 'geeft een LogInfo-record per logboek terug, ook als het leeg is' {
        $logs = @(& $script:Collect -Options @{} | Where-Object RecordType -EQ 'LogInfo')
        $logs.Count | Should -Be 2
        ($logs | Where-Object LogName -EQ 'Security').EventCount | Should -Be 123
        ($logs | Where-Object LogName -EQ 'Security').OldestEventUtc | Should -BeNullOrEmpty
    }

    It 'geeft CurrentTimeUtc mee in de samenvatting' {
        $samenvatting = @(& $script:Collect -Options @{} | Where-Object RecordType -EQ 'CollectionSummary')
        $samenvatting.Count | Should -Be 1
        { [datetime]$samenvatting[0].CurrentTimeUtc } | Should -Not -Throw
    }
}
