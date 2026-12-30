<#
.SYNOPSIS
    Collector C4: aanmeldingen, accountwijzigingen, procesaanmaak, taken, diensten en gewiste
    logboeken uit Security/System, plus de audit-status en loggegevens zelf.

.DESCRIPTION
    Draait op de doel-pc in Windows PowerShell 5.1, standalone, en leest enkel. Vier soorten
    objecten, te onderscheiden met RecordType:
      - 'Event': één genormaliseerd event (zie hieronder)
      - 'AuditStatus': één audit-subcategorie (GUID), met Success/Failure zoals auditpol ze nu
        teruggeeft (zie Enable-SpoorLogging)
      - 'LogInfo': per logboek (Security, System) de maximale/huidige grootte, het aantal
        events en het oudste event
      - 'CollectionSummary': hoeveel events uitgesloten/als Spoor-voetafdruk geteld werden, en
        CurrentTimeUtc (zie Collectors/README.md)

    WAAROM AuditStatus en LogInfo hier, in een COLLECTOR? Een onderzoeker die GEEN events voor
    bv. procesaanmaak ziet, moet weten of dat komt omdat er niets gebeurde, of omdat audit
    daarvoor gewoon nooit aanstond (of het logboek al overschreven is). Zonder die twee
    records zou "niets gevonden" en "niet gelogd" op elkaar lijken.

.PARAMETER Options
    DaysBack, MaxEventsPerId, ExcludeLogonTypes, ExcludeAccounts (zie Collector.psd1) en
    SpoorAccountName (door de kern meegegeven, zie Invoke-SpoorComputerCollection): aanmeldingen
    van dat account worden niet als gewone uitsluiting, maar als 'Spoor-voetafdruk' geteld
    (zichtbaar in CollectionSummary, zie Fix 7).

.EXAMPLE
    .\Collect.ps1 -Options @{ DaysBack = 7 }
#>
[CmdletBinding()]
param(
    [hashtable]
    $Options
)

if ($null -eq $Options) {
    $Options = @{}
}
$dagenTerug = 7
if ($Options.Contains('DaysBack') -and $Options['DaysBack']) {
    $dagenTerug = [int]$Options['DaysBack']
}
$maxPerId = 2000
if ($Options.Contains('MaxEventsPerId') -and $Options['MaxEventsPerId']) {
    $maxPerId = [int]$Options['MaxEventsPerId']
}
# $script: HIER is ESSENTIEEL, niet enkel stijl: dit bestand draait als één groot, ANONIEM
# scriptblock (zie Get-SpoorCollector/Invoke-SpoorCollectorRun: & $Collector.ScriptBlock), niet
# als een echt .ps1-BESTAND. Een gewone, ongescopeerde toekenning ($x = ...) op het hoogste
# niveau van zo'n anoniem scriptblock komt WEL terecht in de eigen (lokale) scope van die ene
# aanroep, maar NIET in de 'script:'-scope die Test-SpoorEventUitgesloten hieronder leest: dat
# is, verrassend genoeg, een ANDERE scope. Zonder expliciet $script: op de toekenning zelf geeft
# Set-StrictMode daar dan ook "cannot be retrieved because it has not been set" - en dat gebeurt
# bij ELK event, want de SpoorAccountName-controle is daar de EERSTE, onvoorwaardelijke check.
$script:uitgeslotenLogonTypes = @(0, 5)
if ($Options.Contains('ExcludeLogonTypes')) {
    $script:uitgeslotenLogonTypes = @($Options['ExcludeLogonTypes'])
}
$script:uitgeslotenAccounts = @('SYSTEM', 'LOCAL SERVICE', 'NETWORK SERVICE', 'DWM-*', 'UMFD-*', '*$')
if ($Options.Contains('ExcludeAccounts')) {
    $script:uitgeslotenAccounts = @($Options['ExcludeAccounts'])
}
# Enkel gezet als de kern dit meegaf (zie Invoke-SpoorComputerCollection); zonder (bv. deze
# collector rechtstreeks aangeroepen) wordt er dan ook niets als Spoor-voetafdruk herkend. Moet
# ALTIJD gezet worden (ook als de optie ontbreekt, zie de WHY hierboven): anders crasht de EERSTE
# aanroep van Test-SpoorEventUitgesloten al, voor elk event, ongeacht SpoorAccountName.
$script:spoorAccountNaam = $null
if ($Options.Contains('SpoorAccountName') -and $Options['SpoorAccountName']) {
    $script:spoorAccountNaam = $Options['SpoorAccountName']
}

