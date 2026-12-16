function Export-SpoorAnalysis {
    <#
    .SYNOPSIS
        Schrijft het resultaat van een analyse naar analysis.json en vat het samen in het logboek.

    .PARAMETER Analysis
        Het resultaat van Invoke-SpoorComputerAnalysis.

    .PARAMETER Path
        De map waarin analysis.json komt. Wordt aangemaakt als ze nog niet bestaat.

    .EXAMPLE
        Export-SpoorAnalysis -Analysis $analyse -Path "$runMap\PC-01"

        Schrijft analysis.json in de map van PC-01.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [PSCustomObject]
        $Analysis,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $Path
    )

    New-Item -ItemType Directory -Path $Path -Force -ErrorAction Stop | Out-Null
    $Analysis | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path -Path $Path -ChildPath 'analysis.json') -Encoding utf8 -ErrorAction Stop

    $aantallen = foreach ($ernst in @('Kritiek', 'Waarschuwing', 'Info')) {
        "$(@($Analysis.Findings | Where-Object { $_.Severity -eq $ernst }).Count) $ernst"
    }
    $niveau = 'Info'
    if ($Analysis.Severity -in @('Kritiek', 'Waarschuwing')) {
        $niveau = 'Warning'
    }
    Write-SpoorLog -Message "$($Analysis.ComputerName), analyse: $($Analysis.Severity) ($($aantallen -join ', '); $($Analysis.Suppressed.Count) onderdrukt)." -Level $niveau -ComputerName $Analysis.ComputerName -Component 'Analysis'
}
