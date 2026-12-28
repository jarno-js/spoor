function Invoke-SpoorAnalysis {
    <#
    .SYNOPSIS
        Beoordeelt een verzamelrun met de detectieregels en geeft de bevindingen terug.

    .DESCRIPTION
        Voert per pc de regels uit Rules.Enabled uit, past de allowlist toe en combineert de
        signalen tot bevindingen. Een regel waarvoor een collector of de baseline ontbreekt, wordt
        overgeslagen; een regel die faalt, houdt de andere niet tegen.

        Invoke-SpoorCollection doet dit automatisch. Gebruik deze functie om een run opnieuw te
        beoordelen, bv. met een aangepaste allowlist.

        Het resultaat komt in '<PC>\analysis.json' in de run-map. Is de run al verzegeld, dan komt
        het in '<Output.Path>\Analyses\<RunId>_<datum-tijd>\<PC>\' en blijft de run ongewijzigd.

    .PARAMETER RunPath
        De run-map van Invoke-SpoorCollection.

    .PARAMETER ComputerName
        Enkel deze pc's beoordelen. Standaard alle pc's in de run.

    .PARAMETER ConfigPath
        Optioneel pad naar het configuratiebestand. Zie Get-SpoorConfig voor de zoekvolgorde.

    .PARAMETER NoVirusTotal
        Slaat de VirusTotal-controle van verdachte bestanden over (deel 10).

    .EXAMPLE
        Invoke-SpoorAnalysis -RunPath $run.Path | Where-Object Severity -eq 'Kritiek'

        Beoordeelt de run opnieuw en toont enkel de kritieke bevindingen.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $RunPath,

        [Parameter()]
        [ValidatePattern('^[A-Za-z0-9-]{1,15}$')]
        [string[]]
        $ComputerName,

        [Parameter()]
        [string]
        $ConfigPath,

        [Parameter()]
        [switch]
        $NoVirusTotal
    )

    $InformationPreference = 'Continue'
    $config = Get-SpoorConfig -Path $ConfigPath
    Initialize-SpoorLog -Path $config.Logging.Path -Level $config.Logging.Level -RetentionDays $config.Logging.RetentionDays

    $run = Get-SpoorRunInfo -Path $RunPath
    $computers = $run.Computers
    if ($ComputerName) {
        $onbekend = @($ComputerName | Where-Object { $_ -notin $run.Computers.ComputerName })
        if ($onbekend.Count -gt 0) {
            throw "Spoor: deze pc('s) zitten niet in de run: $($onbekend -join ', '). Wel aanwezig: $($run.Computers.ComputerName -join ', ')."
        }
        $computers = @($run.Computers | Where-Object { $_.ComputerName -in $ComputerName })
    }

    # WAAROM niet in een verzegelde run schrijven? Het manifest bewijst dat er sinds het verzegelen
    # niets veranderd is. Eén extra of vervangen bestand, zelfs van Spoor zelf, breekt dat bewijs:
    # niemand kan dan nog zien of enkel de analyse toegevoegd is of ook de sporen aangepast zijn.
    # Een analyse is bovendien een mening over het bewijs, en die mag later veranderen (andere
    # regels, andere allowlist). Het bewijs zelf mag dat niet.
    $doelMap = $run.Path
    $manifestPad = Join-Path -Path $run.Path -ChildPath 'manifest.json'
    $verzegeld = Test-Path -LiteralPath $manifestPad -PathType Leaf
    if ($verzegeld) {
        $basis = Join-Path -Path (Join-Path -Path $config.Output.Path -ChildPath 'Analyses') -ChildPath ('{0}_{1}' -f $run.RunId, (Get-Date -Format 'yyyyMMdd-HHmmss'))
        # Twee analyses in dezelfde seconde mogen elkaar niet overschrijven
        $doelMap = $basis
        $nummer = 1
        while (Test-Path -LiteralPath $doelMap) {
            $nummer++
            $doelMap = "$basis-$nummer"
        }
    }

    $bevindingen = [System.Collections.Generic.List[PSCustomObject]]::new()
    foreach ($computer in $computers) {
        $analyse = Invoke-SpoorComputerAnalysis -Config $config -RunPath $run.Path -Computer $computer -NoVirusTotal:$NoVirusTotal
        Export-SpoorAnalysis -Analysis $analyse -Path (Join-Path -Path $doelMap -ChildPath $computer.ComputerName)
        foreach ($bevinding in $analyse.Findings) {
            $bevindingen.Add($bevinding)
        }
    }

    if ($verzegeld) {
        # Mag wel: custody.jsonl staat bewust niet in het manifest (zie Add-SpoorCustodyEntry)
        $hash = (Get-FileHash -LiteralPath $manifestPad -Algorithm SHA256 -ErrorAction Stop).Hash
        Add-SpoorCustodyEntry -Path $run.Path -Action 'Geanalyseerd' -ManifestSha256 $hash -Comment "$($bevindingen.Count) bevinding(en). Resultaat: $doelMap"
    }
    Write-SpoorLog -Message "Analyse klaar. Resultaten: $doelMap" -Level Info -Component 'Analysis'

    $bevindingen | Sort-Object -Property @{ Expression = { @('Kritiek', 'Waarschuwing', 'Info').IndexOf($_.Severity) } }, @{ Expression = 'Score'; Descending = $true }, ComputerName, Subject
}
