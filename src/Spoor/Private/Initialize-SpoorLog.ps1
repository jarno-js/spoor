function Initialize-SpoorLog {
    <#
    .SYNOPSIS
        Initialiseert het Spoor-logbestand voor de huidige run.

    .DESCRIPTION
        Maakt de logmap aan indien nodig, maakt een nieuw logbestand met een tijdstempel
        in de naam (Spoor_yyyyMMdd_HHmmss.log) en slaat het pad, niveau en een nieuwe
        RunId op in de module-variabele $script:SpoorLogState, zodat Write-SpoorLog
        vanaf dat moment naar dit bestand schrijft. Ruimt vervolgens logbestanden op
        die ouder zijn dan de opgegeven bewaarperiode.

    .PARAMETER Path
        De map waarin het logbestand aangemaakt wordt.

    .PARAMETER Level
        Het minimumniveau dat Write-SpoorLog vanaf nu zal wegschrijven.

    .PARAMETER RetentionDays
        Het aantal dagen dat logbestanden bewaard blijven voor ze opgeruimd worden.

    .EXAMPLE
        Initialize-SpoorLog -Path '.\Output\Logs' -Level 'Info' -RetentionDays 30

        Maakt een nieuw logbestand aan en ruimt logbestanden ouder dan 30 dagen op.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $Path,

        [Parameter()]
        [ValidateSet('Debug', 'Verbose', 'Info', 'Warning', 'Error')]
        [string]
        $Level = 'Info',

        [Parameter()]
        [ValidateRange(1, 365)]
        [int]
        $RetentionDays = 30
    )

    if (-not (Test-Path -Path $Path -PathType Container)) {
        New-Item -ItemType Directory -Path $Path -Force -WhatIf:$false -Confirm:$false | Out-Null
    }

    $bestandsnaam = "Spoor_{0}.log" -f (Get-Date -Format 'yyyyMMdd_HHmmss')
    $logBestandsPad = Join-Path -Path $Path -ChildPath $bestandsnaam

    $script:SpoorLogState.Path = $logBestandsPad
    $script:SpoorLogState.Level = $Level
    $script:SpoorLogState.RunId = [guid]::NewGuid().ToString()
    $script:SpoorLogState.WriteFailureWarned = $false

    Remove-SpoorOldLog -Path $Path -RetentionDays $RetentionDays
}
