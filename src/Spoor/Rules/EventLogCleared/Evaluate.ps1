<#
.SYNOPSIS
    Regel R3: het Security- of System-logboek is gewist, of een verwachte audit-subcategorie
    staat uit.

.DESCRIPTION
    Een gewist logboek is op zich al een sterke aanwijzing (T1070.001, "sporen wissen"): wie
    niets te verbergen heeft, wist zelden het hele logboek. Toch blijft hier het principe van
    Merge-SpoorSignal gelden: "één regel geeft maximaal een Waarschuwing" (Kritiek vraagt
    signalen van MINSTENS TWEE VERSCHILLENDE regels over hetzelfde onderwerp, zie
    Merge-SpoorSignal.ps1), ook al voelt één enkel gewist logboek al ernstig aan. De reden is
    niet dat dit signaal zwak zou zijn, maar dat de combinatie-logica dat sowieso al afdwingt:
    zou R3 zelf al Kritiek willen zijn, dan zou het die regel per regel moeten omzeilen, en dan
    verliest "Kritiek" zijn betekenis (twee ONAFHANKELIJKE aanwijzingen). Wat wél gebeurt: komt
    hetzelfde account ook naar voren bij R2 (bv. net administrator geworden), dan combineren de
    twee signalen (zelfde SubjectKey = SID) vanzelf tot Kritiek. Dat is de bedoeling.

    Daarnaast: ontbreekt er audit op een subcategorie die Spoor verwacht, dan is dat GEEN
    aanwijzing van een aanval (Weight 0, Info) maar een waarschuwing over de METING zelf: zonder
    die audit-instelling zou een echte aanval daar gewoon niet in het logboek staan. Dat moet
    een onderzoeker weten VOOR hij concludeert dat "er niets gebeurd is".

.PARAMETER Context
    Zie Rules/README.md. Options.RequiredAuditSubcategories: zie Rule.psd1.

.EXAMPLE
    .\Evaluate.ps1 -Context $context
#>
[CmdletBinding()]
param(
    [hashtable]
    $Context
)

function New-Signal {
    <#
    .DESCRIPTION
        $Gewicht niet opgeven (dus $null) laat Invoke-SpoorRule het DefaultWeight van de regel
        invullen (zie Rules/README.md); 0 expliciet doorgeven (voor de audit-uit-waarschuwing)
        blijft dus wel degelijk 0.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Maakt enkel een object in het geheugen.')]
    param([string]$Type, [string]$Sleutel, [string]$Onderwerp, [string]$Titel, [string]$Detail, $Gewicht = $null, [hashtable]$Bewijs, $Tijd)

    if ($Tijd -is [datetime]) {
        $Tijd = $Tijd.ToUniversalTime().ToString('o')
    }
    [PSCustomObject]@{
        RuleId      = 'R3'
        SubjectType = $Type
        SubjectKey  = $Sleutel
        Subject     = $Onderwerp
        Title       = $Titel
        Detail      = $Detail
        Weight      = $Gewicht
        MitreAttack = @('T1070.001')
        Evidence    = @([PSCustomObject]$Bewijs)
        Timestamp   = $Tijd
    }
}

$events = @($Context.Collectors.Events)

# --------------------------------------------------------------- Gewist logboek

foreach ($item in ($events | Where-Object { $_.RecordType -eq 'Event' -and $_.Category -eq 'LogCleared' })) {
    # SubjectUserSid is de SID van wie het logboek wiste: met SID als SubjectKey combineert dit
    # vanzelf met een ander signaal over datzelfde account (bv. R2, zie DESCRIPTION hierboven).
    # Event 104 (System, Microsoft-Windows-Eventlog) heeft GEEN SID-veld in zijn schema (enkel
    # 1102, de Security-audit zelf, heeft dat); val dan terug op de naam.
    $sleutel = $item.SubjectUserSid
    if (-not $sleutel) {
        $sleutel = $item.SubjectUserName
    }

    $tijdTekst = $item.TimeCreatedUtc
    if ($tijdTekst -is [datetime]) {
        $tijdTekst = $tijdTekst.ToUniversalTime().ToString('o')
    }

    if ($sleutel) {
        $account = $item.SubjectUserName
        if (-not $account) {
            $account = $sleutel
        }
        New-Signal -Type 'Account' -Sleutel $sleutel -Onderwerp $account `
            -Titel "Logboek $($item.LogName) gewist door $account op $tijdTekst" `
            -Detail "Event $($item.EventId) in $($item.LogName): $($item.Summary)" `
            -Bewijs @{ CollectorId = 'C4'; Key = $item.Key } `
            -Tijd $item.TimeCreatedUtc
    } else {
        # GEEN account/SID bekend (bv. het veld kon niet gelezen worden, of een EventId zonder
        # subject-veld) mag een gewist logboek NOOIT stilzwijgend laten vallen: dat zou net het
        # makkelijkste pad zijn voor wie zijn eigen sporen wil wissen (ook zijn account onvindbaar
        # maken). Zonder account is het logboek zelf het onderwerp, niet een account: SubjectType
        # wordt dan 'Log' (zie Rules/README.md), met hetzelfde gewicht als hierboven.
        New-Signal -Type 'Log' -Sleutel "$($item.LogName)".ToLowerInvariant() -Onderwerp "Logboek $($item.LogName)" `
            -Titel "Logboek $($item.LogName) gewist (account onbekend) op $tijdTekst" `
            -Detail "Event $($item.EventId) in $($item.LogName): $($item.Summary)" `
            -Bewijs @{ CollectorId = 'C4'; Key = $item.Key } `
            -Tijd $item.TimeCreatedUtc
    }
}

# --------------------------------------------------------------- Audit-subcategorie uit

$auditStatus = @($events | Where-Object { $_.RecordType -eq 'AuditStatus' })

foreach ($subcat in $Context.Options.RequiredAuditSubcategories) {
    $huidig = $auditStatus | Where-Object { $_.Guid -eq $subcat.Guid } | Select-Object -First 1

    # Geen record (de collector kon de audit-status niet lezen, bv. zonder adminrechten) of
    # Success staat uit: in beide gevallen weten we niet of een aanval hier zou verschijnen.
    if ($null -eq $huidig -or -not $huidig.Success) {
        New-Signal -Type 'Log' -Sleutel "audit:$($subcat.Guid)" -Onderwerp $subcat.Name `
            -Titel "Auditing voor '$($subcat.Name)' staat uit: ontbrekende events betekenen niets" `
            -Detail "Zonder deze audit-instelling zou een gebeurtenis in deze categorie niet in het logboek verschijnen. Zie Enable-SpoorLogging om dit aan te zetten." `
            -Gewicht 0 `
            -Bewijs @{ CollectorId = 'C4'; Guid = $subcat.Guid }
    }
}