# Welke logs/EventId's we lezen, en onder welke (Nederlandse, genormaliseerde) Category.
$eventDefinities = @(
    @{ LogName = 'Security'; EventId = 4624; Category = 'Logon' }
    @{ LogName = 'Security'; EventId = 4625; Category = 'FailedLogon' }
    @{ LogName = 'Security'; EventId = 4720; Category = 'AccountCreated' }
    @{ LogName = 'Security'; EventId = 4722; Category = 'AccountEnabled' }
    @{ LogName = 'Security'; EventId = 4732; Category = 'GroupMemberAdded' }
    @{ LogName = 'Security'; EventId = 4688; Category = 'ProcessCreated' }
    @{ LogName = 'Security'; EventId = 4698; Category = 'TaskCreated' }
    @{ LogName = 'Security'; EventId = 1102; Category = 'LogCleared' }
    @{ LogName = 'System'; EventId = 7045; Category = 'ServiceInstalled' }
    @{ LogName = 'System'; EventId = 104; Category = 'LogCleared' }
)

function Get-SpoorEventDataTable {
    <#
    .SYNOPSIS
        Leest de EventData van een event in een hashtable (naam -> tekst).

    .DESCRIPTION
        NIET $Event.Message gebruiken: dat is een VERTAALDE, opgemaakte zin (traag om op te
        halen, en op een Nederlandse Windows bv. "Aanmelding is mislukt" in plaats van de
        Engelse brontekst), terwijl de velden in de onderliggende XML (EventData/Data, met hun
        Name-attribuut) altijd dezelfde, taalonafhankelijke namen hebben: SubjectUserName,
        TargetUserSid, IpAddress, ... Die lezen we dus rechtstreeks uit de XML.
    #>
    param($Gebeurtenis)

    $tabel = @{}
    try {
        $xml = [xml]$Gebeurtenis.ToXml()
        # NIET $xml.Event.EventData (een dynamische ETS-eigenschap): die gooit onder
        # Set-StrictMode -Version Latest een PropertyNotFoundException zodra <EventData>
        # gewoon niet bestaat (zoals bij 1102, dat enkel <UserData> heeft) - en dat vat de
        # catch hieronder dan op als "onleesbaar", waardoor de UserData-fallback nooit bereikt
        # wordt. Rules/Evaluate.ps1-scripts draaien altijd met StrictMode aan (zie
        # Rules/README.md), dus dit moet ook werken als een regel deze tabel ooit indirect
        # zou hergebruiken. SelectSingleNode is een ECHTE .NET-methode (geen ETS-eigenschap)
        # en geeft bij een ontbrekend element gewoon $null terug, ongeacht StrictMode.
        # local-name() negeert de xmlns van het event, zodat geen NamespaceManager nodig is.
        $eventDataNode = $xml.SelectSingleNode("//*[local-name()='EventData']")
        $datapunten = @()
        if ($null -ne $eventDataNode) {
            $datapunten = @($eventDataNode.ChildNodes | Where-Object { $_.NodeType -eq [System.Xml.XmlNodeType]::Element })
        }
        if ($datapunten.Count -gt 0) {
            foreach ($veld in $datapunten) {
                if ($null -ne $veld -and $veld.Name) {
                    $tabel[$veld.Name] = "$($veld.'#text')"
                }
            }
        } else {
            # Sommige events (bv. 1102, "Logboek gewist") bewaren hun velden NIET in EventData,
            # maar in UserData: één eigen, naar het event genoemd element (bv. LogFileCleared),
            # met de velden als GEWONE kind-elementen (geen Name-attribuut zoals bij
            # EventData/Data — de ELEMENTNAAM zelf is hier al de veldnaam). Generiek de kinderen
            # van het EERSTE UserData-element gebruiken, ongeacht hoe dat element zelf heet: zo
            # hoeft een later toegevoegd EventId met hetzelfde patroon dit niet opnieuw te fixen.
            $userDataNode = $xml.SelectSingleNode("//*[local-name()='UserData']")
            $userDataElement = $null
            if ($null -ne $userDataNode) {
                $userDataElement = $userDataNode.FirstChild
            }
            if ($null -ne $userDataElement) {
                foreach ($veld in $userDataElement.ChildNodes) {
                    if ($veld.NodeType -eq [System.Xml.XmlNodeType]::Element -and $veld.LocalName) {
                        $tabel[$veld.LocalName] = "$($veld.InnerText)"
                    }
                }
            }
        }
    } catch {
        # Geen (leesbare) EventData/UserData: de aanroeper vult dan gewoon minder velden in, geen fout
        Write-Verbose -Message "Geen leesbare EventData/UserData: $($_.Exception.Message)"
    }
    return $tabel
}

