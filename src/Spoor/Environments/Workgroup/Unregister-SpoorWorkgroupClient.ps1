function Unregister-SpoorWorkgroupClient {
    <#
    .SYNOPSIS
        Maakt de registratie van een doel-pc op de beheer-pc ongedaan.

    .DESCRIPTION
        Verwijdert de credential uit de kluis, het certificaat uit Cert:\LocalMachine\Root en
        '<Output.Path>\Clients\<PC>.json'. Op de doel-pc zelf wijzigt er niets: daar moet
        Uninstall-SpoorClient.ps1 nog uitgevoerd worden.

        Wat al verdwenen is, wordt overgeslagen. Je kan deze functie dus gerust opnieuw
        uitvoeren als ze de eerste keer halverwege faalde.

    .PARAMETER Config
        De Spoor-configuratie (hashtable), bv. via Get-SpoorConfig.

    .PARAMETER ComputerName
        De naam van de doel-pc.

    .EXAMPLE
        Unregister-SpoorWorkgroupClient -Config $config -ComputerName 'PC-01'

        Verwijdert na bevestiging alle gegevens van PC-01 van de beheer-pc.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $Config,

        [Parameter(Mandatory)]
        [ValidatePattern('^[A-Za-z0-9-]{1,15}$')]
        [string]
        $ComputerName
    )

    $component = 'Environment:Workgroup'

    if (-not $PSCmdlet.ShouldProcess($ComputerName, 'Credential, vertrouwd certificaat en registratie verwijderen')) {
        return
    }
    if (-not (Test-SpoorAdministrator)) {
        throw 'Spoor: een registratie verwijderen vereist adminrechten, omdat het certificaat in Cert:\LocalMachine\Root staat. Start PowerShell 7 als administrator.'
    }

    $kluisNaam = Get-SpoorWorkgroupVaultName -Config $Config
    $registratie = Get-SpoorWorkgroupClientRegistration -Config $Config -ComputerName $ComputerName
    $heeftSecret = Test-SpoorWorkgroupSecret -VaultName $kluisNaam -ComputerName $ComputerName

    if ($null -eq $registratie -and -not $heeftSecret) {
        throw "Spoor: $ComputerName is niet geregistreerd, er is niets om te verwijderen."
    }

    if ($heeftSecret) {
        Remove-Secret -Name "Spoor-$ComputerName" -Vault $kluisNaam -Confirm:$false -ErrorAction Stop
        Write-SpoorLog -Message "Credential van $ComputerName verwijderd uit de kluis '$kluisNaam'." -Level Info -ComputerName $ComputerName -Component $component
    }

    if ($null -eq $registratie) {
        Write-SpoorLog -Message "Er is geen registratiebestand voor $ComputerName, dus de thumbprint is onbekend. Controleer zelf of er in Cert:\LocalMachine\Root nog een certificaat 'CN=$ComputerName' staat." -Level Warning -ComputerName $ComputerName -Component $component
    } else {
        # Strikt controleren voor het pad samengesteld wordt: met een lege thumbprint zou het
        # pad naar de HELE map met vertrouwde basiscertificaten wijzen.
        $thumbprint = [string]$registratie.Thumbprint
        if ($thumbprint -notmatch '^[0-9A-Fa-f]{40}$') {
            throw "Spoor: het registratiebestand van $ComputerName bevat geen geldige thumbprint. Het certificaat is niet verwijderd."
        }

        $vertrouwdPad = "Cert:\LocalMachine\Root\$thumbprint"
        if (Test-Path -LiteralPath $vertrouwdPad) {
            Remove-Item -LiteralPath $vertrouwdPad -Confirm:$false -ErrorAction Stop
            Write-SpoorLog -Message "Certificaat van $ComputerName ($thumbprint) verwijderd uit Cert:\LocalMachine\Root." -Level Info -ComputerName $ComputerName -Component $component
        }

        # Als laatste: dit bestand bevat de thumbprint. Faalt er hierboven iets, dan blijft ze
        # bewaard en kan je het gewoon opnieuw proberen.
        Remove-Item -LiteralPath (Get-SpoorWorkgroupClientPath -Config $Config -ComputerName $ComputerName) -Confirm:$false -ErrorAction Stop
    }

    Write-SpoorLog -Message "$ComputerName is niet langer geregistreerd. Voer op de doel-pc zelf nog Uninstall-SpoorClient.ps1 uit om het account, de listener en de firewallregel te verwijderen." -Level Info -ComputerName $ComputerName -Component $component
}
