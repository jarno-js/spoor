function Test-SpoorAllowlistDefinition {
    <#
    .SYNOPSIS
        Controleert de sleutel Allowlist uit de configuratie en geeft de fouten terug.

    .DESCRIPTION
        Elke uitzondering moet een reden hebben. Een allowlist is een blinde vlek die je zelf
        maakt: zonder reden weet niemand later nog of ze terecht is, en durft niemand ze te
        verwijderen.

    .PARAMETER Allowlist
        De waarde uit de configuratie.

    .PARAMETER RuleId
        De Id's van de bestaande regels.

    .EXAMPLE
        Test-SpoorAllowlistDefinition -Allowlist $config.Allowlist -RuleId 'R1', 'R2'

        Geeft per fout een tekst terug, of niets als alles in orde is.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowNull()]
        [AllowEmptyCollection()]
        [object]
        $Allowlist,

        [Parameter()]
        [AllowEmptyCollection()]
        [string[]]
        $RuleId = @()
    )

    if ($Allowlist -isnot [array]) {
        "Allowlist moet een lijst met uitzonderingen zijn, elk met een reden. De oude vorm (@{ Publishers = ...; Paths = ...; Hashes = ... }) wordt niet meer ondersteund. Voorbeeld: Allowlist = @( @{ Publisher = 'Discord Inc.'; Reason = 'Chatprogramma' } )"
        return
    }

    $nummer = 0
    foreach ($regel in $Allowlist) {
        $nummer++
        if ($regel -isnot [hashtable]) {
            "Allowlist, uitzondering ${nummer}: moet een hashtable zijn, bv. @{ Publisher = 'Discord Inc.'; Reason = 'Chatprogramma' }."
            continue
        }

        foreach ($sleutel in $regel.Keys) {
            if ($sleutel -notin @('Publisher', 'Path', 'Sha256', 'Reason', 'Rules')) {
                "Allowlist, uitzondering ${nummer}: de sleutel '$sleutel' bestaat niet. Beschikbaar: Publisher, Path, Sha256, Reason, Rules."
            }
        }
        if (-not $regel.Contains('Reason') -or [string]::IsNullOrWhiteSpace("$($regel['Reason'])")) {
            "Allowlist, uitzondering ${nummer}: Reason ontbreekt. Leg uit waarom dit toegelaten is."
        }

        $criteria = @('Publisher', 'Path', 'Sha256' | Where-Object { $regel.Contains($_) })
        if ($criteria.Count -eq 0) {
            "Allowlist, uitzondering ${nummer}: geef minstens Publisher, Path of Sha256 op."
        }
        foreach ($criterium in $criteria) {
            if ([string]::IsNullOrWhiteSpace("$($regel[$criterium])")) {
                "Allowlist, uitzondering ${nummer}: $criterium is leeg."
            }
        }
        # '*' of 'C:\*' zou stilletjes alle meldingen uitzetten
        if ("$($regel['Path'])" -and "$($regel['Path'])" -match '^([A-Za-z]:)?[\\/*?.]+$') {
            "Allowlist, uitzondering ${nummer}: Path '$($regel['Path'])' is te ruim en zou alles onderdrukken."
        }
        if ("$($regel['Sha256'])" -and "$($regel['Sha256'])" -notmatch '^[0-9A-Fa-f]{64}$') {
            "Allowlist, uitzondering ${nummer}: Sha256 moet uit 64 hexadecimale tekens bestaan."
        }
        foreach ($id in @($regel['Rules'] | Where-Object { $_ })) {
            if ($id -notin $RuleId) {
                "Allowlist, uitzondering ${nummer}: de regel '$id' bestaat niet. Gebruik de Id: $($RuleId -join ', ')."
            }
        }
    }
}
