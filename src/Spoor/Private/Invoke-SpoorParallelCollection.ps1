function Invoke-SpoorParallelCollection {
    <#
    .SYNOPSIS
        Verzamelt op meerdere pc's tegelijk, met thread jobs.

    .DESCRIPTION
        Start per pc een eigen Start-ThreadJob die (na het opnieuw importeren van de module in
        zijn eigen runspace) de bestaande Invoke-SpoorComputerCollection uitvoert, IN de
        sessiestatus van die geïmporteerde module (zie WERKSCRIPT hieronder: anders is die
        functie, als private functie, onzichtbaar), hoogstens ThrottleLimit tegelijk. Daarna
        gaat alles verder zoals bij één pc: elke pc heeft zijn
        eigen collector-volgorde, eigen tools die gekopieerd/opgeruimd worden en een eigen harde
        timeout per collector (zie Invoke-SpoorComputerCollection/Invoke-SpoorCollectorRun). Dat
        past niet in één Invoke-Command-aanroep met een lijst van computers: zo'n fan-out deelt
        ÉÉN scriptblock en ÉÉN timeout over alle pc's, terwijl elke pc hier zijn eigen volledige,
        ongewijzigde verzamel-logica blijft doorlopen, gewoon N keer parallel. Thread jobs (in
        hetzelfde proces, met een eigen runspace) geven bovendien een eigen Job-object per pc
        terug, dat hieronder bevraagd wordt voor de voortgang (Start-Job/losse processen zouden
        dat ook kunnen, maar zouden Options, Config en de collector-ScriptBlocks moeten
        SERIALISEREN; thread jobs delen gewoon de .NET-objecten, zoals Invoke-SpoorCollectorRun
        dat voor één collector al doet).

        CREDENTIALS: worden hier, in de HOOFDTHREAD, in één keer voor alle pc's opgehaald (zie
        Get-SpoorEnvironmentCommand -Operation 'GetCredentials') en per pc meegegeven aan de
        thread. Een thread roept zelf NOOIT Get-Secret aan: een prompt van SecretStore in een
        achtergrondthread zou onzichtbaar blijven hangen.

        VOORTGANG: Write-Progress vanuit een thread job heeft geen zichtbaar effect (geen
        interactieve host gebonden aan die runspace), dus toont deze functie, in de hoofdthread,
        per pc de status (Wachten/Bezig/Klaar/Fout) met verstreken tijd, door de Job-objecten te
        bevragen (.State) in een polling-lus. Diezelfde lus dient ook als de ThrottleLimit: een
        nieuwe job start pas als er een plaats vrijkomt, in plaats van te vertrouwen op
        Start-ThreadJobs eigen -ThrottleLimit (die enkel binnen ÉÉN pipeline-aanroep werkt, niet
        over afzonderlijke Start-ThreadJob-aanroepen heen).

        Een fout of time-out bij één pc (afgehandeld in Invoke-SpoorComputerCollection zelf, of
        een onverwachte crash van de thread) stopt de andere pc's niet: elke pc krijgt zijn eigen
        resultaat. De resultaten komen terug GESORTEERD op pc-naam, niet in de (niet-
        deterministische) volgorde waarin de threads klaar kwamen.

    .PARAMETER Config
        De Spoor-configuratie (hashtable), bv. via Get-SpoorConfig.

    .PARAMETER ComputerName
        De namen van de pc's.

    .PARAMETER Collector
        De uit te voeren collectors, in de juiste volgorde (van Get-SpoorCollector).

    .PARAMETER Path
        De run-map.

    .PARAMETER RunId
        De unieke id van deze run.

    .PARAMETER ThrottleLimit
        Hoeveel pc's tegelijk verzameld worden (1 t/m 16). Zie Connection.ThrottleLimit.

    .EXAMPLE
        Invoke-SpoorParallelCollection -Config $config -ComputerName $computers -Collector $collectors -Path $runMap -RunId $runId
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $Config,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string[]]
        $ComputerName,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [PSCustomObject[]]
        $Collector,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $Path,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $RunId,

        [Parameter()]
        [ValidateRange(1, 16)]
        [int]
        $ThrottleLimit = 4
    )

    $component = 'Collection:Parallel'

    $credentialCommand = Get-SpoorEnvironmentCommand -Environment $Config.Environment -Operation 'GetCredentials'
    $credentialPerPc = @{}
    foreach ($item in (& $credentialCommand -Config $Config -ComputerName $ComputerName)) {
        $credentialPerPc[$item.ComputerName] = $item.Credential
    }

    # De module bestaat niet automatisch in de nieuwe runspace van een thread job: enkel het
    # PAD van het manifest reist mee (een gewone .NET-string), de thread importeert het zelf.
    $manifestPad = (Get-Module -Name 'Spoor').Path

    $werkScript = {
        param($ManifestPad, [hashtable]$Config, [string]$ComputerName, $Collector, [string]$Path, [string]$RunId, [pscredential]$Credential)
        Import-Module -Name $ManifestPad -Force -ErrorAction Stop
        # Invoke-SpoorComputerCollection is een PRIVATE functie van de module: enkel zichtbaar
        # binnen de SESSIESTATUS van de module zelf, nooit in de globale scope van de thread die
        # ze importeert (Import-Module hierboven verandert daar niets aan — dat geldt om het even
        # welke runspace importeert). Rechtstreeks `Invoke-SpoorComputerCollection ...` aanroepen
        # hier zou dus altijd "term is not recognized" geven. Daarom het moduleobject zelf
        # ophalen en het scriptblok via `& $module { ... }` UITVOEREN IN die module-scope: dat is
        # exact hetzelfde mechanisme als waarmee Pester's "InModuleScope" een private functie
        # bereikt, enkel dan hier in een echte thread in plaats van in een test.
        $module = Get-Module -Name 'Spoor' | Select-Object -First 1
        & $module {
            param([hashtable]$Config, [string]$ComputerName, $Collector, [string]$Path, [string]$RunId, [pscredential]$Credential)
            Invoke-SpoorComputerCollection -Config $Config -ComputerName $ComputerName -Collector $Collector -Path $Path -RunId $RunId -Credential $Credential
        } $Config $ComputerName $Collector $Path $RunId $Credential
    }

    $wachtrij = [System.Collections.Generic.Queue[string]]::new([string[]]$ComputerName)
    $lopend = [ordered]@{}
    $gestartOp = @{}
    $toestand = [ordered]@{}
    $idPerPc = @{}
    $nummer = 0
    foreach ($naam in $ComputerName) {
        $nummer++
        $idPerPc[$naam] = $nummer
        $toestand[$naam] = 'Wachten'
    }
    $resultatenPerPc = @{}

    try {
        while ($wachtrij.Count -gt 0 -or $lopend.Count -gt 0) {
            while ($lopend.Count -lt $ThrottleLimit -and $wachtrij.Count -gt 0) {
                $naam = $wachtrij.Dequeue()
                $lopend[$naam] = Start-ThreadJob -ScriptBlock $werkScript -ArgumentList $manifestPad, $Config, $naam, $Collector, $Path, $RunId, $credentialPerPc[$naam]
                $gestartOp[$naam] = [datetime]::UtcNow
                $toestand[$naam] = 'Bezig'
            }

            # Live voortgang, ELKE ronde (ook terwijl de job nog "Running" is): rechtstreeks de
            # Information-stream van de job lezen (NIET Receive-Job, dat zou ook Output/Error al
            # opeisen, nog voor de job klaar is en de bestaande afhandeling hieronder die nodig
            # heeft) en meteen doorgeven, zodat Invoke-SpoorCollection's aanroeper (bv. de GUI)
            # elke afgewerkte collector PER PC live te zien krijgt, niet pas als die pc volledig
            # klaar is. Enkel de getagde voortgangsobjecten (zie Invoke-SpoorComputerCollection)
            # worden doorgegeven; andere Information-records (zouden hier vandaag niet voorkomen)
            # blijven ongemoeid in de job staan voor de gewone afhandeling verderop.
            #
            # try/catch rond het GEHEEL: dit is een ZUIVERE extra (live voortgang), geen
            # onderdeel van de echte verzameling - een voorbijgaande hik hier (bv. de job
            # schrijft net op het moment dat deze ronde leest) mag het verzamelen zelf nooit laten
            # mislukken of vertragen; de eerstvolgende ronde, 300 ms later, probeert gewoon opnieuw.
            try {
                foreach ($naam in @($lopend.Keys)) {
                    $job = $lopend[$naam]
                    foreach ($record in @($job.Information)) {
                        if ($record.Tags -contains 'Spoor.CollectionProgress') {
                            Write-Information -MessageData $record.MessageData -Tags 'Spoor.CollectionProgress'
                            [void]$job.Information.Remove($record)
                        }
                    }
                }
            } catch {
                # Bewust niet verder dan Verbose, zie hierboven: mag het verzamelen niet raken.
                Write-Verbose -Message "Spoor: live voortgang kon niet doorgegeven worden: $($_.Exception.Message)"
            }

            foreach ($naam in @($lopend.Keys)) {
                $job = $lopend[$naam]
                if ($job.State -in @('NotStarted', 'Running')) {
                    continue
                }
                try {
                    # -ErrorAction Continue (NIET Stop) is hier ESSENTIEEL: Receive-Job SPEELT de
                    # stream-records van de thread AF in deze pipeline, en -ErrorAction geldt dan
                    # ook voor DIE afgespeelde records. Eén niet-stoppende Write-Error die ergens
                    # in de thread terechtkwam (bv. Write-SpoorLog -Level Error) zou met -Stop deze
                    # HELE aanroep laten mislukken EN alle al wél verzamelde, geldige per-collector
                    # resultaten van Invoke-SpoorComputerCollection weggooien - exact het "één fout
                    # collector doet de hele pc falen"-gedrag uit de VM-eindtest (deel 12), hier op
                    # het niveau van de parallelle verzameling in plaats van één collector.
                    $uitvoer = @(Receive-Job -Job $job -ErrorAction Continue 2>&1)
                    $resultatenPerPc[$naam] = @($uitvoer | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] })
                    if ($resultatenPerPc[$naam].Count -gt 0) {
                        # Invoke-SpoorComputerCollection gaf wél degelijk (gedeeltelijke of
                        # volledige) resultaten terug: die blijven gewoon staan, ongeacht of er
                        # daarnaast toevallig ook nog een losse foutregel meekwam.
                        $toestand[$naam] = if ($job.State -eq 'Completed') { 'Klaar' } else { 'Fout' }
                    } else {
                        # ECHT niets bruikbaars terug (de thread crashte zelf, bv. Import-Module
                        # mislukt, nog voor Invoke-SpoorComputerCollection ook maar iets kon
                        # teruggeven): dat mag de andere pc's niet meesleuren, enkel een eigen
                        # foutresultaat voor DEZE pc geven.
                        $foutRecords = @($uitvoer | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] })
                        $foutmelding = if ($foutRecords.Count -gt 0) { $foutRecords[0].Exception.Message } else { "Job state: $($job.State)" }
                        $resultatenPerPc[$naam] = @([PSCustomObject]@{
                                ComputerName = $naam; CollectorId = $null; Collector = $null; Status = 'Fout'
                                ItemCount    = 0; DurationMs = [int]([datetime]::UtcNow - $gestartOp[$naam]).TotalMilliseconds
                                Message      = "Verzamelen op $naam is onverwacht mislukt: $foutmelding"
                            })
                        $toestand[$naam] = 'Fout'
                        Write-SpoorLog -Message "Thread job voor $naam is onverwacht mislukt: $foutmelding" -Level Error -ComputerName $naam -Component $component
                    }
                } catch {
                    # Een fout bij Receive-Job ZELF (bv. de job bestaat niet meer): dat mag de
                    # andere pc's niet meesleuren, enkel een eigen foutresultaat voor DEZE pc geven.
                    $resultatenPerPc[$naam] = @([PSCustomObject]@{
                            ComputerName = $naam; CollectorId = $null; Collector = $null; Status = 'Fout'
                            ItemCount    = 0; DurationMs = [int]([datetime]::UtcNow - $gestartOp[$naam]).TotalMilliseconds
                            Message      = "Verzamelen op $naam is onverwacht mislukt: $($_.Exception.Message)"
                        })
                    $toestand[$naam] = 'Fout'
                    Write-SpoorLog -Message "Thread job voor $naam is onverwacht mislukt: $($_.Exception.Message)" -Level Error -ComputerName $naam -Component $component
                }
                Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
                $lopend.Remove($naam)
                Write-Progress -Id $idPerPc[$naam] -ParentId 0 -Activity $naam -Completed
            }

            foreach ($naam in $ComputerName) {
                if ($toestand[$naam] -in @('Klaar', 'Fout')) {
                    continue
                }
                $status = $toestand[$naam]
                if ($status -eq 'Bezig') {
                    $status = "Bezig ($([int]([datetime]::UtcNow - $gestartOp[$naam]).TotalSeconds) s)"
                }
                Write-Progress -Id $idPerPc[$naam] -ParentId 0 -Activity $naam -Status $status
            }

            if ($wachtrij.Count -gt 0 -or $lopend.Count -gt 0) {
                Start-Sleep -Milliseconds 300
            }
        }
    } finally {
        # Ook bij Ctrl+C of een onverwachte fout: geen lopende thread jobs laten hangen
        foreach ($job in $lopend.Values) {
            Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
        }
    }

    # Stabiele volgorde: gesorteerd op pc-naam, niet de volgorde waarin de threads klaar kwamen
    foreach ($naam in ($ComputerName | Sort-Object)) {
        foreach ($item in $resultatenPerPc[$naam]) {
            $item
        }
    }
}