function Get-SpoorNormalizedField {
    <#
    .SYNOPSIS
        Zet de ruwe EventData van één event om naar de gemeenschappelijke, genormaliseerde velden.

    .DESCRIPTION
        Elk EventId gebruikt zijn EIGEN namen voor "hetzelfde soort" gegeven (bv. de SID van het
        doelaccount heet bij 4624 "TargetUserSid", maar bij 4720 "TargetSid"): dat wordt hier
        gelijkgetrokken, zodat de rest van Spoor (en een onderzoeker) niet per EventId een andere
        naam moet kennen.
    #>
    param([string]$Category, [int]$EventId, [hashtable]$Raw)

    $velden = @{
        SubjectUserName = $null; SubjectUserSid = $null; TargetUserName = $null; TargetUserSid = $null
        LogonType       = $null; SourceIp = $null; ProcessName = $null; CommandLine = $null
        ServiceName     = $null; ImagePath = $null; TaskName = $null; GroupName = $null; Summary = ''
    }

    switch ($Category) {
        'Logon' {
            $velden.SubjectUserName = $Raw['SubjectUserName']; $velden.SubjectUserSid = $Raw['SubjectUserSid']
            $velden.TargetUserName = $Raw['TargetUserName']; $velden.TargetUserSid = $Raw['TargetUserSid']
            $velden.LogonType = $Raw['LogonType']; $velden.SourceIp = $Raw['IpAddress']
            $velden.Summary = "Aanmelding van $($Raw['TargetUserName']) vanaf $($Raw['IpAddress']) (type $($Raw['LogonType']))."
        }
        'FailedLogon' {
            $velden.SubjectUserName = $Raw['SubjectUserName']; $velden.SubjectUserSid = $Raw['SubjectUserSid']
            $velden.TargetUserName = $Raw['TargetUserName']; $velden.TargetUserSid = $Raw['TargetUserSid']
            $velden.LogonType = $Raw['LogonType']; $velden.SourceIp = $Raw['IpAddress']
            $velden.Summary = "Mislukte aanmelding van $($Raw['TargetUserName']) vanaf $($Raw['IpAddress']) (type $($Raw['LogonType']))."
        }
        'AccountCreated' {
            $velden.SubjectUserName = $Raw['SubjectUserName']; $velden.SubjectUserSid = $Raw['SubjectUserSid']
            $velden.TargetUserName = $Raw['TargetUserName']; $velden.TargetUserSid = $Raw['TargetSid']
            $velden.Summary = "Account $($Raw['TargetUserName']) aangemaakt door $($Raw['SubjectUserName'])."
        }
        'AccountEnabled' {
            $velden.SubjectUserName = $Raw['SubjectUserName']; $velden.SubjectUserSid = $Raw['SubjectUserSid']
            $velden.TargetUserName = $Raw['TargetUserName']; $velden.TargetUserSid = $Raw['TargetSid']
            $velden.Summary = "Account $($Raw['TargetUserName']) ingeschakeld door $($Raw['SubjectUserName'])."
        }
        'GroupMemberAdded' {
            # Let op: bij DIT EventId is "TargetUserName" de naam van de GROEP, niet van het
            # toegevoegde lid (dat staat in MemberName/MemberSid) — vandaar de kruislingse mapping.
            $velden.SubjectUserName = $Raw['SubjectUserName']; $velden.SubjectUserSid = $Raw['SubjectUserSid']
            $velden.GroupName = $Raw['TargetUserName']
            $velden.TargetUserName = $Raw['MemberName']; $velden.TargetUserSid = $Raw['MemberSid']
            $velden.Summary = "$($Raw['MemberName']) toegevoegd aan de groep $($Raw['TargetUserName']) door $($Raw['SubjectUserName'])."
        }
        'ProcessCreated' {
            $velden.SubjectUserName = $Raw['SubjectUserName']; $velden.SubjectUserSid = $Raw['SubjectUserSid']
            $velden.ProcessName = $Raw['NewProcessName']; $velden.CommandLine = $Raw['CommandLine']
            $velden.Summary = "Proces $($Raw['NewProcessName']) gestart door $($Raw['SubjectUserName'])."
        }
        'TaskCreated' {
            $velden.SubjectUserName = $Raw['SubjectUserName']; $velden.SubjectUserSid = $Raw['SubjectUserSid']
            $velden.TaskName = $Raw['TaskName']
            $velden.Summary = "Geplande taak $($Raw['TaskName']) aangemaakt door $($Raw['SubjectUserName'])."
        }
        'ServiceInstalled' {
            # 7045 toont enkel het account waarONDER de dienst draait, niet wie ze installeerde
            $velden.ServiceName = $Raw['ServiceName']; $velden.ImagePath = $Raw['ImagePath']
            $velden.Summary = "Dienst $($Raw['ServiceName'])$(if ($Raw['AccountName']) { " (draait als $($Raw['AccountName']))" }) geïnstalleerd: $($Raw['ImagePath'])."
        }
        'LogCleared' {
            $velden.SubjectUserName = $Raw['SubjectUserName']; $velden.SubjectUserSid = $Raw['SubjectUserSid']
            # 1102 (Security) gaat altijd over het Security-logboek zelf; 104 (System, provider
            # Microsoft-Windows-Eventlog) geeft het gewiste logboek mee in Channel.
            $kanaal = 'Security'
            if ($EventId -eq 104) {
                $kanaal = $Raw['Channel']
            }
            $velden.Summary = "Logboek $kanaal gewist door $($Raw['SubjectUserName'])."
        }
    }

    return $velden
}

