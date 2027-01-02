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

        HERGEBRUIKT enkel het BESTAND als dat al naar DEZELFDE map wijst, in plaats van telkens
        een nieuw tijdgestempeld bestand te maken: zonder dit maakte elke publieke functie die
        zelf ook Initialize-SpoorLog aanroept (Test-SpoorConnection, Invoke-SpoorCollection, ...)
        een EIGEN, nieuw bestand, ook al riep een GUI-sessie deze functie eerder AL aan voor
        diezelfde Logging.Path (zie Start-SpoorGuiAction, dat het logpad van de GUI vooraf aan
        elke achtergrondjob meegeeft) - met tientallen bestanden per sessie tot gevolg. Een
        ANDERE map is wel degelijk een nieuwe sessie/run (bv. een apart, standalone script met
        een eigen configuratie) en krijgt dus gewoon een eigen, nieuw bestand, zoals voorheen.

        RunId krijgt WEL ALTIJD een nieuwe, unieke waarde, ook bij hergebruik van het bestand:
        Invoke-SpoorCollection gebruikt $script:SpoorLogState.RunId mee om de naam van de
        RUN-MAP te bouwen (zie $runNaam daar) - een RunId die zou blijven "hangen" over meerdere
        aanroepen heen (bv. meerdere acties in dezelfde GUI-sessie, of meerdere tests in hetzelfde
        Pester-proces) zou dan tot BOTSENDE mapnamen kunnen leiden als twee aanroepen binnen
        dezelfde seconde gebeuren (de mapnaam zelf heeft maar seconde-precisie).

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

    $gevraagdeMap = (Resolve-Path -LiteralPath $Path).ProviderPath
    $herbruikbaar = $false
    if ($script:SpoorLogState.Path -and (Test-Path -LiteralPath $script:SpoorLogState.Path -PathType Leaf)) {
        $huidigeMap = (Resolve-Path -LiteralPath (Split-Path -Path $script:SpoorLogState.Path -Parent)).ProviderPath
        $herbruikbaar = $huidigeMap -eq $gevraagdeMap
    }

    if (-not $herbruikbaar) {
        $bestandsnaam = "Spoor_{0}.log" -f (Get-Date -Format 'yyyyMMdd_HHmmss')
        $script:SpoorLogState.Path = Join-Path -Path $Path -ChildPath $bestandsnaam
    }
    $script:SpoorLogState.Level = $Level
    # Altijd een NIEUWE RunId, ook bij hergebruik van het bestand - zie de WAAROM-uitleg
    # hierboven (anders botsende run-mapnamen bij Invoke-SpoorCollection).
    $script:SpoorLogState.RunId = [guid]::NewGuid().ToString()
    $script:SpoorLogState.WriteFailureWarned = $false

    Remove-SpoorOldLog -Path $Path -RetentionDays $RetentionDays
}
