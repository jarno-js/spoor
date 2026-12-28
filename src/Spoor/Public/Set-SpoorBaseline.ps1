function Set-SpoorBaseline {
    <#
    .SYNOPSIS
        Duidt een bestaande run aan als baseline van een pc.

    .DESCRIPTION
        Een baseline is een gewone, verzegelde run die vastlegt hoe de pc eruitziet als alles in
        orde is. Deze functie kopieert niets: ze bewaart in '<Output.Path>\Baselines\<PC>.json'
        een verwijzing naar de run, samen met de hash van het manifest. Verwijder die run dus
        niet. Een run die niet intact is, wordt geweigerd.

        Neem een baseline enkel van een pc waarvan je zeker bent dat hij schoon is: wat er nu al
        misloopt, geldt daarna als normaal.

        Een bestaande baseline vervangen vraagt bevestiging.

    .PARAMETER RunPath
        De run-map van Invoke-SpoorCollection.

    .PARAMETER ComputerName
        Enkel voor deze pc's. Standaard alle pc's in de run.

    .PARAMETER ConfigPath
        Optioneel pad naar het configuratiebestand. Zie Get-SpoorConfig voor de zoekvolgorde.

    .EXAMPLE
        Set-SpoorBaseline -RunPath $run.Path -ComputerName 'PC-01'

        Maakt van de run de baseline van PC-01.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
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
        $ConfigPath
    )

    $InformationPreference = 'Continue'
    $config = Get-SpoorConfig -Path $ConfigPath
    Initialize-SpoorLog -Path $config.Logging.Path -Level $config.Logging.Level -RetentionDays $config.Logging.RetentionDays

    $run = Get-SpoorRunInfo -Path $RunPath
    $controle = Test-SpoorEvidencePackage -Path $run.Path
    if (-not $controle.IsIntact) {
        throw "Spoor: deze run kan geen baseline worden. $($controle.Summary)"
    }
    $manifestHash = (Get-FileHash -LiteralPath (Join-Path -Path $run.Path -ChildPath 'manifest.json') -Algorithm SHA256 -ErrorAction Stop).Hash

    if (-not $ComputerName) {
        $ComputerName = @($run.Computers.ComputerName)
    }
    $baselineCollectors = @(Get-SpoorCollector | Where-Object { $_.BaselineKeyProperty } | ForEach-Object { $_.Name })
    $map = Join-Path -Path $config.Output.Path -ChildPath 'Baselines'

    foreach ($naam in $ComputerName) {
        $computer = $run.Computers | Where-Object { $_.ComputerName -eq $naam } | Select-Object -First 1
        if ($null -eq $computer) {
            throw "Spoor: $naam zit niet in de run '$($run.Path)'."
        }
        $gelukt = @($computer.Collectors | Where-Object { $_.Collector -in $baselineCollectors -and $_.Status -eq 'OK' } | ForEach-Object { $_.Collector })
        if ($gelukt.Count -eq 0) {
            throw "Spoor: de run bevat voor $naam geen enkele geslaagde collector die in een baseline past ($($baselineCollectors -join ', '))."
        }

        $pad = Join-Path -Path $map -ChildPath "$naam.json"
        $bestaat = Test-Path -LiteralPath $pad -PathType Leaf
        # Een EERSTE baseline overschrijft niets en vraagt dus ook niets, tenzij de gebruiker
        # zelf -Confirm of -WhatIf meegeeft
        if ($bestaat -or $WhatIfPreference -or $PSBoundParameters.ContainsKey('Confirm')) {
            $actie = 'Baseline instellen'
            if ($bestaat) {
                $actie = 'De BESTAANDE baseline vervangen'
            }
            if (-not $PSCmdlet.ShouldProcess($naam, $actie)) {
                continue
            }
        }
        if ($bestaat) {
            # In het logbestand blijft zo terug te vinden wat vroeger als normaal gold
            $oud = (Get-Content -LiteralPath $pad -Raw) -replace '\s+', ' '
            Write-SpoorLog -Message "De baseline van $naam wordt vervangen. De oude was: $oud" -Level Warning -ComputerName $naam -Component 'Baseline'
        }

        New-Item -ItemType Directory -Path $map -Force -Confirm:$false -ErrorAction Stop | Out-Null
        $baseline = [PSCustomObject]@{
            ComputerName   = $naam
            RunPath        = $run.Path
            RunId          = $run.RunId
            CreatedAtUtc   = [datetime]::UtcNow.ToString('o')
            ManifestSha256 = $manifestHash
            Collectors     = $gelukt
        }
        $baseline | ConvertTo-Json | Set-Content -LiteralPath $pad -Encoding utf8 -Confirm:$false -ErrorAction Stop
        Write-SpoorLog -Message "Baseline van $naam ingesteld ($($gelukt -join ', ')). SHA-256 van het manifest: $manifestHash. Noteer die hash ook apart." -Level Info -ComputerName $naam -Component 'Baseline'
        # 'Spoor.BaselineResult' (zie Spoor.Format.ps1xml): zo tonen New-SpoorBaseline (dat dit
        # resultaat ongewijzigd doorgeeft) en deze functie zelf een nette tabel bij een kale
        # aanroep (Fix 8).
        $baseline.PSObject.TypeNames.Insert(0, 'Spoor.BaselineResult')
        $baseline
    }
}
