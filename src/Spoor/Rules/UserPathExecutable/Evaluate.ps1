<#
.SYNOPSIS
    Regel R1: programma's in een gebruikersmap zonder vertrouwde uitgever.

.DESCRIPTION
    Gewone programma's staan in Program Files of Windows, waar enkel een admin mag schrijven.
    Malware die geen admin is, kan enkel in de mappen van de gebruiker terecht. Veel echte
    programma's (Discord, VS Code) staan daar ook; het verschil zit in de handtekening.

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

# Signer is een volledige certificaatnaam (C1) of enkel de naam (C2). Elk onderdeel wordt na
# elkaar gelezen: gewoon zoeken naar 'O=' zou ook tekst binnen een ander veld vinden, en die
# kan een aanvaller kiezen.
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

$opties = $Context.Options
$bronnen = @(
    @{ Collector = 'Processes'; Id = 'C1'; Pad = 'ExecutablePath'; Verwijzing = 'ProcessId'; Tijd = 'CreationDate'; Woord = 'proces(sen)' }
    @{ Collector = 'Autostarts'; Id = 'C2'; Pad = 'ImagePath'; Verwijzing = 'Key'; Tijd = 'LastModified'; Woord = 'autostart(s)' }
)

foreach ($bron in $bronnen) {
    if (-not $Context.Collectors.ContainsKey($bron.Collector)) {
        continue
    }

    # Per bestand groeperen: twintig processen van hetzelfde programma zijn één aanwijzing
    $perBestand = [ordered]@{}
    foreach ($item in $Context.Collectors[$bron.Collector]) {
        # \\?\ is enkel een andere schrijfwijze van hetzelfde pad
        $pad = "$($item.($bron.Pad))" -replace '^\\\\\?\\', ''
        if (-not $pad -or @($opties.SuspiciousPaths | Where-Object { $pad -like $_ }).Count -eq 0) {
            continue
        }
        $sleutel = $pad.ToLowerInvariant()
        if (-not $perBestand.Contains($sleutel)) {
            $perBestand[$sleutel] = @{ Pad = $pad; Items = [System.Collections.Generic.List[object]]::new() }
        }
        $perBestand[$sleutel].Items.Add($item)
    }

    foreach ($sleutel in $perBestand.Keys) {
        $items = $perBestand[$sleutel].Items
        # Eén item zonder geldige handtekening is genoeg
        $slecht = $items | Where-Object { $_.SignatureStatus -ne 'Valid' } | Select-Object -First 1

        if ($null -ne $slecht) {
            $gewicht = $opties.UnsignedWeight
            $titel = 'Niet-ondertekend programma in een gebruikersmap'
            $uitleg = "Status van de handtekening: $($slecht.SignatureStatus)."
            if ("$($slecht.Error)" -match 'bestaat niet') {
                # Een autostart die naar een VERDWENEN bestand verwijst is typisch een restant
                # van een verwijderd of ge-update programma (bv. na een deïnstallatie), geen
                # aanvaller die zijn spoor verbergt. Lichter dan 'niet-ondertekend': de
                # handtekening kan hier sowieso niet gecontroleerd worden.
                $gewicht = $opties.MissingFileWeight
                $titel = 'Autostart naar een ontbrekend bestand'
                $uitleg = $slecht.Error
            } elseif (-not $slecht.SignatureStatus) {
                # Niet beweren wat we niet weten: bv. toegang geweigerd tijdens het controleren
                $titel = 'Programma in een gebruikersmap, handtekening niet te controleren'
                $uitleg = "De handtekening is niet gecontroleerd. $($slecht.Error)".Trim()
            }
        } else {
            $namen = @($items | ForEach-Object { Get-PublisherName -Signer $_.Signer } | Select-Object -Unique)
            if (@($namen | Where-Object { $_ -in $Context.TrustedPublishers }).Count -gt 0) {
                continue
            }
            $gewicht = $opties.UntrustedPublisherWeight
            $titel = 'Programma in een gebruikersmap van een onbekende uitgever'
            $uitleg = "Geldig ondertekend door $($namen -join ' / '), maar die staat niet in TrustedPublishers."
        }

        $eersteTijd = $items | ForEach-Object { $_.($bron.Tijd) } | Where-Object { $_ } | Sort-Object | Select-Object -First 1
        if ($eersteTijd -is [datetime]) {
            $eersteTijd = $eersteTijd.ToUniversalTime().ToString('o')
        }

        [PSCustomObject]@{
            RuleId      = 'R1'
            SubjectType = 'File'
            SubjectKey  = $sleutel
            Subject     = $perBestand[$sleutel].Pad
            Title       = $titel
            Detail      = "$uitleg Gezien bij $($items.Count) $($bron.Woord)."
            Weight      = [int]$gewicht
            MitreAttack = @('T1036')
            Evidence    = @($items | ForEach-Object { [PSCustomObject]@{ CollectorId = $bron.Id; $bron.Verwijzing = $_.($bron.Verwijzing) } })
            Timestamp   = $eersteTijd
        }
    }
}
