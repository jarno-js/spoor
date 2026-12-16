function Invoke-SpoorCollection {
    <#
    .SYNOPSIS
        Verzamelt sporen op één of meerdere pc's.

    .DESCRIPTION
        Voert de gekozen collectors uit op elke pc, het meest vluchtige spoor eerst, en bewaart
        de resultaten als JSON in '<Output.Path>\Collections\<datum-tijd>_<run>\<PC>\'. Een pc die
        niet bereikbaar is of een collector die faalt, houdt de rest niet tegen. Toont op het
        einde een overzichtstabel.

        Deze functie kent geen enkele collector bij naam: welke er bestaan, komt van
        Get-SpoorCollector (zie Collectors/README.md).

        De resultaten bevatten gevoelige gegevens (command lines kunnen bv. wachtwoorden
        bevatten). Behandel de map Collections dus als vertrouwelijk.

    .PARAMETER ConfigPath
        Optioneel pad naar het configuratiebestand. Zie Get-SpoorConfig voor de zoekvolgorde.

    .PARAMETER ComputerName
        Enkel op deze pc's verzamelen. Standaard alle pc's uit de configuratie.

    .PARAMETER Collector
        Enkel deze collectors uitvoeren. Standaard Collectors.Enabled uit de configuratie.

    .PARAMETER Local
        Verzamelt op DEZE pc, zonder remoting. Handig om te testen, en als terugvaloptie als een
        pc niet via het netwerk bereikbaar is.

    .EXAMPLE
        Invoke-SpoorCollection

        Verzamelt op alle pc's uit de configuratie met alle ingeschakelde collectors.

    .EXAMPLE
        Invoke-SpoorCollection -ComputerName 'PC-01' -Collector 'Processes'

        Verzamelt enkel de processen van PC-01.

    .EXAMPLE
        $run = Invoke-SpoorCollection -Local
        Get-ChildItem $run.Path -Recurse

        Verzamelt op deze pc en toont de gemaakte bestanden.
    #>
    [CmdletBinding(DefaultParameterSetName = 'Remote')]
    [OutputType([PSCustomObject])]
    param(
        [Parameter()]
        [string]
        $ConfigPath,

        [Parameter(ParameterSetName = 'Remote')]
        [ValidatePattern('^[A-Za-z0-9-]{1,15}$')]
        [string[]]
        $ComputerName,

        [Parameter()]
        [ValidateNotNullOrEmpty()]
        [string[]]
        $Collector,

        [Parameter(Mandatory, ParameterSetName = 'Local')]
        [switch]
        $Local
    )

    $InformationPreference = 'Continue'
    $gestart = [datetime]::UtcNow

    $config = Get-SpoorConfig -Path $ConfigPath
    Initialize-SpoorLog -Path $config.Logging.Path -Level $config.Logging.Level -RetentionDays $config.Logging.RetentionDays
    $runId = $script:SpoorLogState.RunId

    $gevraagd = @($config.Collectors.Enabled)
    if ($Collector) {
        $gevraagd = $Collector
    }
    if ($gevraagd.Count -eq 0) {
        throw 'Spoor: er zijn geen collectors gekozen. Vul Collectors.Enabled in de configuratie in, of gebruik -Collector.'
    }

    # Alles ophalen en hier filteren, zodat een onbekende naam een fout MET de mogelijkheden
    # geeft. De volgorde (Order) komt van Get-SpoorCollector.
    $beschikbaar = @(Get-SpoorCollector)
    $onbekend = @($gevraagd | Where-Object { $_ -notin $beschikbaar.Name })
    if ($onbekend.Count -gt 0) {
        throw "Spoor: onbekende collector(s): $($onbekend -join ', '). Beschikbaar: $($beschikbaar.Name -join ', ')."
    }
    $collectors = @($beschikbaar | Where-Object { $_.Name -in $gevraagd })

    if ($Local) {
        $computers = @($env:COMPUTERNAME)
    } elseif ($ComputerName) {
        $computers = @($ComputerName | Select-Object -Unique)
    } else {
        $computers = @($config.Computers | ForEach-Object { $_.Name })
    }

    $runNaam = '{0}_{1}' -f (Get-Date -Format 'yyyyMMdd-HHmmss'), $runId.Substring(0, 8)
    $runMap = Join-Path -Path (Join-Path -Path $config.Output.Path -ChildPath 'Collections') -ChildPath $runNaam
    New-Item -ItemType Directory -Path $runMap -Force -ErrorAction Stop | Out-Null

    Write-SpoorLog -Message "Verzamelen gestart op $($computers.Count) pc('s) met: $($collectors.Name -join ', ')." -Level Info -Component 'Collection'

    $resultaten = [System.Collections.Generic.List[PSCustomObject]]::new()
    $nummer = 0
    foreach ($naam in $computers) {
        $nummer++
        Write-Progress -Id 0 -Activity 'Spoor verzamelt sporen' -Status "Pc $nummer/$($computers.Count): $naam" -PercentComplete (100 * ($nummer - 1) / $computers.Count)

        Invoke-SpoorComputerCollection -Config $config -ComputerName $naam -Collector $collectors -Path $runMap -RunId $runId -Local:$Local |
            ForEach-Object { $resultaten.Add($_) }
    }
    Write-Progress -Id 0 -Activity 'Spoor verzamelt sporen' -Completed

    $resultaten |
        Format-Table -Property ComputerName, Collector, Status, ItemCount, DurationMs, Message -AutoSize -Wrap |
        Out-String |
        Write-Information
    Write-SpoorLog -Message "Verzamelen klaar. Resultaten: $runMap" -Level Info -Component 'Collection'

    [PSCustomObject]@{
        RunId     = $runId
        Path      = $runMap
        StartedAt = $gestart.ToString('o')
        EndedAt   = [datetime]::UtcNow.ToString('o')
        Results   = $resultaten.ToArray()
    }
}
