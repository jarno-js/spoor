<#
.SYNOPSIS
    Regel R2: nieuwe of omgeleide autostarts, nieuwe accounts en nieuwe groepsleden.

.DESCRIPTION
    Wie binnenraakt, wil binnen blijven: met een programma dat vanzelf start, of met een eigen
    account. Beide zijn zichtbaar als een verschil met de baseline. Wat verdwenen is, geeft geen
    signaal; dat staat wel in het rapport bij de verschillen.

.PARAMETER Context
    Zie Rules/README.md.

.EXAMPLE
    .\Evaluate.ps1 -Context $context
#>
[CmdletBinding()]
param(
    [hashtable]
    $Context
)

function New-Signal {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Maakt enkel een object in het geheugen.')]
    param($Verschil, [string]$Type, [string]$Sleutel, [string]$Onderwerp, [string]$Titel, [string]$Detail, [int]$Gewicht, [string[]]$Techniek, $Tijd)

    if ($Tijd -is [datetime]) {
        $Tijd = $Tijd.ToUniversalTime().ToString('o')
    }
    [PSCustomObject]@{
        RuleId      = 'R2'
        SubjectType = $Type
        SubjectKey  = $Sleutel
        Subject     = $Onderwerp
        Title       = $Titel
        Detail      = $Detail
        Weight      = $Gewicht
        MitreAttack = $Techniek
        Evidence    = @([PSCustomObject]@{ CollectorId = $Verschil.CollectorId; Key = $Verschil.Key })
        Timestamp   = $Tijd
    }
}

$opties = $Context.Options

foreach ($verschil in $Context.BaselineDiff) {
    $item = $verschil.After
    if ($verschil.ChangeType -eq 'Verdwenen' -or $null -eq $item) {
        continue
    }

    if ($verschil.CollectorName -eq 'Autostarts') {
        # Bij voorkeur gaat het signaal over het BESTAND: enkel dan komt het samen met een
        # signaal van een andere regel over datzelfde bestand
        $pad = "$($item.ImagePath)" -replace '^\\\\\?\\', ''
        $type = 'File'
        $onderwerp = $pad
        if (-not $pad) {
            $type = 'Autostart'
            $pad = $verschil.Key
            $onderwerp = $item.Entry
        }
        # T1543 = dienst of driver, T1053 = geplande taak, T1547 = andere autostart bij het aanmelden
        $techniek = switch ($item.Category) {
            { $_ -in @('Services', 'Drivers') } { 'T1543' }
            'ScheduledTasks' { 'T1053' }
            default { 'T1547' }
        }
        $plaats = "$($item.Category), '$($item.Entry)' in $($item.Location), start: $($item.LaunchString)"

        if ($verschil.ChangeType -eq 'Nieuw') {
            New-Signal -Verschil $verschil -Type $type -Sleutel $pad.ToLowerInvariant() -Onderwerp $onderwerp -Titel 'Nieuwe autostart sinds de baseline' -Detail $plaats -Gewicht $opties.NewAutostartWeight -Techniek $techniek -Tijd $item.LastModified
        } else {
            $ander = @($verschil.Changes | Where-Object { $_.Property -in @('Sha256', 'ImagePath') })
            if ($ander.Count -gt 0) {
                $wijziging = @($ander | ForEach-Object { "$($_.Property): '$($_.Before)' -> '$($_.After)'" }) -join '; '
                New-Signal -Verschil $verschil -Type $type -Sleutel $pad.ToLowerInvariant() -Onderwerp $onderwerp -Titel 'Bestaande autostart verwijst nu naar een ander bestand' -Detail "$plaats. $wijziging" -Gewicht $opties.ChangedAutostartWeight -Techniek $techniek -Tijd $item.LastModified
            }
        }
    } elseif ($verschil.CollectorName -eq 'Accounts' -and $verschil.ChangeType -eq 'Nieuw') {
        if ($item.RecordType -eq 'Account') {
            New-Signal -Verschil $verschil -Type 'Account' -Sleutel $item.Sid -Onderwerp $item.Name -Titel 'Nieuw lokaal account sinds de baseline' -Detail "Account '$($item.Name)', ingeschakeld: $($item.Enabled)." -Gewicht $opties.NewAccountWeight -Techniek 'T1136'
        } else {
            # De SID van Administrators is in elke taal dezelfde, de naam niet
            $titel = 'Nieuw lid van een lokale groep'
            $gewicht = $opties.OtherGroupMemberWeight
            if ($item.GroupSid -eq 'S-1-5-32-544') {
                $titel = 'Nieuwe administrator sinds de baseline'
                $gewicht = $opties.NewAdminWeight
            }
            New-Signal -Verschil $verschil -Type 'Account' -Sleutel $item.MemberSid -Onderwerp $item.MemberName -Titel $titel -Detail "'$($item.MemberName)' zit nu in de groep '$($item.GroupName)'." -Gewicht $gewicht -Techniek 'T1098'
        }
    }
}
