function Invoke-SpoorComputerCollection {
    <#
    .SYNOPSIS
        Voert alle gekozen collectors uit op één pc en bewaart de resultaten.

    .DESCRIPTION
        Opent een sessie (tenzij -Local), voert de collectors na elkaar uit, schrijft per
        collector een JSON-bestand en ten slotte collection.json met het overzicht van deze pc.
        De sessie wordt altijd gesloten. Lukt de sessie niet, dan wordt ook dat in
        collection.json vastgelegd: "niet bereikbaar" is in een onderzoek ook informatie.

    .PARAMETER Config
        De Spoor-configuratie (hashtable), bv. via Get-SpoorConfig.

    .PARAMETER ComputerName
        De naam van de pc.

    .PARAMETER Collector
        De uit te voeren collectors, in de juiste volgorde (van Get-SpoorCollector).

    .PARAMETER Path
        De run-map. Er wordt een submap met de naam van de pc in gemaakt.

    .PARAMETER RunId
        De unieke id van deze run.

    .PARAMETER Local
        Verzamelt op deze pc, zonder remoting.

    .PARAMETER Credential
        Optioneel: wordt rechtstreeks doorgegeven aan de NewSession-operatie van de omgeving
        (zie New-SpoorWorkgroupSession -Credential). Nodig bij parallel verzamelen (deel 9):
        deze functie draait dan in een thread job en mag zelf nooit de kluis aanspreken; de
        hoofdthread haalt alle credentials vooraf op (Get-SpoorEnvironmentCommand -Operation
        'GetCredentials') en geeft ze hier mee.

    .EXAMPLE
        Invoke-SpoorComputerCollection -Config $config -ComputerName 'PC-01' -Collector $collectors -Path $runMap -RunId $runId

        Verzamelt op PC-01 en geeft per collector een samenvatting terug.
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
        [string]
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
        [switch]
        $Local,

        [Parameter()]
        [AllowNull()]
        [pscredential]
        $Credential
    )

    $gestart = [datetime]::UtcNow
    $pcMap = Join-Path -Path $Path -ChildPath $ComputerName
    $samenvattingen = [System.Collections.Generic.List[PSCustomObject]]::new()
    $klokafwijking = $null
    $status = 'OK'
    $melding = ''
    $sessie = $null

    try {
        New-Item -ItemType Directory -Path $pcMap -Force -ErrorAction Stop | Out-Null

        $doel = @{ ComputerName = $ComputerName; RunId = $RunId }
        if ($Config.Contains('Tools')) {
            $doel.ToolPath = $Config.Tools.Path
        }
        if ($Local) {
            $doel.Local = $true
        } else {
            $sessieCommand = Get-SpoorEnvironmentCommand -Environment $Config.Environment -Operation 'NewSession'
            $sessieParameters = @{ Config = $Config; ComputerName = $ComputerName; ErrorAction = 'Stop' }
            if ($PSBoundParameters.ContainsKey('Credential')) {
                $sessieParameters.Credential = $Credential
            }
            $sessie = & $sessieCommand @sessieParameters
            $doel.Session = $sessie
        }

        $nummer = 0
        foreach ($item in $Collector) {
            $nummer++
            $voortgang = @{
                Id              = 1
                ParentId        = 0
                Activity        = $ComputerName
                Status          = "Collector $nummer/$($Collector.Count): $($item.DisplayName)"
                PercentComplete = 100 * ($nummer - 1) / $Collector.Count
            }
            Write-Progress @voortgang

            # Eigen TimeoutSeconds van de collector (Collector.psd1) gaat voor; anders geldt
            # Connection.OperationTimeoutSeconds uit de configuratie, en anders 600 s.
            $maxDuurSeconden = 600
            if ($Config.Contains('Connection') -and $Config.Connection.Contains('OperationTimeoutSeconds')) {
                $maxDuurSeconden = $Config.Connection.OperationTimeoutSeconds
            }
            if ($item.PSObject.Properties['TimeoutSeconds'] -and $item.TimeoutSeconds) {
                $maxDuurSeconden = $item.TimeoutSeconds
            }

            # SpoorAccountName en ManagementHostIPAddress generiek meegeven (zoals ToolPaths
            # hieronder): enkel de collectors Events, resp. Network gebruiken dit vandaag (om
            # hun eigen voetafdruk te herkennen, zie Fix 7 resp. deel 9), maar de kern hoeft
            # daarvoor geen collector bij naam te kennen.
            $collectorOpties = Get-SpoorCollectorOption -Collector $item -Config $Config
            $collectorOpties.SpoorAccountName = Get-SpoorAccountName -Config $Config
            if ($Config.Contains('ManagementHost') -and $Config.ManagementHost.Contains('IPAddress')) {
                $collectorOpties.ManagementHostIPAddress = $Config.ManagementHost.IPAddress
            }

            $envelop = Invoke-SpoorCollectorRun -Collector $item -Options $collectorOpties -MaxDurationSeconds $maxDuurSeconden @doel

            # Meteen wegschrijven en niet pas op het einde: valt de verbinding of de beheer-pc
            # uit, dan is het al verzamelde bewijs veilig.
            try {
                $bestand = Join-Path -Path $pcMap -ChildPath "$($item.Id)-$($item.Name).json"
                $envelop | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $bestand -Encoding utf8 -ErrorAction Stop
            } catch {
                $envelop.Status = 'Fout'
                $envelop.Message = "De gegevens konden niet bewaard worden: $($_.Exception.Message)"
            }

            $afwijking = Get-SpoorClockOffset -Envelope $envelop
            if ($null -ne $afwijking) {
                $klokafwijking = $afwijking
                if ([math]::Abs($afwijking) -gt 60) {
                    Write-SpoorLog -Message "De klok van $ComputerName wijkt $afwijking seconden af van de beheer-pc. Houd daar rekening mee bij het vergelijken van tijdstippen." -Level Warning -ComputerName $ComputerName -Component 'Collection'
                }
            }

            $logNiveau = 'Info'
            $logTekst = "$($envelop.ItemCount) item(s) verzameld in $($envelop.DurationMs) ms."
            if ($envelop.Status -ne 'OK') {
                $logNiveau = 'Warning'
                $logTekst = "$($envelop.Status): $($envelop.Message)"
            }
            Write-SpoorLog -Message "$ComputerName, $($item.Name): $logTekst" -Level $logNiveau -ComputerName $ComputerName -Component "Collector:$($item.Name)"

            $samenvattingen.Add([PSCustomObject]@{
                    ComputerName = $ComputerName
                    CollectorId  = $item.Id
                    Collector    = $item.Name
                    Status       = $envelop.Status
                    ItemCount    = $envelop.ItemCount
                    DurationMs   = $envelop.DurationMs
                    Message      = $envelop.Message
                })
            # Live doorgeven, per afgewerkte collector: zonder dit vult de voortgangstabel bij
            # Verzamelen in de GUI pas bij de ALLERLAATSTE regel van de hele run (zie
            # Start-SpoorGuiAction/Gui.Tab.Verzamelen.ps1). Een gewone Write-Information (niet
            # Write-SpoorLog): dit is een GESTRUCTUREERD object, geen tekstregel, en hoort niet
            # nogmaals als tekst in het logbestand (de tekstregel hieronder dekt dat al). De tag
            # laat de GUI dit object onderscheiden van een gewone tekstmelding.
            Write-Information -MessageData $samenvattingen[-1] -Tags 'Spoor.CollectionProgress'
        }
    } catch {
        $status = 'Fout'
        $melding = $_.Exception.Message
        Write-SpoorLog -Message "Verzamelen op $ComputerName mislukt: $melding" -Level Warning -ComputerName $ComputerName -Component 'Collection'
    } finally {
        if ($null -ne $sessie) {
            Remove-PSSession -Session $sessie -ErrorAction SilentlyContinue
        }
        Write-Progress -Id 1 -ParentId 0 -Activity $ComputerName -Completed
    }

    # Status 'OK' van de pc betekent dat ELKE collector gelukt is
    if ($status -eq 'OK' -and @($samenvattingen | Where-Object { $_.Status -ne 'OK' }).Count -gt 0) {
        $status = 'Onvolledig'
        $melding = 'Niet alle collectors zijn gelukt.'
    }

    $geeindigd = [datetime]::UtcNow
    try {
        [PSCustomObject]@{
            ComputerName       = $ComputerName
            RunId              = $RunId
            StartedAt          = $gestart.ToString('o')
            EndedAt            = $geeindigd.ToString('o')
            Status             = $status
            Message            = $melding
            ManagementHost     = [PSCustomObject]@{
                ComputerName   = $env:COMPUTERNAME
                CurrentTimeUtc = $geeindigd.ToString('o')
            }
            # Positief = de doel-pc loopt voor; $null = geen collector gaf de tijd door
            ClockOffsetSeconds = $klokafwijking
            Collectors         = @($samenvattingen | Select-Object -Property CollectorId, Collector, Status, ItemCount, DurationMs, Message)
        } | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path -Path $pcMap -ChildPath 'collection.json') -Encoding utf8 -ErrorAction Stop
    } catch {
        $status = 'Fout'
        $melding = "collection.json kon niet geschreven worden: $($_.Exception.Message)"
        Write-SpoorLog -Message "${ComputerName}: $melding" -Level Warning -ComputerName $ComputerName -Component 'Collection'
    }

    foreach ($samenvatting in $samenvattingen) {
        $samenvatting
    }
    if ($status -eq 'Fout') {
        # Een aparte regel voor de pc zelf, zodat een onbereikbare pc niet uit het overzicht verdwijnt
        $pcFoutRij = [PSCustomObject]@{
            ComputerName = $ComputerName
            CollectorId  = $null
            Collector    = $null
            Status       = 'Fout'
            ItemCount    = 0
            DurationMs   = [int]($geeindigd - $gestart).TotalMilliseconds
            Message      = $melding
        }
        Write-Information -MessageData $pcFoutRij -Tags 'Spoor.CollectionProgress'
        $pcFoutRij
    }
}
