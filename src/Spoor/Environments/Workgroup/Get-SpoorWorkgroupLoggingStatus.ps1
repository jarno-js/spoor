function Get-SpoorWorkgroupLoggingStatus {
    <#
    .SYNOPSIS
        Leest per pc (of lokaal) of de logging-instellingen van Enable-SpoorWorkgroupLogging aanstaan.

    .DESCRIPTION
        Leest ENKEL (auditpol /get, de registersleutels, de loggrootte); wijzigt niets. Geeft
        per pc de instellingen terug met Desired/Current/IsOk, zodat een onderzoeker meteen
        ziet of ontbrekende events bij het verzamelen (collector Events) betekenen "er is niets
        gebeurd" of "het werd niet gelogd".

    .PARAMETER Config
        De Spoor-configuratie (hashtable), bv. via Get-SpoorConfig.

    .PARAMETER ComputerName
        Enkel deze pc's. Standaard alle pc's uit de configuratie.

    .PARAMETER Local
        Leest de logging-status van DEZE pc, zonder sessie.

    .EXAMPLE
        Get-SpoorWorkgroupLoggingStatus -Config $config

        Leest de logging-status van alle pc's uit de configuratie.
    #>
    [CmdletBinding(DefaultParameterSetName = 'Remote')]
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
    $instellingen = Get-SpoorAuditSetting -Config $Config

    foreach ($naam in $teDoen) {
        $status = 'Fout'
        $melding = ''
        $items = @()
        $sessie = $null

        try {
            if ($Local) {
                $antwoord = & $actieScript -Action 'GetStatus' -AuditSettings $instellingen
            } else {
                $sessie = New-SpoorWorkgroupSession -Config $Config -ComputerName $naam -ErrorAction Stop
                $antwoord = Invoke-Command -Session $sessie -ScriptBlock $actieScript -ArgumentList 'GetStatus', $instellingen -ErrorAction Stop
            }

            $items = @($antwoord.Items)
            $nietOk = @($items | Where-Object { -not $_.IsOk })
            $status = 'OK'
            $melding = 'Alle instellingen staan zoals gewenst.'
            if ($nietOk.Count -gt 0) {
                $status = 'Afwijkend'
                $melding = "$($nietOk.Count) instelling(en) staan niet zoals gewenst: $($nietOk.Name -join '; ')."
            }
        } catch {
            $melding = $_.Exception.Message
            Write-SpoorLog -Message "Logging-status van $naam kon niet gelezen worden: $melding" -Level Warning -ComputerName $naam -Component $component
        } finally {
            if ($null -ne $sessie) {
                Remove-PSSession -Session $sessie -ErrorAction SilentlyContinue
            }
            [PSCustomObject]@{
                ComputerName = $naam
                Items        = $items
                Status       = $status
                Message      = $melding
            }
        }
    }
}
