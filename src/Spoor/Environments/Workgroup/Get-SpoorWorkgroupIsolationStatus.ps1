function Get-SpoorWorkgroupIsolationStatus {
    <#
    .SYNOPSIS
        Leest of een doel-pc geïsoleerd is, sinds wanneer, door wie en of het veiligheidsnet
        er nog staat.
    #>

    <#
    .DESCRIPTION
        Leest ENKEL (firewallregels in de groep 'Spoor Isolatie', de geplande taak, en de
        back-up-registersleutel op de doel-pc zelf); wijzigt niets. Zie
        Remote/SpoorWorkgroupIsolationAction.ps1.

        Heeft BEWUST geen -Local: zie Environments/README.md.

        Een fout bij één pc (bv. niet bereikbaar) houdt de andere pc's niet tegen.

    .PARAMETER Config
        De Spoor-configuratie (hashtable), bv. via Get-SpoorConfig.

    .PARAMETER ComputerName
        De doel-pc('s). Standaard alle pc's uit de configuratie.

    .EXAMPLE
        Get-SpoorWorkgroupIsolationStatus -Config $config -ComputerName 'PC-01'
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $Config,

        [Parameter()]
        [ValidatePattern('^[A-Za-z0-9-]{1,15}$')]
        [string[]]
        $ComputerName
    )

    $component = 'Environment:Workgroup'
    $teDoen = @($ComputerName | Where-Object { $_ })
    if ($teDoen.Count -eq 0) {
        $teDoen = @($Config.Computers | ForEach-Object { $_.Name })
    }

    $actieScript = [scriptblock]::Create((Get-Content -LiteralPath (Join-Path -Path $PSScriptRoot -ChildPath 'Remote\SpoorWorkgroupIsolationAction.ps1') -Raw))

    foreach ($naam in $teDoen) {
        $status = 'Fout'
        $melding = ''
        $antwoord = $null
        $sessie = $null

        try {
            $sessie = New-SpoorWorkgroupSession -Config $Config -ComputerName $naam -ErrorAction Stop
            $antwoord = Invoke-Command -Session $sessie -ScriptBlock $actieScript -ArgumentList @('GetStatus') -ErrorAction Stop

            $status = 'OK'
            $melding = 'Niet geïsoleerd.'
            if ($antwoord.IsIsolated) {
                $melding = "Geïsoleerd sinds $($antwoord.IsolatedAtUtc) door $($antwoord.IsolatedBy) ($($antwoord.RuleCount) regel(s))."
            }
        } catch {
            $melding = $_.Exception.Message
            Write-SpoorLog -Message "Isolatiestatus van $naam kon niet gelezen worden: $melding" -Level Warning -ComputerName $naam -Component $component
        } finally {
            if ($null -ne $sessie) {
                Remove-PSSession -Session $sessie -ErrorAction SilentlyContinue
            }
            [PSCustomObject]@{
                ComputerName      = $naam
                IsIsolated        = $(if ($antwoord) { $antwoord.IsIsolated } else { $null })
                IsolatedAtUtc     = $(if ($antwoord) { $antwoord.IsolatedAtUtc } else { $null })
                IsolatedBy        = $(if ($antwoord) { $antwoord.IsolatedBy } else { $null })
                Reason            = $(if ($antwoord) { $antwoord.Reason } else { $null })
                RuleCount         = $(if ($antwoord) { $antwoord.RuleCount } else { 0 })
                SafetyTaskPresent = $(if ($antwoord) { $antwoord.SafetyTaskPresent } else { $null })
                Status            = $status
                Message           = $melding
            }
        }
    }
}
