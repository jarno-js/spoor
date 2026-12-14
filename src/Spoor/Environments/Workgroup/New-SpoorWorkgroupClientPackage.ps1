function New-SpoorWorkgroupClientPackage {
    <#
    .SYNOPSIS
        Maakt het Workgroup-clientpakket voor de onboarding van een doel-pc.

    .DESCRIPTION
        Bouwt op de beheer-pc een zelfstandig installatiepakket in '<Destination>\SpoorClient\'
        dat meegenomen kan worden naar een doel-pc (bv. op een USB-stick), zonder dat die
        pc verbinding met het netwerk of met de Spoor-module nodig heeft:
          - een kopie van alle standalone client-scripts uit Environments/Workgroup/Client/
          - management.cer: het publieke deel van het beheercertificaat van deze beheer-pc.
            De client versleutelt daarmee later het wachtwoord van spoor-admin met
            Protect-CmsMessage, zodat het nooit leesbaar op de USB-stick staat.
          - client-settings.psd1: de instellingen die de client-scripts nodig hebben
          - een lege map Registrations\, waarin de doel-pc het resultaat van de
            onboarding achterlaat
          - LEESMIJ.txt met instructies in het Nederlands

        Deze functie wordt nooit rechtstreeks aangeroepen: de generieke, omgeving-
        onafhankelijke functie New-SpoorClientPackage zoekt ze op via
        Get-SpoorEnvironmentCommand voor de operatie 'NewClientPackage'.

    .PARAMETER Config
        De Spoor-configuratie (hashtable), bv. via Get-SpoorConfig.

    .PARAMETER Destination
        De map waarin de submap 'SpoorClient' aangemaakt wordt (bv. een USB-stick).

    .PARAMETER Force
        Overschrijft een bestaand 'SpoorClient'-pakket. De map Registrations\ wordt
        hierbij NOOIT gewist, zodat eerdere onboardingresultaten bewaard blijven.

    .EXAMPLE
        New-SpoorWorkgroupClientPackage -Config $config -Destination 'D:\'

        Maakt 'D:\SpoorClient\' aan met alles wat nodig is om een doel-pc te onboarden.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $Config,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $Destination,

        [Parameter()]
        [switch]
        $Force
    )

    $pakketPad = Join-Path -Path $Destination -ChildPath 'SpoorClient'
    $registratiesPad = Join-Path -Path $pakketPad -ChildPath 'Registrations'
    $clientBronPad = Join-Path -Path $PSScriptRoot -ChildPath 'Client'

    if ((Test-Path -Path $pakketPad -PathType Container) -and -not $Force) {
        throw "Spoor: er bestaat al een clientpakket in '$pakketPad'. Gebruik -Force om het te overschrijven (Registrations\ wordt daarbij nooit gewist)."
    }

    if (-not $PSCmdlet.ShouldProcess($pakketPad, 'Workgroup-clientpakket aanmaken')) {
        return
    }

    Write-SpoorLog -Message "Clientpakket wordt aangemaakt in '$pakketPad'." -Level Info -Component 'Environment:Workgroup'

    New-Item -ItemType Directory -Path $pakketPad -Force | Out-Null
    New-Item -ItemType Directory -Path $registratiesPad -Force | Out-Null

    # Kopie van alle standalone client-scripts. Die draaien op de doel-pc en mogen de
    # Spoor-module niet nodig hebben: Spoor.psm1 laadt Environments/*/Client/ dan ook
    # bewust nooit in.
    Copy-Item -Path (Join-Path -Path $clientBronPad -ChildPath '*') -Destination $pakketPad -Recurse -Force

    $beheerCertificaat = Get-SpoorWorkgroupManagementCertificate
    $cerPad = Join-Path -Path $pakketPad -ChildPath 'management.cer'
    Export-Certificate -Cert $beheerCertificaat -FilePath $cerPad -Force | Out-Null

    $managementHostIP = $Config.ManagementHost.IPAddress
    $aangemaaktOp = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    $settingsPad = Join-Path -Path $pakketPad -ChildPath 'client-settings.psd1'
    @"
@{
    ManagementHostIP = '$managementHostIP'
    AccountName      = 'spoor-admin'
    Port             = 5986
    CreatedOn        = '$aangemaaktOp'
}
"@ | Set-Content -Path $settingsPad -Encoding utf8

    $leesmijPad = Join-Path -Path $pakketPad -ChildPath 'LEESMIJ.txt'
    @'
Spoor - installatie op de doel-pc
==================================

1. Steek deze USB-stick in de doel-pc en meld je aan met een account met lokale
   beheerdersrechten.

2. Open een PowerShell-venster ALS ADMINISTRATOR: rechtsklik op het Startmenu of op
   PowerShell en kies "Als administrator uitvoeren" (of "Run as administrator").

3. Voer het volgende commando uit (pas de stationsletter van de USB-stick aan indien
   nodig, bv. E:\ of F:\):

   powershell.exe -ExecutionPolicy Bypass -File E:\SpoorClient\Initialize-SpoorClient.ps1

   Windows Home staat de uitvoeringsbeleid standaard op "Restricted", waardoor geen
   enkel script start. -ExecutionPolicy Bypass geldt enkel voor DEZE ene uitvoering en
   wijzigt verder niets blijvend aan de pc.

4. Het script toont aan het einde een overzicht per stap (OK/Overgeslagen/Fout). Bij een
   fout stopt het script en legt het uit wat er mis ging. Los het probleem op en voer
   het commando uit stap 3 gewoon opnieuw uit: het script is veilig om meermaals te
   draaien.

   Wil je eerst enkel zien wat het script zou doen, zonder dat er iets wijzigt, voeg dan
   -WhatIf toe aan het commando.

5. Breng de USB-stick terug naar de beheer-pc. Het resultaat van deze pc staat in
   SpoorClient\Registrations\<COMPUTERNAAM>\.

Alles terugdraaien (het account, de firewallregel, de certificaten, de registerwijziging)
kan met:

   powershell.exe -ExecutionPolicy Bypass -File E:\SpoorClient\Uninstall-SpoorClient.ps1
'@ | Set-Content -Path $leesmijPad -Encoding utf8

    Write-SpoorLog -Message "Clientpakket aangemaakt in '$pakketPad'." -Level Info -Component 'Environment:Workgroup'
}
