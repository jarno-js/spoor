#Requires -Version 5.1

<#
.SYNOPSIS
    Voert de eenmalige Spoor-onboarding uit op deze doel-pc.

.DESCRIPTION
    Maakt het lokale account spoor-admin aan, zet LocalAccountTokenFilterPolicy, maakt
    een WinRM-certificaat, schakelt PowerShell Remoting enkel via HTTPS in en beperkt dat
    met een firewallregel tot het IP-adres van de beheer-pc. De stappen bouwen op elkaar
    voort: als een stap mislukt, stopt het script en wordt er niet verder gegaan. Het
    logbestand en client-info.json worden wel ALTIJD weggeschreven, ook bij een fout,
    zodat de beheer-pc altijd kan zien wat er precies gebeurd is.

    Het script is idempotent: het tweemaal uitvoeren op dezelfde pc geeft hetzelfde
    resultaat (bestaande onderdelen worden hergebruikt in plaats van gedupliceerd).

    Dit script draait standalone op de doel-pc, in Windows PowerShell 5.1, en heeft de
    Spoor-module niet nodig (die staat niet op de doel-pc).

.PARAMETER ResetPassword
    Reset het wachtwoord van spoor-admin als het account al bestaat, en exporteert de
    nieuwe credential. Zonder deze schakelaar blijft het wachtwoord van een bestaand
    account ongewijzigd.

.PARAMETER SettingsPath
    Pad naar client-settings.psd1. Standaard hetzelfde bestand naast dit script.

.PARAMETER ManagementSubnet
    Optioneel, bv. '192.168.56.0/24' (voor een demo-beheernetwerk met host-only-kaarten):
    beperkt de Subject Alternative Name van het WinRM-certificaat en de IPAddresses in
    client-info.json tot adressen uit DIT subnet. Zonder deze parameter (de standaard)
    komen ALLE bruikbare IPv4-adressen van deze pc erin, zoals voorheen. Nodig op een pc met
    meerdere netwerkkaarten (bv. een VM met ook een NAT-kaart) waarvan er maar één echt bij
    het beheernetwerk hoort: zonder deze beperking zou de registratie ook een adres bevatten
    dat de beheer-pc nooit kan gebruiken (en dat op een VM bovendien identiek kan zijn aan
    dat van een andere doel-pc, bv. 10.0.2.15 op elke VM).

.EXAMPLE
    powershell.exe -ExecutionPolicy Bypass -File .\Initialize-SpoorClient.ps1

    Voert de onboarding uit met de instellingen uit client-settings.psd1 naast dit script.

.EXAMPLE
    .\Initialize-SpoorClient.ps1 -WhatIf

    Toont welke stappen uitgevoerd zouden worden, zonder iets op deze pc te wijzigen.
#>
[CmdletBinding(SupportsShouldProcess)]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '', Justification = 'Het wachtwoord wordt hier cryptografisch veilig willekeurig gegenereerd (New-SpoorClientPassword) en enkel lokaal in het geheugen gebruikt om het account aan te maken; het is geen hardcoded of extern aangeleverd wachtwoord.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'ManagementSubnet', Justification = 'Wordt enkel gebruikt BINNEN de -Actie-scriptblocks van Invoke-SpoorClientStep (New-SpoorClientCertificate/Export-SpoorClientRegistration); de analyse van deze regel kijkt niet in zulke geneste scriptblocks.')]
param(
    [Parameter()]
    [switch]
    $ResetPassword,

    [Parameter()]
    [string]
    # GEEN $PSScriptRoot als standaardwaarde in dit param()-blok: in Windows PowerShell
    # 5.1 is $PSScriptRoot op het moment dat param()-standaardwaarden bepaald worden nog
    # leeg als het script via "powershell.exe -File" gestart wordt (bv. vanaf een andere
    # werkmap). Join-Path krijgt dan een lege Path en gooit een fout. De echte standaard
    # wordt daarom hieronder, in de BODY van het script, bepaald (daar is $PSScriptRoot wel
    # altijd gevuld).
    $SettingsPath,

    [Parameter()]
    [string]
    $ManagementSubnet
)

