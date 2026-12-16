function Test-SpoorAllowlist {
    <#
    .SYNOPSIS
        Zoekt de eerste uitzondering in de allowlist die bij een signaal past.

    .DESCRIPTION
        Verwijst een signaal naar meerdere items (bv. twintig processen), dan moeten ze ALLEMAAL
        bij dezelfde uitzondering passen. Anders zou één onschuldig item een verdacht item mee
        laten verdwijnen. Bevat een uitzondering meerdere criteria, dan gelden ze samen.

    .PARAMETER Signal
        Het signaal van een regel.

    .PARAMETER Item
        De bijhorende items, met Path, SignatureStatus, Signer en Sha256 (zie Get-SpoorSignalItem).

    .PARAMETER Allowlist
        De uitzonderingen uit de configuratie.

    .EXAMPLE
        Test-SpoorAllowlist -Signal $signaal -Item $items -Allowlist $config.Allowlist

        Geeft de overeenkomende uitzondering terug, of $null.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [PSCustomObject]
        $Signal,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [PSCustomObject[]]
        $Item,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [hashtable[]]
        $Allowlist
    )

    if ($Item.Count -eq 0) {
        return $null
    }

    foreach ($uitzondering in $Allowlist) {
        if ($uitzondering.Contains('Rules') -and $Signal.RuleId -notin $uitzondering.Rules) {
            continue
        }

        $past = $true
        foreach ($bestand in $Item) {
            if ($uitzondering.Contains('Path') -and $bestand.Path -notlike $uitzondering.Path) {
                $past = $false
            }
            if ($uitzondering.Contains('Sha256') -and $bestand.Sha256 -ne $uitzondering.Sha256) {
                $past = $false
            }
            # Zonder geldige handtekening is de naam van de uitgever waardeloos: iedereen kan
            # een certificaat maken met de naam 'Discord Inc.'
            if ($uitzondering.Contains('Publisher') -and ($bestand.SignatureStatus -ne 'Valid' -or $uitzondering.Publisher -notin (Get-SpoorPublisherName -Signer $bestand.Signer))) {
                $past = $false
            }
        }
        if ($past) {
            return $uitzondering
        }
    }
    return $null
}