function Test-SpoorEventUitgesloten {
    <#
    .SYNOPSIS
        Zegt of (en waarom) een event niet meetelt: 'SpoorVoetafdruk', 'Uitgesloten' of niets.
    #>
    param([hashtable]$Velden, [string]$Category)

    # Het Spoor-account zelf EERST en APART (zie Fix 7): dat is geen "ruis om weg te filteren",
    # maar de aanmelding waarmee Spoor zelf op deze pc werkt.
    if ($script:spoorAccountNaam) {
        foreach ($naam in @($Velden.SubjectUserName, $Velden.TargetUserName)) {
            if ($naam -and $naam -like $script:spoorAccountNaam) {
                return 'SpoorVoetafdruk'
            }
        }
    }

    # Een gewist logboek is precies waarnaar regel R3 zoekt: nooit stilzwijgend uitsluiten,
    # ongeacht welk account het deed (ook niet als dat toevallig een "ruis"-account is).
    if ($Category -eq 'LogCleared') {
        return $null
    }

    if ($Category -in @('Logon', 'FailedLogon')) {
        # Bij 4624/4625 is SubjectUserName typisch winlogon/SYSTEM (wie de aanmelding
        # technisch opzette), NIET de persoon die aanmeldt: enkel TargetUserName (wie
        # aanmeldt) is hier de account om op te filteren. Subject meenemen zou vrijwel elke
        # interactieve aanmelding uitsluiten, want die heeft Subject = SYSTEM.
        if ($Velden.LogonType -and [int]$Velden.LogonType -in $script:uitgeslotenLogonTypes) {
            return 'Uitgesloten'
        }
        if ($Velden.TargetUserName) {
            foreach ($patroon in $script:uitgeslotenAccounts) {
                if ($Velden.TargetUserName -like $patroon) {
                    return 'Uitgesloten'
                }
            }
        }
        return $null
    }

    # Overige categorieën: SubjectUserName is hier de HANDELENDE account (wie deed het), en
    # dat is waar een ruis-account (SYSTEM, een dienstaccount, ...) zinvol te filteren is.
    if ($Velden.SubjectUserName) {
        foreach ($patroon in $script:uitgeslotenAccounts) {
            if ($Velden.SubjectUserName -like $patroon) {
                return 'Uitgesloten'
            }
        }
    }

    return $null
}

function ConvertTo-SpoorEvent {
    param($Gebeurtenis, [string]$Category, [hashtable]$Velden)

    [PSCustomObject]@{
        RecordType      = 'Event'
        TimeCreatedUtc  = $Gebeurtenis.TimeCreated.ToUniversalTime().ToString('o')
        LogName         = $Gebeurtenis.LogName
        EventId         = [int]$Gebeurtenis.Id
        RecordId        = [int64]$Gebeurtenis.RecordId
        Category        = $Category
        SubjectUserName = $Velden.SubjectUserName
        SubjectUserSid  = $Velden.SubjectUserSid
        TargetUserName  = $Velden.TargetUserName
        TargetUserSid   = $Velden.TargetUserSid
        LogonType       = $Velden.LogonType
        SourceIp        = $Velden.SourceIp
        ProcessName     = $Velden.ProcessName
        CommandLine     = $Velden.CommandLine
        ServiceName     = $Velden.ServiceName
        ImagePath       = $Velden.ImagePath
        TaskName        = $Velden.TaskName
        GroupName       = $Velden.GroupName
        Summary         = $Velden.Summary
        Key             = "$($Gebeurtenis.LogName)|$($Gebeurtenis.RecordId)".ToLowerInvariant()
    }
}

