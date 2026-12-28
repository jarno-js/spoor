function Disable-SpoorWorkgroupLogging {
    <#
    .SYNOPSIS
        Draait de logging-instellingen van Enable-SpoorWorkgroupLogging exact terug.

    .DESCRIPTION
        Herstelt per pc de audit-instellingen (auditpol /restore met de back-up van
        Enable-SpoorWorkgroupLogging), de twee registersleutels (teruggezet, of verwijderd als
        ze voordien niet bestonden) en de maximale grootte van het Security-logboek. Verwijdert
        daarna de back-up en HKLM:\SOFTWARE\Spoor\Logging: een volgende Enable-aanroep begint
        dan weer met een verse back-up van de dan geldende staat.

        ConfirmImpact High (geen "per instelling", zoals Enable): dit is één grote, alles-of-
        niets-bewerking die de pc terugzet naar de staat van voor Enable, dus één duidelijke
        bevestiging per pc is hier genoeg.

        Een fout bij één pc houdt de andere pc's niet tegen.

    .PARAMETER Config
        De Spoor-configuratie (hashtable), bv. via Get-SpoorConfig.

    .PARAMETER ComputerName
        Enkel deze pc's. Standaard alle pc's uit de configuratie.

    .PARAMETER Local
        Draait logging op DEZE pc terug, zonder sessie.

    .EXAMPLE
        Disable-SpoorWorkgroupLogging -Config $config -Confirm:$false

        Draait de logging-instellingen van alle pc's uit de configuratie terug.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High', DefaultParameterSetName = 'Remote')]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $Config,

        [Parameter(ParameterSetName = 'Remote')]
        [ValidatePattern('^[A-Za-z0-9-]{1,15}$')]
        [string[]]
        $ComputerName,

        [Parameter(Mandatory, ParameterSetName = 'Local')]
        [switch]
        $Local
    )

    $component = 'Environment:Workgroup'
    if ($Local) {
        $teDoen = @($env:COMPUTERNAME)
    } else {
        $teDoen = @($ComputerName | Where-Object { $_ })
        if ($teDoen.Count -eq 0) {
            $teDoen = @($Config.Computers | ForEach-Object { $_.Name })
        }
    }

    $actieScript = [scriptblock]::Create((Get-Content -LiteralPath (Join-Path -Path $PSScriptRoot -ChildPath 'Remote\SpoorWorkgroupLoggingAction.ps1') -Raw))

    foreach ($naam in $teDoen) {
        $status = 'Fout'
        $melding = ''
        $sessie = $null

        try {
            if (-not $PSCmdlet.ShouldProcess($naam, 'Logging-instellingen exact terugzetten naar de staat van voor Enable-SpoorLogging')) {
                $status = 'Overgeslagen'
                $melding = 'Niet uitgevoerd (-WhatIf of niet bevestigd).'
                continue
            }

            if ($Local) {
                & $actieScript -Action 'Disable' -AuditSettings $null | Out-Null
            } else {
                $sessie = New-SpoorWorkgroupSession -Config $Config -ComputerName $naam -ErrorAction Stop
                Invoke-Command -Session $sessie -ScriptBlock $actieScript -ArgumentList 'Disable', $null -ErrorAction Stop | Out-Null
            }

            $status = 'OK'
            $melding = 'Teruggezet naar de staat van voor Enable-SpoorLogging.'
            Write-SpoorLog -Message "Logging op $naam teruggedraaid." -Level Info -ComputerName $naam -Component $component
        } catch {
            $melding = $_.Exception.Message
            Write-SpoorLog -Message "Logging terugdraaien op $naam mislukt: $melding" -Level Warning -ComputerName $naam -Component $component
        } finally {
            if ($null -ne $sessie) {
                Remove-PSSession -Session $sessie -ErrorAction SilentlyContinue
            }
            [PSCustomObject]@{
                ComputerName = $naam
                Status       = $status
                Message      = $melding
            }
        }
    }
}