Set-StrictMode -Version Latest

if (-not $SettingsPath) {
    $SettingsPath = Join-Path -Path $PSScriptRoot -ChildPath 'client-settings.psd1'
}

. (Join-Path -Path $PSScriptRoot -ChildPath 'SpoorClient.Functions.ps1')

$stappenVolgorde = @(
    'Vereisten controleren',
    'Lokaal account spoor-admin aanmaken/controleren',
    'LocalAccountTokenFilterPolicy instellen',
    'WinRM-certificaat aanmaken/hergebruiken',
    'PowerShell Remoting via HTTPS inschakelen',
    'Firewallregel aanmaken',
    'Registratiegegevens wegschrijven'
)

# Een orchestrator-script dat zelf ShouldProcess per onderliggende functie zou moeten
# doorgeven is onnodig complex zodra stappen elkaars resultaat nodig hebben (bv. het
# certificaat-thumbprint voor de WinRM-listener). Bij -WhatIf tonen we daarom gewoon de
# geplande stappen en stoppen we meteen: er wordt dan gegarandeerd niets gewijzigd.
if ($WhatIfPreference) {
    Write-Information 'Spoor: -WhatIf opgegeven. Er wordt niets gewijzigd. De volgende stappen zouden uitgevoerd worden:' -InformationAction Continue
    foreach ($stap in $stappenVolgorde) {
        Write-Information " - $stap" -InformationAction Continue
    }
    return
}

if (-not (Test-Path -Path $SettingsPath -PathType Leaf)) {
    throw "Spoor: instellingenbestand '$SettingsPath' niet gevonden."
}
$settings = Import-PowerShellDataFile -Path $SettingsPath

$registratiesPath = Join-Path -Path $PSScriptRoot -ChildPath 'Registrations'
$doelMap = Join-Path -Path $registratiesPath -ChildPath $env:COMPUTERNAME
if (-not (Test-Path -Path $doelMap -PathType Container)) {
    New-Item -ItemType Directory -Path $doelMap -Force | Out-Null
}
$logPad = Join-Path -Path $doelMap -ChildPath 'onboarding.log'
$managementCerPad = Join-Path -Path $PSScriptRoot -ChildPath 'management.cer'

$stappen = New-Object -TypeName 'System.Collections.Generic.List[PSCustomObject]'
$prereq = $null
$winrmCertificaat = $null
$secureWachtwoord = $null

function Invoke-SpoorClientStep {
    <#
    .SYNOPSIS
        Voert één onboardingstap uit, logt het resultaat en stopt bij een fout.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]
        $Naam,

        [Parameter(Mandatory)]
        [scriptblock]
        $Actie
    )

    try {
        & $Actie
        $script:Stappen.Add([PSCustomObject]@{ Naam = $Naam; Status = 'OK'; Melding = '' })
        Write-SpoorClientLog -Message "Stap '$Naam' geslaagd." -Level Info -LogPath $logPad
    } catch {
        $script:Stappen.Add([PSCustomObject]@{ Naam = $Naam; Status = 'Fout'; Melding = $_.Exception.Message })
        Write-SpoorClientLog -Message "Stap '$Naam' mislukt: $($_.Exception.Message)" -Level Error -LogPath $logPad
        throw
    }
}

Write-SpoorClientLog -Message 'Spoor-onboarding gestart.' -Level Info -LogPath $logPad
if ($ResetPassword) {
    Write-SpoorClientLog -Message 'ResetPassword is opgegeven: het wachtwoord van spoor-admin wordt gereset als het account al bestaat.' -Level Info -LogPath $logPad
}

