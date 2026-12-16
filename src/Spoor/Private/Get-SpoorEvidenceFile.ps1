function Get-SpoorEvidenceFile {
    <#
    .SYNOPSIS
        Geeft alle bewijsbestanden in een run-map terug, met hun relatieve pad.

    .DESCRIPTION
        Verzegelen en controleren gebruiken allebei deze functie. Zo gaan ze gegarandeerd over
        dezelfde bestanden.

        De pakketbestanden manifest.json, manifest.sha256 en custody.jsonl tellen niet mee: het
        manifest kan zijn eigen hash niet bevatten, en custody.jsonl mag nog groeien. Dat geldt
        ENKEL in de run-map zelf. Een bestand met zo'n naam in een submap is verdacht en wordt
        gewoon meegeteld.

    .PARAMETER Path
        De run-map.

    .EXAMPLE
        Get-SpoorEvidenceFile -Path $runMap

        Geeft objecten terug met RelativePath (bv. 'PC-01/C1-Processes.json') en FullName.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $Path
    )

    $basis = Convert-Path -LiteralPath $Path
    # -Force: ook verborgen bestanden, anders kan iemand er ongemerkt een toevoegen
    Get-ChildItem -LiteralPath $basis -Recurse -File -Force -ErrorAction Stop | ForEach-Object {
        # Altijd '/', zodat het manifest ook op een ander besturingssysteem te controleren is
        $relatief = [System.IO.Path]::GetRelativePath($basis, $_.FullName).Replace('\', '/')
        if ($relatief -notin @('manifest.json', 'manifest.sha256', 'custody.jsonl')) {
            [PSCustomObject]@{
                RelativePath = $relatief
                FullName     = $_.FullName
                SizeBytes    = $_.Length
            }
        }
    } | Sort-Object -Property RelativePath
}