# ------------------------------------------------------------------ Events

$aantalUitgesloten = 0
$aantalSpoorVoetafdruk = 0

foreach ($definitie in $eventDefinities) {
    try {
        $filter = @{ LogName = $definitie.LogName; Id = $definitie.EventId; StartTime = (Get-Date).AddDays(-$dagenTerug) }
        $gevonden = @(Get-WinEvent -FilterHashtable $filter -MaxEvents $maxPerId -ErrorAction Stop)
    } catch {
        # "No events were found" is GEEN fout: er is dan gewoon niets van dat type gebeurd
        if ("$($_.Exception.Message)" -notmatch 'No events were found') {
            Write-Error -Message "$($definitie.LogName) ($($definitie.EventId)): $($_.Exception.Message)"
        }
        $gevonden = @()
    }

    foreach ($gebeurtenis in $gevonden) {
        $ruw = Get-SpoorEventDataTable -Gebeurtenis $gebeurtenis
        $velden = Get-SpoorNormalizedField -Category $definitie.Category -EventId $definitie.EventId -Raw $ruw

        $reden = Test-SpoorEventUitgesloten -Velden $velden -Category $definitie.Category
        if ($reden -eq 'SpoorVoetafdruk') {
            $aantalSpoorVoetafdruk++
            continue
        }
        if ($reden -eq 'Uitgesloten') {
            $aantalUitgesloten++
            continue
        }

        ConvertTo-SpoorEvent -Gebeurtenis $gebeurtenis -Category $definitie.Category -Velden $velden
    }
}

# ------------------------------------------------------------------ AuditStatus

try {
    $csvRegels = @(auditpol /get /category:* /r 2>&1)
    if ($LASTEXITCODE -eq 0) {
        foreach ($rij in ($csvRegels | ConvertFrom-Csv)) {
            $instelling = "$($rij.'Inclusion Setting')"
            [PSCustomObject]@{
                RecordType = 'AuditStatus'
                Guid       = $rij.'Subcategory GUID'
                Name       = $rij.Subcategory
                Success    = ($instelling -match 'Success')
                Failure    = ($instelling -match 'Failure')
            }
        }
    } else {
        Write-Error -Message "auditpol /get /category:* /r is mislukt (exitcode $LASTEXITCODE); mogelijk geen adminrechten."
    }
} catch {
    Write-Error -Message "De audit-status kon niet gelezen worden: $($_.Exception.Message)"
}

# ------------------------------------------------------------------ LogInfo

foreach ($logNaam in @('Security', 'System')) {
    try {
        $logInfo = Get-WinEvent -ListLog $logNaam -ErrorAction Stop
        $oudsteUtc = $null
        try {
            $oudsteEvent = Get-WinEvent -LogName $logNaam -MaxEvents 1 -Oldest -ErrorAction Stop
            $oudsteUtc = $oudsteEvent.TimeCreated.ToUniversalTime().ToString('o')
        } catch {
            # Leeg logboek (of net gewist): geen oudste event, geen fout
            Write-Verbose -Message "$($logNaam): geen oudste event ($($_.Exception.Message))"
        }
        [PSCustomObject]@{
            RecordType     = 'LogInfo'
            LogName        = $logNaam
            IsEnabled      = [bool]$logInfo.IsEnabled
            MaxSizeBytes   = [int64]$logInfo.MaximumSizeInBytes
            EventCount     = [int64]$logInfo.RecordCount
            OldestEventUtc = $oudsteUtc
            Error          = $null
        }
    } catch {
        [PSCustomObject]@{
            RecordType     = 'LogInfo'
            LogName        = $logNaam
            IsEnabled      = $null
            MaxSizeBytes   = $null
            EventCount     = $null
            OldestEventUtc = $null
            Error          = $_.Exception.Message
        }
    }
}

# ------------------------------------------------------------------ Samenvatting

# Bewust als allerlaatste: CurrentTimeUtc hoort het moment te zijn waarop de collector klaar
# is (zie Collectors/README.md), niet het moment waarop ze begon.
[PSCustomObject]@{
    RecordType          = 'CollectionSummary'
    ExcludedCount       = $aantalUitgesloten
    SpoorFootprintCount = $aantalSpoorVoetafdruk
    CurrentTimeUtc      = (Get-Date).ToUniversalTime().ToString('o')
}