try {
    try {
        Invoke-SpoorClientStep -Naam 'Vereisten controleren' -Actie {
            $script:Prereq = Test-SpoorClientPrerequisite
        }

        Invoke-SpoorClientStep -Naam 'Lokaal account spoor-admin aanmaken/controleren' -Actie {
            $bestaatAlAccount = $null -ne (Get-LocalUser -Name 'spoor-admin' -ErrorAction SilentlyContinue)
            if (-not $bestaatAlAccount -or $ResetPassword) {
                $plainWachtwoord = New-SpoorClientPassword
                $script:SecureWachtwoord = ConvertTo-SecureString -String $plainWachtwoord -AsPlainText -Force
            }
            Set-SpoorClientAccount -Password $script:SecureWachtwoord -ResetPassword:$ResetPassword -Confirm:$false | Out-Null
        }

        Invoke-SpoorClientStep -Naam 'LocalAccountTokenFilterPolicy instellen' -Actie {
            Set-SpoorClientTokenPolicy -Confirm:$false
        }

        Invoke-SpoorClientStep -Naam 'WinRM-certificaat aanmaken/hergebruiken' -Actie {
            $script:WinrmCertificaat = New-SpoorClientCertificate -ManagementSubnet $ManagementSubnet -Confirm:$false
        }

        Invoke-SpoorClientStep -Naam 'PowerShell Remoting via HTTPS inschakelen' -Actie {
            Set-SpoorClientWinRM -CertificateThumbprint $script:WinrmCertificaat.Thumbprint -Confirm:$false
        }

        Invoke-SpoorClientStep -Naam 'Firewallregel aanmaken' -Actie {
            Set-SpoorClientFirewall -ManagementHostIP $settings.ManagementHostIP -Confirm:$false
        }
    } finally {
        # ALTIJD uitvoeren, ook als een vorige stap gefaald is: de beheer-pc moet kunnen
        # zien wat er wél gelukt is en wat niet, via client-info.json en het logbestand.
        # Deze stap verschijnt zelf ook in het stappenoverzicht (OK/Fout). Faalt ze (bv.
        # de credential kon niet versleuteld worden), dan gooit Invoke-SpoorClientStep
        # door: dat vervangt een eventuele eerdere fout en stopt het script alsnog met
        # DEZE foutmelding, in plaats van verderop "Klaar." te melden.
        Invoke-SpoorClientStep -Naam 'Registratiegegevens wegschrijven' -Actie {
            Export-SpoorClientRegistration -RegistrationsPath $registratiesPath -ManagementCertificatePath $managementCerPad `
                -WinRMCertificate $script:WinrmCertificaat -Password $script:SecureWachtwoord -Port $settings.Port `
                -Prerequisite $script:Prereq -Steps $script:Stappen -ManagementSubnet $ManagementSubnet -Confirm:$false
        }
    }
} catch {
    Write-SpoorClientLog -Message "Onboarding gestopt door een fout: $($_.Exception.Message)" -Level Error -LogPath $logPad
    # GEEN "... | Write-Information" (zonder -MessageData): in Windows PowerShell 5.1 bindt
    # een pipeline niet op de MessageData-parameter van Write-Information (dat vraagt
    # interactief om de parameter, of geeft "Missing mandatory parameter" niet-interactief).
    # In PowerShell 7 werkt dat wel, dus dit viel hier niet op tot de echte VM-test.
    Write-Information -MessageData ($stappen | Format-Table -AutoSize | Out-String) -InformationAction Continue
    throw "Spoor: de onboarding is gestopt. $($_.Exception.Message) Bekijk '$logPad' voor meer details, los het probleem op en voer dit script opnieuw uit (dat is veilig, het is idempotent)."
}

Write-Information -MessageData ($stappen | Format-Table -AutoSize | Out-String) -InformationAction Continue
Write-Information -MessageData 'Klaar. Breng de USB-stick terug naar de beheer-pc en voer Register-SpoorClient uit (deel 3).' -InformationAction Continue
