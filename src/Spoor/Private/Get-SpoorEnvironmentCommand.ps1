function Get-SpoorEnvironmentCommand {
    <#
    .SYNOPSIS
        Zoekt de functie op die een omgeving voor een bepaalde operatie aanbiedt.

    .DESCRIPTION
        De kern van Spoor mag geen specifieke omgeving kennen. Het contract daarvoor is
        een vaste naamgeving: elke omgeving <Naam> levert functies met de naam
        <Werkwoord>-Spoor<Naam><Ding>, bv. New-SpoorWorkgroupClientPackage voor de
        operatie 'NewClientPackage' in de omgeving 'Workgroup' (zie Environments/README.md).

        Deze functie zet de opgegeven operatie om naar de verwachte functienaam via een
        mapping-hashtable, zodat een later deel enkel een nieuwe sleutel moet toevoegen
        om een operatie te laten ondersteunen.
        Ze controleert met Get-Command of de functie effectief bestaat en geeft het
        CommandInfo-object terug, zodat de aanroeper de operatie rechtstreeks kan
        uitvoeren zonder zelf de functienaam te moeten kennen of samen te stellen.

    .PARAMETER Environment
        De naam van de omgeving. Komt overeen met een mapnaam onder src/Spoor/Environments/,
        bv. 'Workgroup'.

    .PARAMETER Operation
        De naam van de operatie, bv. 'NewClientPackage'.

    .EXAMPLE
        Get-SpoorEnvironmentCommand -Environment 'Workgroup' -Operation 'NewClientPackage'

        Geeft het CommandInfo-object van New-SpoorWorkgroupClientPackage terug.
    #>
    [CmdletBinding()]
    [OutputType([System.Management.Automation.CommandInfo])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $Environment,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $Operation
    )

    # Mapping van operatie naar werkwoord + "ding". Een nieuwe operatie toevoegen is
    # enkel een nieuwe sleutel hier, plus de bijhorende functie in elke omgeving.
    $operatieMapping = @{
        NewClientPackage = @{ Werkwoord = 'New'; Ding = 'ClientPackage' }
        InitializeVault  = @{ Werkwoord = 'Initialize'; Ding = 'Vault' }
        Register         = @{ Werkwoord = 'Register'; Ding = 'Client' }
        Unregister       = @{ Werkwoord = 'Unregister'; Ding = 'Client' }
        NewSession       = @{ Werkwoord = 'New'; Ding = 'Session' }
        TestConnection   = @{ Werkwoord = 'Test'; Ding = 'Connection' }
        EnableLogging    = @{ Werkwoord = 'Enable'; Ding = 'Logging' }
        DisableLogging   = @{ Werkwoord = 'Disable'; Ding = 'Logging' }
        GetLoggingStatus = @{ Werkwoord = 'Get'; Ding = 'LoggingStatus' }
        GetCredentials   = @{ Werkwoord = 'Get'; Ding = 'Credential' }
        EnableIsolation  = @{ Werkwoord = 'Enable'; Ding = 'Isolation' }
        DisableIsolation = @{ Werkwoord = 'Disable'; Ding = 'Isolation' }
        GetIsolationStatus = @{ Werkwoord = 'Get'; Ding = 'IsolationStatus' }
        GetVaultName       = @{ Werkwoord = 'Get'; Ding = 'VaultName' }
        GetManagementCertificate = @{ Werkwoord = 'Get'; Ding = 'ManagementCertificate' }
        # Deel 13 (GUI): de Netwerk-tab toont de geregistreerde IP-adressen/poort van een pc
        # (alleen-lezen). Zonder deze operatie zou de GUI Get-SpoorWorkgroupClientRegistration
        # rechtstreeks moeten kennen, en dus net als de rest van de kern NIET mogen weten welke
        # omgeving actief is.
        GetClientRegistration = @{ Werkwoord = 'Get'; Ding = 'ClientRegistration' }
    }

    if (-not $operatieMapping.Contains($Operation)) {
        throw "Spoor: de operatie '$Operation' is onbekend. Beschikbare operaties: $($operatieMapping.Keys -join ', ')."
    }

    $functieNaam = '{0}-Spoor{1}{2}' -f $operatieMapping[$Operation].Werkwoord, $Environment, $operatieMapping[$Operation].Ding

    $command = Get-Command -Name $functieNaam -CommandType Function -ErrorAction SilentlyContinue
    if ($null -eq $command) {
        throw "Spoor: de omgeving '$Environment' ondersteunt de operatie '$Operation' niet (functie '$functieNaam' ontbreekt)."
    }

    return $command
}
