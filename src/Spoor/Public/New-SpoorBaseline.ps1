function New-SpoorBaseline {
    <#
    .SYNOPSIS
        Neemt een nieuwe baseline: een momentopname van de gezonde situatie.

    .DESCRIPTION
        Verzamelt enkel met de collectors die met een baseline te vergelijken zijn, en duidt die
        run daarna aan als baseline (Set-SpoorBaseline). Een pc waar een collector mislukte,
        krijgt geen baseline: een onvolledige referentie zou later valse verschillen geven.

        Doe dit enkel op pc's waarvan je zeker bent dat ze schoon zijn.

    .PARAMETER ComputerName
        Enkel voor deze pc's. Standaard alle pc's uit de configuratie.

    .PARAMETER Local
        Neemt een baseline van DEZE pc, zonder remoting.

    .PARAMETER ConfigPath
        Optioneel pad naar het configuratiebestand. Zie Get-SpoorConfig voor de zoekvolgorde.

    .EXAMPLE
        New-SpoorBaseline -ComputerName 'PC-01'

        Neemt een baseline van PC-01.
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Remote')]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(ParameterSetName = 'Remote')]
        [ValidatePattern('^[A-Za-z0-9-]{1,15}$')]
        [string[]]
        $ComputerName,

        [Parameter(Mandatory, ParameterSetName = 'Local')]
        [switch]
        $Local,

        [Parameter()]
        [string]
        $ConfigPath
    )

    $collectors = @(Get-SpoorCollector | Where-Object { $_.BaselineKeyProperty } | ForEach-Object { $_.Name })
    if ($collectors.Count -eq 0) {
        throw 'Spoor: geen enkele collector ondersteunt een baseline (BaselineKeyProperty in Collector.psd1).'
    }

    $doel = @{}
    $omschrijving = "alle pc's uit de configuratie"
    if ($Local) {
        $doel.Local = $true
        $omschrijving = $env:COMPUTERNAME
    } elseif ($ComputerName) {
        $doel.ComputerName = $ComputerName
        $omschrijving = $ComputerName -join ', '
    }
    if (-not $PSCmdlet.ShouldProcess($omschrijving, 'Baseline nemen')) {
        return
    }

    $run = Invoke-SpoorCollection -Collector $collectors -ConfigPath $ConfigPath -NoBaselineCompare @doel
    if (-not $run.ManifestSha256) {
        throw "Spoor: de run '$($run.Path)' kon niet verzegeld worden en is dus geen bruikbare baseline."
    }

    foreach ($pc in ($run.Results | Group-Object -Property ComputerName)) {
        if (@($pc.Group | Where-Object { $_.Status -ne 'OK' }).Count -gt 0) {
            Write-SpoorLog -Message "$($pc.Name) krijgt geen baseline: niet alle collectors zijn gelukt." -Level Warning -ComputerName $pc.Name -Component 'Baseline'
            continue
        }
        # Vraagt zelf bevestiging als er al een baseline is
        Set-SpoorBaseline -RunPath $run.Path -ComputerName $pc.Name -ConfigPath $ConfigPath
    }
}
