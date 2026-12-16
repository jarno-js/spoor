function Get-SpoorRunInfo {
    <#
    .SYNOPSIS
        Leest de overzichten (collection.json) van alle pc's in een run-map.

    .DESCRIPTION
        Is er geen enkele collection.json, dan is dit geen verzamelrun en volgt een fout. Dat is
        ook een veiligheid: New-SpoorEvidencePackage maakt alle bestanden in de map
        alleen-lezen, en dat mag niet gebeuren met een map die per vergissing opgegeven is.

    .PARAMETER Path
        De run-map.

    .EXAMPLE
        Get-SpoorRunInfo -Path $runMap

        Geeft een object terug met Path, RunId en Computers (de inhoud van elke collection.json).
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $Path
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
        throw "Spoor: de map '$Path' bestaat niet."
    }
    $basis = Convert-Path -LiteralPath $Path

    $computers = @(
        foreach ($map in (Get-ChildItem -LiteralPath $basis -Directory | Sort-Object -Property Name)) {
            $bestand = Join-Path -Path $map.FullName -ChildPath 'collection.json'
            if (Test-Path -LiteralPath $bestand -PathType Leaf) {
                Get-Content -LiteralPath $bestand -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
            }
        }
    )
    if ($computers.Count -eq 0) {
        throw "Spoor: '$Path' is geen verzamelrun (geen enkele submap bevat een collection.json). Geef de map op die Invoke-SpoorCollection gemaakt heeft."
    }

    return [PSCustomObject]@{
        Path      = $basis
        RunId     = $computers[0].RunId
        Computers = $computers
    }
}
