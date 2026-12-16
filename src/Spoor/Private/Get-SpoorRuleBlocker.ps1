function Get-SpoorRuleBlocker {
    <#
    .SYNOPSIS
        Gaat na of een regel uitgevoerd kan worden met de beschikbare gegevens.

    .DESCRIPTION
        Geeft een object terug met CanRun en Reason. Kan een regel maar met een deel van de
        gegevens werken (RequiredCollectorsMode 'Any'), dan is CanRun $true en zegt Reason wat er
        ontbrak. 'Niets gevonden' en 'niet gekeken' mogen in het rapport nooit op elkaar lijken.

    .PARAMETER Rule
        De regel, van Get-SpoorRule.

    .PARAMETER CollectorStatus
        Hashtable: naam van de collector -> status in deze run.

    .PARAMETER Baseline
        De inhoud van baseline-diff.json, of $null.

    .PARAMETER ComputerName
        De naam van de pc.

    .EXAMPLE
        Get-SpoorRuleBlocker -Rule $regel -CollectorStatus $status -Baseline $null -ComputerName 'PC-01'

        Geeft bv. CanRun $false en Reason 'collector Autostarts niet actief' terug.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [PSCustomObject]
        $Rule,

        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $CollectorStatus,

        [Parameter()]
        [AllowNull()]
        [PSCustomObject]
        $Baseline,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $ComputerName
    )

    if ($Rule.UsesBaseline) {
        if ($null -eq $Baseline) {
            return [PSCustomObject]@{ CanRun = $false; Reason = "geen baseline voor $ComputerName, of er is niet vergeleken" }
        }
        if ($Baseline.Status -ne 'OK') {
            return [PSCustomObject]@{ CanRun = $false; Reason = "baseline niet bruikbaar: $($Baseline.Message)" }
        }
    }

    $redenen = @(
        foreach ($naam in $Rule.RequiredCollectors) {
            if (-not $CollectorStatus.ContainsKey($naam)) {
                "collector $naam niet actief"
            } elseif ($CollectorStatus[$naam] -eq 'Overgeslagen') {
                "collector $naam overgeslagen"
            } elseif ($CollectorStatus[$naam] -ne 'OK') {
                "collector $naam mislukt"
            } elseif ($Rule.UsesBaseline) {
                foreach ($item in ($Baseline.Skipped | Where-Object { $_.CollectorName -eq $naam })) {
                    "collector $naam niet met de baseline vergeleken ($($item.Reason))"
                }
            }
        }
    )

    $kan = $redenen.Count -eq 0
    if ($Rule.RequiredCollectorsMode -eq 'Any') {
        $kan = $redenen.Count -lt $Rule.RequiredCollectors.Count
    }
    return [PSCustomObject]@{ CanRun = $kan; Reason = $redenen -join '; ' }
}
