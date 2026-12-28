#Requires -Version 5.1

<#
.SYNOPSIS
    Draait de Spoor-onboarding op deze doel-pc volledig terug.

.DESCRIPTION
    Verwijdert alles wat Initialize-SpoorClient.ps1 heeft aangemaakt: de firewallregel
    (groep 'Spoor'), de WinRM-HTTPS-listener, het certificaat 'Spoor WinRM', het account
    spoor-admin en de registersleutel HKLM:\SOFTWARE\Spoor. Zet
    LocalAccountTokenFilterPolicy terug naar de waarde van vóór de onboarding (of
    verwijdert de waarde helemaal als die er voordien niet was).

    Spoor verwijderde bij de installatie de HTTP-listener en schakelde de ingebouwde
    firewallregels 'WINRM-HTTP-In-TCP*' uit. Deze Uninstall maakt die regels bewust NIET
    opnieuw actief (veiligere standaard: geen listener betekent dat er na deze Uninstall
    geen enkele WinRM-luisteraar meer actief is). Het einde van dit script legt uit hoe
    je het standaard-remoting van Windows terugzet (Enable-PSRemoting) of volledig
    uitschakelt (Disable-PSRemoting).

    Dit script draait standalone op de doel-pc, in Windows PowerShell 5.1.

.EXAMPLE
    powershell.exe -ExecutionPolicy Bypass -File .\Uninstall-SpoorClient.ps1

    Draait de onboarding terug, na een bevestigingsvraag.
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param()

Set-StrictMode -Version Latest

. (Join-Path -Path $PSScriptRoot -ChildPath 'SpoorClient.Functions.ps1')

if (-not $PSCmdlet.ShouldProcess($env:COMPUTERNAME, 'De volledige Spoor-onboarding terugdraaien (account, firewallregel, certificaat, registerwijziging)')) {
    return
}

$resultaten = New-Object -TypeName 'System.Collections.Generic.List[PSCustomObject]'

function Add-SpoorUninstallResult {
    <#
    .SYNOPSIS
        Voegt het resultaat van één terugdraaistap toe aan het overzicht.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]
        $Naam,

        [Parameter(Mandatory)]
        [ValidateSet('OK', 'Overgeslagen', 'Fout')]
        [string]
        $Status,

        [Parameter()]
        [string]
        $Melding = ''
    )

    $script:Resultaten.Add([PSCustomObject]@{ Naam = $Naam; Status = $Status; Melding = $Melding })
}

# 1. Firewallregel
try {
    $regels = @(Get-NetFirewallRule -Group 'Spoor' -ErrorAction SilentlyContinue)
    if ($regels.Count -gt 0) {
        $regels | Remove-NetFirewallRule
        Add-SpoorUninstallResult -Naam 'Firewallregel' -Status 'OK' -Melding 'Verwijderd.'
    } else {
        Add-SpoorUninstallResult -Naam 'Firewallregel' -Status 'Overgeslagen' -Melding 'Bestond niet.'
    }
} catch {
    Add-SpoorUninstallResult -Naam 'Firewallregel' -Status 'Fout' -Melding $_.Exception.Message
}

# 2. WinRM HTTPS-listener
try {
    $listeners = @(Get-ChildItem -Path 'WSMan:\localhost\Listener' -ErrorAction SilentlyContinue |
            Where-Object { $_.Keys -contains 'Transport=HTTPS' })
    if ($listeners.Count -gt 0) {
        foreach ($listener in $listeners) {
            Remove-Item -Path $listener.PSPath -Recurse -Force
        }
        Add-SpoorUninstallResult -Naam 'WinRM HTTPS-listener' -Status 'OK' -Melding 'Verwijderd.'
    } else {
        Add-SpoorUninstallResult -Naam 'WinRM HTTPS-listener' -Status 'Overgeslagen' -Melding 'Bestond niet.'
    }
} catch {
    Add-SpoorUninstallResult -Naam 'WinRM HTTPS-listener' -Status 'Fout' -Melding $_.Exception.Message
}

# 3. Certificaat
try {
    $certificaten = @(Get-ChildItem -Path 'Cert:\LocalMachine\My' -ErrorAction SilentlyContinue |
            Where-Object { $_.FriendlyName -eq 'Spoor WinRM' })
    if ($certificaten.Count -gt 0) {
        $certificaten | Remove-Item -Force
        Add-SpoorUninstallResult -Naam 'WinRM-certificaat' -Status 'OK' -Melding 'Verwijderd.'
    } else {
        Add-SpoorUninstallResult -Naam 'WinRM-certificaat' -Status 'Overgeslagen' -Melding 'Bestond niet.'
    }
} catch {
    Add-SpoorUninstallResult -Naam 'WinRM-certificaat' -Status 'Fout' -Melding $_.Exception.Message
}

