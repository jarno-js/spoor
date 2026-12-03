function Remove-SpoorOldLog {
    <#
    .SYNOPSIS
        Verwijdert verouderde Spoor-logbestanden.

    .DESCRIPTION
        Verwijdert bestanden die voldoen aan het patroon 'Spoor_*.log' in de opgegeven
        map en waarvan de laatste schrijfdatum ouder is dan het opgegeven aantal dagen.
        Ondersteunt -WhatIf en -Confirm via SupportsShouldProcess, zodat een gebruiker
        eerst kan controleren welke bestanden verwijderd zouden worden.

    .PARAMETER Path
        De map waarin naar logbestanden gezocht wordt.

    .PARAMETER RetentionDays
        Het aantal dagen dat een logbestand bewaard blijft. Bestanden ouder dan dit
        aantal dagen worden verwijderd.

    .EXAMPLE
        Remove-SpoorOldLog -Path '.\Output\Logs' -RetentionDays 30

        Verwijdert alle logbestanden in '.\Output\Logs' die ouder zijn dan 30 dagen.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $Path,

        [Parameter(Mandatory)]
        [ValidateRange(1, 365)]
        [int]
        $RetentionDays
    )

    if (-not (Test-Path -Path $Path -PathType Container)) {
        return
    }

    $grensDatum = (Get-Date).AddDays(-$RetentionDays)
    $verouderdeBestanden = Get-ChildItem -Path $Path -Filter 'Spoor_*.log' -File -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -lt $grensDatum }

    foreach ($bestand in $verouderdeBestanden) {
        if ($PSCmdlet.ShouldProcess($bestand.FullName, 'Verwijder verouderd logbestand')) {
            Remove-Item -Path $bestand.FullName -Force
        }
    }
}
