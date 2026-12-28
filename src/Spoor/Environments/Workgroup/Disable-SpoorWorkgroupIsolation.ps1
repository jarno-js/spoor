function Disable-SpoorWorkgroupIsolation {
    <#
    .SYNOPSIS
        Draait Enable-SpoorWorkgroupIsolation exact terug.
    #>

    <#
    .DESCRIPTION
        Herstelt, via de sessie, de firewallprofielen (Enabled, DefaultInboundAction,
        DefaultOutboundAction) naar de staat van vóór de isolatie, verwijdert de groep
        'Spoor Isolatie' en een eventuele nog openstaande veiligheidsnet-taak. Zie
        Remote/SpoorWorkgroupIsolationAction.ps1.

        ConfirmImpact High (één bevestiging per pc, geen "per instelling" zoals bv.
        Enable-SpoorLogging): dit is één duidelijke alles-of-niets-bewerking die de pc terugzet
        naar de staat van voor de isolatie.

        Heeft BEWUST geen -Local: zie Environments/README.md.

        Een fout bij één pc houdt de andere pc's niet tegen.

    .PARAMETER Config
        De Spoor-configuratie (hashtable), bv. via Get-SpoorConfig.

    .PARAMETER ComputerName
        De doel-pc('s) waarvan de isolatie ongedaan gemaakt moet worden.

    .EXAMPLE
        Disable-SpoorWorkgroupIsolation -Config $config -ComputerName 'PC-01' -Confirm:$false
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $Config,

        [Parameter(Mandatory)]
        [ValidatePattern('^[A-Za-z0-9-]{1,15}$')]
        [string[]]
        $ComputerName
    )

    $component = 'Environment:Workgroup'
    $actieScript = [scriptblock]::Create((Get-Content -LiteralPath (Join-Path -Path $PSScriptRoot -ChildPath 'Remote\SpoorWorkgroupIsolationAction.ps1') -Raw))

    foreach ($naam in $ComputerName) {
        $status = 'Fout'
        $melding = ''
        $sessie = $null

        try {
            if (-not $PSCmdlet.ShouldProcess($naam, 'Isolatie ongedaan maken: firewall terugzetten naar de staat van voor de isolatie')) {
                $status = 'Overgeslagen'
                $melding = 'Niet uitgevoerd (-WhatIf of niet bevestigd).'
                continue
            }

            $sessie = New-SpoorWorkgroupSession -Config $Config -ComputerName $naam -ErrorAction Stop
            Invoke-Command -Session $sessie -ScriptBlock $actieScript -ArgumentList @('Disable') -ErrorAction Stop | Out-Null

            $status = 'OK'
            $melding = 'Isolatie ongedaan gemaakt; de firewall staat terug zoals voor de isolatie.'
            Write-SpoorLog -Message "Isolatie van $naam ongedaan gemaakt." -Level Info -ComputerName $naam -Component $component
        } catch {
            $melding = $_.Exception.Message
            Write-SpoorLog -Message "Isolatie van $naam ongedaan maken is mislukt: $melding" -Level Warning -ComputerName $naam -Component $component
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
