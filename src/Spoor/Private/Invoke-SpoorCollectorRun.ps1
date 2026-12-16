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
        $RunId = [guid]::NewGuid().ToString()
    )

    $status = 'OK'
    $melding = ''
    $data = [System.Collections.Generic.List[object]]::new()
    $fouten = [System.Collections.Generic.List[string]]::new()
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

        if ($Local) {
            $opdracht = $Collector.ScriptBlock
            $parameters = @{ Options = $Options }
        } else {
            # Invoke-Command stuurt de TEKST van het scriptblock naar de doel-pc, waar Windows
            # PowerShell 5.1 hem uitvoert. De doel-pc heeft Spoor dus niet nodig. De opties
            # reizen mee als eerste argument en komen daar in $Options terecht.
            $opdracht = 'Invoke-Command'
            $parameters = @{ Session = $Session; ScriptBlock = $Collector.ScriptBlock; ArgumentList = $Options }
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

            # 2>&1 voegt de foutstroom bij de uitvoer. Zo blijft wat al verzameld was bewaard
            # als er onderweg iets misgaat; met -ErrorAction Stop zou alles verloren zijn.
            & $opdracht @parameters -ErrorAction Continue 2>&1 | ForEach-Object {
                if ($_ -is [System.Management.Automation.ErrorRecord]) {
                    $fouten.Add($_.Exception.Message)
                } elseif ($null -ne $_) {
                    # Remoting plakt deze eigenschappen aan elk object. Het zijn geen sporen van
                    # de doel-pc, dus horen ze niet in het bewijs.
                    foreach ($eigenschap in @('PSComputerName', 'RunspaceId', 'PSShowComputerName')) {
                        $_.PSObject.Properties.Remove($eigenschap)
                    }
                    $data.Add($_)
                }
            }
        } catch {
            $fouten.Add($_.Exception.Message)
        } finally {
            # In finally: ook als de collector crasht of de gebruiker Ctrl+C drukt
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
    }
}
