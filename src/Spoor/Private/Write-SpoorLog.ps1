function Write-SpoorLog {
    <#
    .SYNOPSIS
        Schrijft een Spoor-logregel naar het logbestand en de console.

    .DESCRIPTION
        Schrijft elke logregel als één JSON-object per regel (JSON Lines). Dat formaat
        is machineleesbaar zonder het hele bestand te moeten parsen: elke regel kan
        apart gelezen en verwerkt worden, wat later nodig is om een tijdlijn op te
        bouwen en een rapport te genereren uit de logs van meerdere computers.

        Werkt ook als Initialize-SpoorLog nog niet is aangeroepen: er wordt dan enkel
        naar de console geschreven. Een fout bij het schrijven naar het logbestand
        (bv. schijf vol, geen schrijfrechten) mag de rest van het script nooit laten
        crashen; die fout wordt opgevangen en er wordt maximaal één keer per sessie
        een waarschuwing getoond.

        Het ingestelde niveau filtert enkel wat naar het LOGBESTAND geschreven wordt.
        Op de console gelden gewoon de normale PowerShell-voorkeuren: Debug en Verbose
        worden altijd via Write-Debug/Write-Verbose aangeroepen en PowerShell beslist
        zelf (via -Debug/-Verbose of $DebugPreference/$VerbosePreference) of ze
        zichtbaar zijn; Info gaat via Write-Information zonder een opgelegde
        -InformationAction (de publieke functies die Info-berichten moeten tonen,
        zetten daarvoor zelf $InformationPreference).

    .PARAMETER Message
        De te loggen boodschap.

    .PARAMETER Level
        Het niveau van de logregel. Enkel regels op of boven het ingestelde niveau
        (Debug < Verbose < Info < Warning < Error) worden effectief naar het
        logbestand geschreven; de console volgt de normale PowerShell-voorkeuren.

    .PARAMETER ComputerName
        De computer waarop de gebeurtenis plaatsvond. Standaard de lokale computer.

    .PARAMETER Component
        Het onderdeel van Spoor dat de logregel schrijft, bv. 'Config' of 'Collector:Processes'.

    .EXAMPLE
        Write-SpoorLog -Message 'Configuratie geladen' -Level Info -Component 'Config'

        Schrijft een informatieve logregel over het laden van de configuratie.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $Message,

        [Parameter()]
        [ValidateSet('Debug', 'Verbose', 'Info', 'Warning', 'Error')]
        [string]
        $Level = 'Info',

        [Parameter()]
        [string]
        $ComputerName = $env:COMPUTERNAME,

        [Parameter()]
        [string]
        $Component
    )

    # Volgorde van niveaus, laag naar hoog, om te bepalen of dit bericht de drempel
    # voor het LOGBESTAND haalt. De console volgt hieronder altijd de gewone
    # PowerShell-voorkeuren, ongeacht dit niveau.
    $niveauVolgorde = @('Debug', 'Verbose', 'Info', 'Warning', 'Error')
    $ingesteldNiveau = $script:SpoorLogState.Level
    $haaltBestandsdrempel = $niveauVolgorde.IndexOf($Level) -ge $niveauVolgorde.IndexOf($ingesteldNiveau)

    if ($haaltBestandsdrempel -and $script:SpoorLogState.Path) {
        $logRegel = [PSCustomObject]@{
            Timestamp    = (Get-Date).ToString('o')
            Level        = $Level
            RunId        = $script:SpoorLogState.RunId
            ComputerName = $ComputerName
            Component    = $Component
            Message      = $Message
        }

        try {
            # -WhatIf:$false: Out-File erft anders -WhatIf van de aanroeper en toont dan bij
            # elke logregel een "What if"-melding. Loggen is geen wijziging die -WhatIf moet tegenhouden.
            ($logRegel | ConvertTo-Json -Compress) | Out-File -FilePath $script:SpoorLogState.Path -Append -Encoding utf8 -ErrorAction Stop -WhatIf:$false -Confirm:$false
        } catch {
            if (-not $script:SpoorLogState.WriteFailureWarned) {
                Write-Warning "Spoor: kan niet naar het logbestand '$($script:SpoorLogState.Path)' schrijven. Logs verschijnen enkel nog op de console. Foutmelding: $($_.Exception.Message)"
                $script:SpoorLogState.WriteFailureWarned = $true
            }
        }
    }

    # Console: altijd aanroepen, ongeacht het ingestelde niveau. PowerShell zelf
    # beslist via de preference-variabelen (en -Debug/-Verbose/-InformationAction
    # van de aanroeper) of het bericht effectief zichtbaar wordt.
    switch ($Level) {
        'Debug' { Write-Debug -Message $Message }
        'Verbose' { Write-Verbose -Message $Message }
        'Info' { Write-Information -MessageData $Message }
        'Warning' { Write-Warning -Message $Message }
        'Error' { Write-Error -Message $Message -ErrorAction Continue }
    }
}
