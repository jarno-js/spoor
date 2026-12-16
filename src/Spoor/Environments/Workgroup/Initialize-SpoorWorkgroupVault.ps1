function Initialize-SpoorWorkgroupVault {
    <#
    .SYNOPSIS
        Maakt de beveiligde kluis voor de credentials van de doel-pc's klaar.

    .DESCRIPTION
        Controleert dat de modules SecretManagement (de algemene cmdlets, zoals Get-Secret) en
        SecretStore (de versleutelde opslag zelf) geïnstalleerd zijn, en registreert een
        SecretStore-kluis met de naam uit de configuratie als die nog niet bestaat. Een
        bestaande kluis wordt niet opnieuw geregistreerd.

        Daarna wordt afgedwongen dat SecretStore een wachtwoord vraagt. De eerste keer laat
        SecretStore je zelf een wachtwoord kiezen; later vraagt het dat één keer per sessie
        (en opnieuw na de ingestelde timeout).

    .PARAMETER Config
        De Spoor-configuratie (hashtable), bv. via Get-SpoorConfig.

    .EXAMPLE
        Initialize-SpoorWorkgroupVault -Config $config

        Registreert de kluis indien nodig en geeft de naam ervan terug.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $Config
    )

    $opslagModule = 'Microsoft.PowerShell.SecretStore'
    foreach ($module in @('Microsoft.PowerShell.SecretManagement', $opslagModule)) {
        if (-not (Get-Module -ListAvailable -Name $module)) {
            throw "Spoor: de module '$module' is niet geïnstalleerd. Installeer ze met: Install-Module $module -Scope CurrentUser"
        }
    }

    $kluisNaam = Get-SpoorWorkgroupVaultName -Config $Config
    $kluis = Get-SecretVault -Name $kluisNaam -ErrorAction SilentlyContinue

    if ($null -ne $kluis -and $kluis.ModuleName -ne $opslagModule) {
        # Niet stilzwijgend hergebruiken: van een ander type kluis weten we niet of en hoe
        # die de wachtwoorden beveiligt.
        throw "Spoor: er bestaat al een kluis '$kluisNaam', maar die gebruikt '$($kluis.ModuleName)' in plaats van '$opslagModule'. Kies een andere naam in Secrets.VaultName."
    }

    if ($null -eq $kluis -and $PSCmdlet.ShouldProcess($kluisNaam, 'SecretStore-kluis registreren')) {
        Register-SecretVault -Name $kluisNaam -ModuleName $opslagModule -Confirm:$false -ErrorAction Stop
        Write-SpoorLog -Message "Kluis '$kluisNaam' geregistreerd." -Level Info -Component 'Environment:Workgroup'
    }

    # WAAROM een wachtwoord op de kluis (Authentication = Password, Interaction = Prompt)?
    # SecretStore kan ook zonder wachtwoord werken (Authentication = None). De inhoud is dan
    # enkel nog beschermd door het Windows-account: iedereen die als deze gebruiker aangemeld
    # is, en elk programma (ook malware) dat onder dat account draait, zou dan meteen ALLE
    # adminwachtwoorden van de doel-pc's kunnen lezen. Eén gehackte beheer-pc is dan gelijk aan
    # alle pc's gehackt. Met een wachtwoord moet de kluis per sessie eerst ontgrendeld worden.
    #
    # De afweging: niemand kan een wachtwoord intypen bij een taak die 's nachts vanzelf
    # draait. Geplande scans (een mogelijke uitbreiding) zullen dus later een eigen oplossing
    # nodig hebben; dat is geen reden om de kluis nu al onbeveiligd te laten.
    #
    # Let op: SecretStore heeft per gebruiker één opslag en één instelling, gedeeld door alle
    # SecretStore-kluizen. Daarom enkel wijzigen als het nodig is, en dat ook melden.
    if ($PSCmdlet.ShouldProcess($opslagModule, 'Wachtwoord verplichten (Authentication = Password, Interaction = Prompt)')) {
        $instelling = Get-SecretStoreConfiguration -ErrorAction Stop
        if ("$($instelling.Authentication)" -ne 'Password' -or "$($instelling.Interaction)" -ne 'Prompt') {
            Write-SpoorLog -Message 'SecretStore vroeg nog geen wachtwoord. Spoor zet dat nu aan; dit geldt voor alle SecretStore-kluizen van deze gebruiker.' -Level Warning -Component 'Environment:Workgroup'
            Set-SecretStoreConfiguration -Authentication Password -Interaction Prompt -Confirm:$false -ErrorAction Stop
        }
    }

    return $kluisNaam
}
