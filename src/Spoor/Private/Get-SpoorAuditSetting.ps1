function Get-SpoorAuditSetting {
    <#
    .SYNOPSIS
        Bepaalt de gewenste audit-/loginstellingen: Logging.Audit uit de configuratie, aangevuld
        met de standaardwaarden.

    .DESCRIPTION
        Gedeeld tussen de Workgroup-omgeving (Enable/Disable/Get-SpoorWorkgroupLogging(Status),
        die dit naar de doel-pc doorsturen) en de generieke Enable/Disable/Get-SpoorLogging
        (-Local, die het lokaal gebruiken): één plaats voor de standaardwaarden, zodat ze nooit
        uit elkaar kunnen lopen.

        De GUID's van de auditpol-subcategorieën zijn TAALONAFHANKELIJK (de namen zijn vertaald
        op een niet-Engelse Windows, bv. "Aanmelden" in het Nederlands; de GUID's nooit) en
        geverifieerd met `auditpol /list /subcategory:* /v` op een Nederlandstalige Windows 11.

    .PARAMETER Config
        De Spoor-configuratie (hashtable), bv. via Get-SpoorConfig.

    .EXAMPLE
        Get-SpoorAuditSetting -Config $config
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $Config
    )

    $instellingen = @{
        # Succes- en faalpogingen; enkel Process Creation is Success-only (zie DESCRIPTION
        # hieronder bij elk veld waarom net deze zes).
        Subcategories                       = @(
            # Aan-/afmelden: wie, wanneer, vanwaar (ook mislukte pogingen: brute force)
            @{ Guid = '{0CCE9215-69AE-11D9-BED3-505054503030}'; Name = 'Logon'; Success = $true; Failure = $true }
            # Een nieuw of gewijzigd lokaal account: zie ook R2 (NewSinceBaseline)
            @{ Guid = '{0CCE9235-69AE-11D9-BED3-505054503030}'; Name = 'User Account Management'; Success = $true; Failure = $true }
            # Toegevoegd aan een lokale groep (bv. Administrators): idem
            @{ Guid = '{0CCE9237-69AE-11D9-BED3-505054503030}'; Name = 'Security Group Management'; Success = $true; Failure = $true }
            # Elk gestart proces (4688); enkel Success heeft hier zin, een MISLUKTE
            # procesaanmaak bestaat niet als apart auditeerbaar gebeuren in deze subcategorie
            @{ Guid = '{0CCE922B-69AE-11D9-BED3-505054503030}'; Name = 'Process Creation'; Success = $true; Failure = $false }
            # Geplande taken aanmaken/wijzigen (4698): een klassieke manier om te blijven
            @{ Guid = '{0CCE9227-69AE-11D9-BED3-505054503030}'; Name = 'Other Object Access Events'; Success = $true; Failure = $true }
            # Nieuwe dienst geïnstalleerd (7045 komt via het System-log, maar deze subcategorie
            # dekt de verwante Security-gebeurtenissen van dienstenbeheer)
            @{ Guid = '{0CCE9211-69AE-11D9-BED3-505054503030}'; Name = 'Security System Extension'; Success = $true; Failure = $true }
        )
        # Zet de volledige opdrachtregel in gebeurtenis 4688: zonder dit veld toont 4688 enkel
        # DAT er een proces startte, niet waarmee (bv. een verborgen -EncodedCommand)
        IncludeCommandLineInProcessCreation = $true
        # Elk uitgevoerd PowerShell-scriptblok loggen (4104), ook verborgen/verdoken code
        EnableScriptBlockLogging             = $true
        # Standaard staat het Security-logboek op 20 MB: bij actieve audit (vooral 4688) is dat
        # binnen uren vol, en overschrijft Windows dan de oudste (en net interessantste) events
        SecurityLogMaxSizeMB                 = 256
    }

    if ($Config.Contains('Logging') -and $Config.Logging.Contains('Audit') -and $null -ne $Config.Logging.Audit) {
        $aangepast = $Config.Logging.Audit
        foreach ($sleutel in @('Subcategories', 'IncludeCommandLineInProcessCreation', 'EnableScriptBlockLogging', 'SecurityLogMaxSizeMB')) {
            if ($aangepast.Contains($sleutel)) {
                $instellingen[$sleutel] = $aangepast[$sleutel]
            }
        }
    }

    return $instellingen
}
