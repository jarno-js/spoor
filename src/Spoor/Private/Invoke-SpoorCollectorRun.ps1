function Invoke-SpoorCollectorRun {
    <#
    .SYNOPSIS
        Voert één collector uit, op een doel-pc of op deze pc.

    .DESCRIPTION
        Geeft ALTIJD één envelop terug: de verzamelde gegevens (Data) samen met wie, waar,
        wanneer en met welk resultaat. Ook een collector die crasht, geeft een envelop (met
        Status 'Fout'), zodat de aanroeper gewoon kan doorgaan met de volgende.

    .PARAMETER Collector
        Een collector van Get-SpoorCollector.

    .PARAMETER Options
        De opties voor de collector, bv. van Get-SpoorCollectorOption.

    .PARAMETER ComputerName
        De naam van de pc, voor in de envelop.

    .PARAMETER Session
        De PSSession naar de doel-pc.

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
        $Local
    )

    $status = 'OK'
    $melding = ''
    $data = [System.Collections.Generic.List[object]]::new()
    $fouten = [System.Collections.Generic.List[string]]::new()
    $gestart = [datetime]::UtcNow
    # Een stopwatch voor de duur: die blijft juist als Windows ondertussen de klok bijstelt
    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()

    if ($Local -and $Collector.RequiresAdmin -and -not (Test-SpoorAdministrator)) {
        # Liever niets dan onvolledig bewijs dat er volledig uitziet
        $status = 'Overgeslagen'
        $melding = "De collector $($Collector.Name) vereist adminrechten. Start PowerShell 7 als administrator en probeer opnieuw."
    } else {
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
        # Altijd een array, ook bij één object: dan heeft de JSON steeds dezelfde vorm
        Data          = $data.ToArray()
    }
}
