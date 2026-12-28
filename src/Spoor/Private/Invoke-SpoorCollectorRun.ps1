function Invoke-SpoorCollectorRun {
    <#
    .SYNOPSIS
        Voert één collector uit, op een doel-pc of op deze pc.

    .DESCRIPTION
        Geeft ALTIJD één envelop terug: de verzamelde gegevens (Data) samen met wie, waar,
        wanneer en met welk resultaat. Ook een collector die crasht, geeft een envelop (met
        Status 'Fout'), zodat de aanroeper gewoon kan doorgaan met de volgende.

        Vraagt de collector externe tools (RequiredTools of OptionalTools), dan worden die eerst
        gecontroleerd, zo nodig tijdelijk naar de doel-pc gekopieerd en daarna altijd weer
        verwijderd. De collector krijgt de paden in $Options.ToolPaths.

    .PARAMETER Collector
        Een collector van Get-SpoorCollector.

    .PARAMETER Options
        De opties voor de collector, bv. van Get-SpoorCollectorOption.

    .PARAMETER ComputerName
        De naam van de pc, voor in de envelop.

    .PARAMETER Session
        De PSSession naar de doel-pc.

    .PARAMETER ToolPath
        De map op DEZE pc met externe tools (Tools.Path uit de configuratie).

    .PARAMETER RunId
        De id van deze run, voor de naam van de tijdelijke map op de doel-pc.

    .PARAMETER Local
        Voert de collector uit op deze pc, zonder remoting.

    .PARAMETER MaxDurationSeconds
        De maximale duur van een REMOTE collector (wordt genegeerd bij -Local). Duurt de
        collector langer, dan wordt ze afgebroken (Stop-Job) en krijgt de envelop Status
        'Fout'. OperationTimeout van de sessie alleen is niet genoeg: dat is een idle-timeout
        per WinRM-bewerking en breekt een collector die wel degelijk nog bezig is niet af (zie
        Invoke-SpoorComputerCollection, dat hier Collector.TimeoutSeconds of
        Connection.OperationTimeoutSeconds doorgeeft).

    .EXAMPLE
        Invoke-SpoorCollectorRun -Collector $collector -Options $opties -ComputerName 'PC-01' -Session $sessie

        Voert de collector uit op PC-01.

    .EXAMPLE
        Invoke-SpoorCollectorRun -Collector $collector -Options $opties -ComputerName $env:COMPUTERNAME -Local

        Voert de collector uit op deze pc.
    #>
    [CmdletBinding(DefaultParameterSetName = 'Remote')]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [PSCustomObject]
        $Collector,

        [Parameter()]
        [ValidateNotNull()]
        [hashtable]
        $Options = @{},

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $ComputerName,

        [Parameter(Mandatory, ParameterSetName = 'Remote')]
        [ValidateNotNull()]
        [System.Management.Automation.Runspaces.PSSession]
        $Session,

        [Parameter(Mandatory, ParameterSetName = 'Local')]
        [switch]
        $Local,

        [Parameter()]
        [string]
        $ToolPath,

        [Parameter()]
        [ValidateNotNullOrEmpty()]
        [string]
        $RunId = [guid]::NewGuid().ToString(),

        [Parameter()]
        [ValidateRange(1, 86400)]
        [int]
        $MaxDurationSeconds = 600
    )

    $status = 'OK'
    $melding = ''
    $data = [System.Collections.Generic.List[object]]::new()
    $fouten = [System.Collections.Generic.List[string]]::new()
    # Generiek, collector-onafhankelijk: een collector mag een item met PSTypeName
    # 'Spoor.CollectorMetadata' uitvoeren om iets over de verzameling zelf te melden (bv.
    # Autostarts' AanvullingCount, zie Fix 5). Zo'n item komt hier terecht in plaats van in
    # Data, en de kern blijft de betekenis van de velden erin niet kennen.
    $metadata = [ordered]@{}
    $gestart = [datetime]::UtcNow
    # Een stopwatch voor de duur: die blijft juist als Windows ondertussen de klok bijstelt
    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()

    # Sommige opties maken een tool overbodig. Dan ook niet kopiëren: elk bestand minder op de
    # doel-pc is een wijziging minder aan het bewijs.
    $gevraagdeTools = @($Collector.RequiredTools) + @($Collector.OptionalTools)
    foreach ($optie in $Collector.SkipToolsWhen.Keys) {
        if ($Options[$optie] -eq $Collector.SkipToolsWhen[$optie]) {
            $gevraagdeTools = @()
        }
    }

    $tools = [System.Collections.Generic.List[PSCustomObject]]::new()
    $ontbreekt = ''
    foreach ($naam in $gevraagdeTools) {
        $tool = Get-SpoorTool -Name $naam -Path $ToolPath
        if ($tool.IsUsable) {
            $tools.Add($tool)
        } elseif ($naam -in $Collector.RequiredTools) {
            $ontbreekt = $tool.Message
        } else {
            Write-SpoorLog -Message "$($Collector.Name) werkt verder zonder optionele tool: $($tool.Message)" -Level Warning -ComputerName $ComputerName -Component 'Tools'
        }
    }
    $toolMap = $null

    if ($Local -and $Collector.RequiresAdmin -and -not (Test-SpoorAdministrator)) {
        # Liever niets dan onvolledig bewijs dat er volledig uitziet
        $status = 'Overgeslagen'
        $melding = "De collector $($Collector.Name) vereist adminrechten. Start PowerShell 7 als administrator en probeer opnieuw."
        $tools.Clear()
    } elseif ($ontbreekt) {
        $status = 'Overgeslagen'
        $melding = $ontbreekt
        $tools.Clear()
    } else {
        # Een kopie: de paden gelden enkel voor deze ene uitvoering
        $Options = $Options.Clone()
        $Options.ToolPaths = @{}

        # Verwerkt één object uit de uitvoer (lokaal of van Receive-Job): fouten apart tellen,
        # en de eigenschappen die remoting aan elk object plakt eraf (geen sporen van de doel-pc).
        $voortgangId = 2
        function Add-SpoorCollectorRunOutput {
            param($Item)
            if ($Item -is [System.Management.Automation.ErrorRecord]) {
                $fouten.Add($Item.Exception.Message)
            } elseif ($null -eq $Item) {
                return
            } elseif ($Item.PSObject.TypeNames -like '*Spoor.CollectorMetadata') {
                foreach ($eigenschap in $Item.PSObject.Properties) {
                    $metadata[$eigenschap.Name] = $eigenschap.Value
                }
            } else {
                # Remoting plakt deze eigenschappen aan elk object. Het zijn geen sporen van
                # de doel-pc, dus horen ze niet in het bewijs.
                foreach ($eigenschap in @('PSComputerName', 'RunspaceId', 'PSShowComputerName')) {
                    $Item.PSObject.Properties.Remove($eigenschap)
                }
                $data.Add($Item)
            }
        }

        try {
            if ($tools.Count -gt 0 -and -not $Local) {
                try {
                    $toolMap = Send-SpoorTool -Session $Session -Tool $tools -RunId $RunId -ComputerName $ComputerName
                } catch {
                    $tools.Clear()
                    if (@($Collector.RequiredTools).Count -gt 0) {
                        throw
                    }
                    Write-SpoorLog -Message "De optionele tools konden niet naar $ComputerName gekopieerd worden: $($_.Exception.Message)" -Level Warning -ComputerName $ComputerName -Component 'Tools'
                }
            }
            foreach ($tool in $tools) {
                $Options.ToolPaths[$tool.Name] = $tool.Path
                if ($toolMap) {
                    $Options.ToolPaths[$tool.Name] = "$toolMap\$($tool.Name)"
                }
            }

            if ($Local) {
                # 2>&1 voegt de foutstroom bij de uitvoer. Zo blijft wat al verzameld was bewaard
                # als er onderweg iets misgaat; met -ErrorAction Stop zou alles verloren zijn.
                & $Collector.ScriptBlock -Options $Options -ErrorAction Continue 2>&1 | ForEach-Object { Add-SpoorCollectorRunOutput -Item $_ }
            } else {
                # Invoke-Command stuurt de TEKST van het scriptblock naar de doel-pc, waar Windows
                # PowerShell 5.1 hem uitvoert. De doel-pc heeft Spoor dus niet nodig. De opties
                # reizen mee als eerste argument en komen daar in $Options terecht.
                #
                # -AsJob in plaats van rechtstreeks aanroepen: OperationTimeout van de sessie is
                # een IDLE-timeout per WinRM-bewerking en breekt een collector die nog bezig is
                # NIET af (zie Fix 4: een collector liep hier 994 s terwijl OperationTimeout 600 s
                # was). Met -AsJob kunnen we zelf de verstreken tijd bijhouden en de job na
                # $MaxDurationSeconds forceren te stoppen met Stop-Job.
                $taak = Invoke-Command -Session $Session -ScriptBlock $Collector.ScriptBlock -ArgumentList $Options -AsJob
                $stopwatchWachten = [System.Diagnostics.Stopwatch]::StartNew()
                $tijdOverschreden = $false
                try {
                    while ($taak.State -in @('NotStarted', 'Running')) {
                        $verstreken = [int]$stopwatchWachten.Elapsed.TotalSeconds
                        if ($verstreken -ge $MaxDurationSeconds) {
                            $tijdOverschreden = $true
                            break
                        }
                        Write-Progress -Id $voortgangId -ParentId 1 -Activity "$($Collector.Name) op $ComputerName" `
                            -Status "Bezig: $verstreken van $MaxDurationSeconds s verstreken" `
                            -PercentComplete ([Math]::Min(100, [int](100 * $verstreken / $MaxDurationSeconds)))
                        Start-Sleep -Milliseconds 200
                    }

                    if ($tijdOverschreden) {
                        Stop-Job -Job $taak
                        $fouten.Add("De collector $($Collector.Name) overschreed de maximale duur van $MaxDurationSeconds s op $ComputerName en is afgebroken. Wat al verzameld was, is bewaard.")
                    }

                    Receive-Job -Job $taak -ErrorAction Continue 2>&1 | ForEach-Object { Add-SpoorCollectorRunOutput -Item $_ }
                } finally {
                    Remove-Job -Job $taak -Force -ErrorAction SilentlyContinue
                    Write-Progress -Id $voortgangId -ParentId 1 -Activity "$($Collector.Name) op $ComputerName" -Completed
                }
            }
        } catch {
            $fouten.Add($_.Exception.Message)
        } finally {
            # In finally: ook als de collector crasht, de tijd overschrijdt of de gebruiker
            # Ctrl+C drukt. Zo blijft de tijdelijke toolmap op de doel-pc nooit achter, ook niet
            # na een afgebroken collector.
            if ($toolMap) {
                Remove-SpoorRemoteTool -Session $Session -Path $toolMap -ComputerName $ComputerName
            }
        }

        if ($fouten.Count -gt 0) {
            $status = 'Fout'
            $melding = $fouten[0]
            if ($fouten.Count -gt 1) {
                $melding += " (en nog $($fouten.Count - 1) andere fout(en))"
            }
        }
    }

    $stopwatch.Stop()

    return [PSCustomObject]@{
        CollectorId   = $Collector.Id
        CollectorName = $Collector.Name
        ComputerName  = $ComputerName
        StartedAt     = $gestart.ToString('o')
        EndedAt       = $gestart.Add($stopwatch.Elapsed).ToString('o')
        DurationMs    = [int]$stopwatch.ElapsedMilliseconds
        Status        = $status
        Message       = $melding
        ItemCount     = $data.Count
        # Zo is later te verklaren welk programma Spoor op de pc gezet en uitgevoerd heeft
        ToolsUsed     = @($tools | Select-Object -Property Name, Sha256, Version)
        # Altijd een array, ook bij één object: dan heeft de JSON steeds dezelfde vorm
        Data          = $data.ToArray()
        # Collector-specifieke meldingen over de verzameling zelf, bv. AanvullingCount bij
        # Autostarts (Fix 5). Leeg bij een collector die er geen uitvoert.
        Metadata      = $metadata
    }
}
