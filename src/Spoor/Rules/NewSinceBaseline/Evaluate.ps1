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

# Signer is een volledige certificaatnaam (CN="Microsoft Windows", O=...) of enkel de naam. Een
# kopie van Get-SpoorPublisherName (Private/): regels gebruiken geen functies van Spoor, enkel
# wat in $Context zit (zie Rules/README.md).
function Get-PublisherName {
    param([string]$Signer)
    if (-not $Signer) {
        return
    }
    if ($Signer -notmatch '^[A-Za-z0-9.]+=') {
        return $Signer
    }
    foreach ($deel in [regex]::Matches($Signer, '\G(?:^|,\s*)([A-Za-z0-9.]+)=(?:"((?:[^"]|"")*)"|([^,"]*))')) {
        if ($deel.Groups[1].Value -in @('CN', 'O')) {
            ($deel.Groups[2].Value + $deel.Groups[3].Value).Replace('""', '"').Trim()
        }
    }
}

# Het ImagePath-deel van LaunchString weglaten, zodat enkel de ARGUMENTEN overblijven. Nodig om
# te zien of een wijziging ENKEL het pad raakt (typisch een update, zie Fix 6) of ook de manier
# waarop het programma gestart wordt.
function Get-LaunchArgument {
    param([string]$LaunchString, [string]$ImagePath)

    $tekst = "$LaunchString".Trim()
    if (-not $tekst -or -not $ImagePath) {
        return $tekst
    }
    foreach ($variant in @("`"$ImagePath`"", $ImagePath)) {
        if ($tekst.StartsWith($variant, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $tekst.Substring($variant.Length).Trim()
        }
    }
    return $tekst
}

# $true als dit item geldig ondertekend is door een uitgever uit TrustedPublishers
function Test-TrustedSignature {
    param($Item, [string[]]$TrustedPublishers)

    if ($Item.SignatureStatus -ne 'Valid') {
        return $false
    }
    $uitgever = Get-PublisherName -Signer $Item.Signer
    return @($uitgever | Where-Object { $_ -in $TrustedPublishers }).Count -gt 0
}

# Geeft de vertrouwde naam terug waarmee dit item geldig ondertekend is (CN of O kan beide
# matchen), of niets. Signer kan meerdere namen opleveren (CN EN O): met -eq zou je twee LIJSTEN
# vergelijken in plaats van "is het dezelfde uitgever", vandaar deze ene canonieke naam.
function Get-TrustedPublisherMatch {
    param($Item, [string[]]$TrustedPublishers)

    if ($Item.SignatureStatus -ne 'Valid') {
        return $null
    }
    return @(Get-PublisherName -Signer $Item.Signer) | Where-Object { $_ -in $TrustedPublishers } | Select-Object -First 1
}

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
            # Een NIEUWE autostart van een vertrouwde uitgever blijft een signaal (een aanvaller
            # kan een ondertekend Microsoft-programma misbruiken met eigen argumenten), maar
            # lichter: dat is vaker een gewone installatie dan een aanval.
            $titel = 'Nieuwe autostart sinds de baseline'
            $gewicht = $opties.NewAutostartWeight
            if (Test-TrustedSignature -Item $item -TrustedPublishers $Context.TrustedPublishers) {
                $titel = 'Nieuwe autostart sinds de baseline, van een vertrouwde uitgever'
                $gewicht = $opties.TrustedNewWeight
            }
            New-Signal -Verschil $verschil -Type $type -Sleutel $pad.ToLowerInvariant() -Onderwerp $onderwerp -Titel $titel -Detail $plaats -Gewicht $gewicht -Techniek $techniek -Tijd $item.LastModified
        } else {
            $ander = @($verschil.Changes | Where-Object { $_.Property -in @('Sha256', 'ImagePath') })
            if ($ander.Count -gt 0) {
                $wijziging = @($ander | ForEach-Object { "$($_.Property): '$($_.Before)' -> '$($_.After)'" }) -join '; '

                # Een update door een vertrouwde uitgever (bv. Defender-definities) verplaatst
                # vaak enkel het PAD (C:\Program Files\... -> C:\ProgramData\...\<versie>\...),
                # met zowel het oude als het nieuwe bestand geldig ondertekend door diezelfde
                # uitgever, en ONGEWIJZIGDE argumenten. Dat is geen aanvaller: enkel het pad
                # veranderen zonder de argumenten raakt niet hoe het programma gestart wordt.
                $voorUitgever = Get-TrustedPublisherMatch -Item $verschil.Before -TrustedPublishers $Context.TrustedPublishers
                $naUitgever = Get-TrustedPublisherMatch -Item $item -TrustedPublishers $Context.TrustedPublishers
                $beideVertrouwd = $voorUitgever -and $naUitgever -and ($voorUitgever -eq $naUitgever)
                $voorArgumenten = Get-LaunchArgument -LaunchString $verschil.Before.LaunchString -ImagePath $verschil.Before.ImagePath
                $naArgumenten = Get-LaunchArgument -LaunchString $item.LaunchString -ImagePath $item.ImagePath
                $argumentenGelijk = $voorArgumenten -eq $naArgumenten

                if ($beideVertrouwd -and $argumentenGelijk) {
                    $uitleg = "Zowel het oude als het nieuwe bestand is geldig ondertekend door dezelfde vertrouwde uitgever ($naUitgever), en de argumenten bleven gelijk: waarschijnlijk een update door die uitgever."
                    New-Signal -Verschil $verschil -Type $type -Sleutel $pad.ToLowerInvariant() -Onderwerp $onderwerp -Titel 'Bestaande autostart verwijst nu naar een ander bestand (waarschijnlijk een update)' -Detail "$plaats. $wijziging. $uitleg" -Gewicht $opties.TrustedUpdateWeight -Techniek $techniek -Tijd $item.LastModified
                } else {
                    New-Signal -Verschil $verschil -Type $type -Sleutel $pad.ToLowerInvariant() -Onderwerp $onderwerp -Titel 'Bestaande autostart verwijst nu naar een ander bestand' -Detail "$plaats. $wijziging" -Gewicht $opties.ChangedAutostartWeight -Techniek $techniek -Tijd $item.LastModified
                }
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