# 4. LocalAccountTokenFilterPolicy terugzetten
try {
    $policyPad = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
    $spoorStatePad = 'HKLM:\SOFTWARE\Spoor\Client'
    $bewaard = Get-ItemProperty -Path $spoorStatePad -Name 'PreviousLocalAccountTokenFilterPolicy' -ErrorAction SilentlyContinue

    if ($null -eq $bewaard) {
        Add-SpoorUninstallResult -Naam 'LocalAccountTokenFilterPolicy' -Status 'Overgeslagen' -Melding 'Geen bewaarde oorspronkelijke waarde gevonden (onboarding waarschijnlijk nooit uitgevoerd).'
    } elseif ($bewaard.PreviousLocalAccountTokenFilterPolicy -eq 'BestondNiet') {
        Remove-ItemProperty -Path $policyPad -Name 'LocalAccountTokenFilterPolicy' -ErrorAction SilentlyContinue
        Add-SpoorUninstallResult -Naam 'LocalAccountTokenFilterPolicy' -Status 'OK' -Melding 'Verwijderd (bestond niet vóór de onboarding).'
    } else {
        New-ItemProperty -Path $policyPad -Name 'LocalAccountTokenFilterPolicy' -Value ([int]$bewaard.PreviousLocalAccountTokenFilterPolicy) -PropertyType DWord -Force | Out-Null
        Add-SpoorUninstallResult -Naam 'LocalAccountTokenFilterPolicy' -Status 'OK' -Melding "Teruggezet naar $($bewaard.PreviousLocalAccountTokenFilterPolicy)."
    }
} catch {
    Add-SpoorUninstallResult -Naam 'LocalAccountTokenFilterPolicy' -Status 'Fout' -Melding $_.Exception.Message
}

# 5. Account spoor-admin
try {
    $account = Get-LocalUser -Name 'spoor-admin' -ErrorAction SilentlyContinue
    if ($null -ne $account) {
        Remove-LocalUser -Name 'spoor-admin'
        Add-SpoorUninstallResult -Naam 'Account spoor-admin' -Status 'OK' -Melding 'Verwijderd.'
    } else {
        Add-SpoorUninstallResult -Naam 'Account spoor-admin' -Status 'Overgeslagen' -Melding 'Bestond niet.'
    }
} catch {
    Add-SpoorUninstallResult -Naam 'Account spoor-admin' -Status 'Fout' -Melding $_.Exception.Message
}

# 6. Registersleutel HKLM:\SOFTWARE\Spoor
try {
    if (Test-Path -Path 'HKLM:\SOFTWARE\Spoor') {
        Remove-Item -Path 'HKLM:\SOFTWARE\Spoor' -Recurse -Force
        Add-SpoorUninstallResult -Naam 'Registersleutel HKLM:\SOFTWARE\Spoor' -Status 'OK' -Melding 'Verwijderd.'
    } else {
        Add-SpoorUninstallResult -Naam 'Registersleutel HKLM:\SOFTWARE\Spoor' -Status 'Overgeslagen' -Melding 'Bestond niet.'
    }
} catch {
    Add-SpoorUninstallResult -Naam 'Registersleutel HKLM:\SOFTWARE\Spoor' -Status 'Fout' -Melding $_.Exception.Message
}

# 7. Standaard WinRM HTTP-firewallregels: bewust NIET opnieuw inschakelen
try {
    $httpFirewallRegels = @(Get-NetFirewallRule -Name 'WINRM-HTTP-In-TCP*' -ErrorAction SilentlyContinue)
    if ($httpFirewallRegels.Count -gt 0) {
        Add-SpoorUninstallResult -Naam 'Firewallregels WinRM HTTP (ingebouwd)' -Status 'Overgeslagen' -Melding 'Blijven uitgeschakeld (veiligere standaard). Voer Enable-PSRemoting -Force uit om ze terug in te schakelen.'
    } else {
        Add-SpoorUninstallResult -Naam 'Firewallregels WinRM HTTP (ingebouwd)' -Status 'Overgeslagen' -Melding 'Niet gevonden op deze pc.'
    }
} catch {
    Add-SpoorUninstallResult -Naam 'Firewallregels WinRM HTTP (ingebouwd)' -Status 'Fout' -Melding $_.Exception.Message
}

# GEEN "... | Write-Information" (zonder -MessageData): in Windows PowerShell 5.1 bindt een
# pipeline niet op de MessageData-parameter van Write-Information (dat vraagt interactief om
# de parameter, of geeft "Missing mandatory parameter" niet-interactief). In PowerShell 7
# werkt dat wel, dus dit viel hier niet op tot de echte VM-test.
Write-Information -MessageData ($resultaten | Format-Table -AutoSize | Out-String) -InformationAction Continue
Write-Information '' -InformationAction Continue
Write-Information 'PowerShell Remoting heeft nu geen listener meer (Spoor verwijderde de HTTP-listener bij de installatie).' -InformationAction Continue
Write-Information 'Wil je het standaard-remoting van Windows terug, voer dan uit: Enable-PSRemoting -Force' -InformationAction Continue
Write-Information 'Wil je het volledig uit, voer dan uit: Disable-PSRemoting -Force' -InformationAction Continue
