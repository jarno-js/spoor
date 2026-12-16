function Compare-SpoorBaseline {
    <#
    .SYNOPSIS
        Toont wat er op een pc veranderd is sinds de baseline.

    .DESCRIPTION
        Vergelijkt een run met de baseline van elke pc, voor alle collectors die een
        BaselineKeyProperty hebben en in beide runs gelukt zijn. Een verschil is Nieuw,
        Verdwenen of Gewijzigd. Dat is nog geen bewijs van een aanval: ook een update of een
        nieuw programma geeft verschillen.

        De baseline zelf wordt eerst gecontroleerd. Is ze gewijzigd, dan weigert Spoor ze te
        gebruiken en volgt een waarschuwing.

    .PARAMETER RunPath
        De run-map van Invoke-SpoorCollection.

    .PARAMETER ComputerName
        Enkel deze pc's vergelijken. Standaard alle pc's in de run.

    .PARAMETER ConfigPath
        Optioneel pad naar het configuratiebestand. Zie Get-SpoorConfig voor de zoekvolgorde.

    .EXAMPLE
        Compare-SpoorBaseline -RunPath $run.Path | Where-Object ChangeType -eq 'Nieuw'

        Toont alles wat er sinds de baseline bijgekomen is.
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
        $ConfigPath
    )

    $InformationPreference = 'Continue'
    $config = Get-SpoorConfig -Path $ConfigPath
    Initialize-SpoorLog -Path $config.Logging.Path -Level $config.Logging.Level -RetentionDays $config.Logging.RetentionDays

    $run = Get-SpoorRunInfo -Path $RunPath
    $computers = @($run.Computers.ComputerName)
    if ($ComputerName) {
        $onbekend = @($ComputerName | Where-Object { $_ -notin $computers })
        if ($onbekend.Count -gt 0) {
            throw "Spoor: deze pc('s) zitten niet in de run: $($onbekend -join ', '). Wel aanwezig: $($computers -join ', ')."
        }
        $computers = $ComputerName
    }

    foreach ($naam in $computers) {
        $vergelijking = Get-SpoorBaselineComparison -RunPath $run.Path -ComputerName $naam -OutputPath $config.Output.Path
        Write-SpoorBaselineSummary -Comparison $vergelijking
        $vergelijking.Changes
    }
}
