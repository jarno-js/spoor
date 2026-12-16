function Write-SpoorBaselineSummary {
    <#
    .SYNOPSIS
        Logt in het kort het resultaat van een vergelijking met de baseline.

    .DESCRIPTION
        Een geweigerde baseline en overgeslagen collectors geven een waarschuwing, zodat
        niemand denkt dat er gewoon niets veranderd is.

    .PARAMETER Comparison
        Het resultaat van Get-SpoorBaselineComparison.

    .EXAMPLE
        Write-SpoorBaselineSummary -Comparison $vergelijking

        Logt bv. 'PC-01, baseline: 1 nieuw, 0 gewijzigd, 2 verdwenen.'
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [PSCustomObject]
        $Comparison
    )

    $log = @{ ComputerName = $Comparison.ComputerName; Component = 'Baseline' }
    if ($Comparison.Status -eq 'GeenBaseline') {
        Write-SpoorLog -Message $Comparison.Message -Level Info @log
        return
    }
    if ($Comparison.Status -ne 'OK') {
        Write-SpoorLog -Message $Comparison.Message -Level Warning @log
        return
    }

    $aantal = @{ Nieuw = 0; Gewijzigd = 0; Verdwenen = 0 }
    foreach ($verschil in $Comparison.Changes) {
        $aantal[$verschil.ChangeType]++
    }
    Write-SpoorLog -Message "$($Comparison.ComputerName), baseline: $($aantal.Nieuw) nieuw, $($aantal.Gewijzigd) gewijzigd, $($aantal.Verdwenen) verdwenen." -Level Info @log
    foreach ($item in $Comparison.Skipped) {
        Write-SpoorLog -Message "$($Comparison.ComputerName), $($item.CollectorName) is niet met de baseline vergeleken: $($item.Reason)." -Level Warning @log
    }
}
