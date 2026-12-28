# Omgevingen

Een omgeving bepaalt **hoe** Spoor verbinding maakt met de computers waarop het sporen
verzamelt (bv. een werkgroep zonder domein, of later een domeinomgeving met Kerberos).
De kern van Spoor (`src/Spoor/Public`, `src/Spoor/Private`) kent geen enkele specifieke
omgeving. In plaats daarvan is er een contract, afgesproken via naamgeving, waarmee de
kern functies van een omgeving kan opzoeken en aanroepen zonder die omgeving zelf te
kennen.

## Mapstructuur

```
src/Spoor/Environments/<Naam>/
├── Environment.psd1        # verplicht: beschrijft de omgeving
├── Get-Spoor<Naam>....ps1  # functies die de operaties van deze omgeving aanbieden
├── ...
└── Client/                 # optioneel: scripts die op de DOEL-pc draaien
    └── ...
```

- `<Naam>` is de naam van de omgeving, bv. `Workgroup`. Komt overeen met de waarde van
  `Environment` in `Spoor.config.psd1`.
- `Environment.psd1` is verplicht en heeft minstens de sleutels `Name`, `Description`
  en `Version`:

  ```powershell
  @{
      Name        = 'Workgroup'
      Description = 'Korte omschrijving van de omgeving.'
      Version     = '0.1.0'
  }
  ```

  `Test-SpoorConfig` controleert dat de in de configuratie gekozen omgeving een map is
  met een geldig `Environment.psd1` waarvan `Name` overeenkomt met de mapnaam.

- Een optionele submap `Client/` bevat scripts die **op de doel-pc** draaien (bv. de
  eenmalige onboarding). Die scripts horen niet bij de module: `Spoor.psm1` laadt enkel
  de `.ps1`-bestanden rechtstreeks in `Environments/<Naam>/` (niet-recursief), dus
  `Client/` wordt nooit door de module ingelezen. De scripts in `Client/` zijn ook
  standalone en mogen de Spoor-module niet nodig hebben, want de doel-pc's hebben de
  module niet geïnstalleerd.

## Naamgeving van functies

Elke operatie die een omgeving aanbiedt, krijgt een functie met de vaste naam:

```
<Werkwoord>-Spoor<Naam><Ding>
```

Bijvoorbeeld: de operatie `NewClientPackage` in de omgeving `Workgroup` wordt aangeboden
door de functie `New-SpoorWorkgroupClientPackage`.

De kern roept deze functies nooit rechtstreeks bij naam aan. In plaats daarvan gebruikt
ze `Get-SpoorEnvironmentCommand -Environment <Naam> -Operation <Operatie>`, die de
functienaam opbouwt volgens dit contract, controleert dat de functie bestaat en het
`CommandInfo`-object teruggeeft. Bestaat de functie niet, dan geeft dat een duidelijke
fout: de omgeving ondersteunt die operatie niet.

## Beschikbare operaties

| Operatie            | Betekenis                                                        | Sinds  |
|----------------------|-------------------------------------------------------------------|--------|
| `NewClientPackage`  | Maakt het installatiepakket voor de doel-pc's (bv. op een USB-stick) | Deel 2 |
| `InitializeVault`   | Maakt de beveiligde kluis voor de credentials klaar                  | Deel 3 |
| `Register`          | Registreert een doel-pc op de beheer-pc na de onboarding             | Deel 3 |
| `Unregister`        | Maakt de registratie van een doel-pc op de beheer-pc ongedaan        | Deel 3 |
| `NewSession`        | Maakt een (remote) sessie naar een geregistreerde doel-pc             | Deel 3 |
| `TestConnection`    | Controleert of een doel-pc bereikbaar en correct geconfigureerd is    | Deel 3 |
| `EnableLogging`     | Zet logging aan via lokaal beleid (auditpol, register, loggrootte)   | Deel 8 |
| `DisableLogging`    | Draait `EnableLogging` exact terug                                    | Deel 8 |
| `GetLoggingStatus`  | Leest enkel of de logging-instellingen van `EnableLogging` aanstaan   | Deel 8 |
| `GetCredentials`    | Haalt de credentials van meerdere doel-pc's in één keer uit de kluis  | Deel 9 |
| `EnableIsolation`   | Isoleert een pc van het netwerk (enkel de beheer-pc blijft erbij kunnen) | Deel 11 |
| `DisableIsolation`  | Draait `EnableIsolation` exact terug                                  | Deel 11 |
| `GetIsolationStatus`| Leest enkel of een pc geïsoleerd is (en sinds wanneer, door wie)      | Deel 11 |

De functies en hun parameters (`<Naam>` = naam van de omgeving). Elke functie krijgt
`-Config`, de hashtable van `Get-SpoorConfig`:

| Operatie          | Functie                         | Parameters naast `-Config`                                  | Geeft terug |
|-------------------|---------------------------------|-------------------------------------------------------------|-------------|
| `InitializeVault` | `Initialize-Spoor<Naam>Vault`   | geen                                                        | naam van de kluis |
| `Register`        | `Register-Spoor<Naam>Client`    | `-RegistrationPath`, `-ComputerName`, `-KeepCredentialFile` | per pc: ComputerName, Status, Message |
| `Unregister`      | `Unregister-Spoor<Naam>Client`  | `-ComputerName`                                             | niets |
| `NewSession`      | `New-Spoor<Naam>Session`        | `-ComputerName`, `-OpenTimeoutSeconds`, `-OperationTimeoutSeconds` | de PSSession-objecten |
| `TestConnection`  | `Test-Spoor<Naam>Connection`    | `-ComputerName`                                             | per pc: ComputerName, PortOpen, SessionOk, RemoteComputerName, Edition, PSVersion, IsAdmin, Status, Message |
| `EnableLogging`   | `Enable-Spoor<Naam>Logging`     | `-ComputerName`                                             | per pc: ComputerName, Items (per instelling: Voor, Na, Gewijzigd), Status, Message |
| `DisableLogging`  | `Disable-Spoor<Naam>Logging`    | `-ComputerName`                                             | per pc: ComputerName, Status, Message |
| `GetLoggingStatus`| `Get-Spoor<Naam>LoggingStatus`  | `-ComputerName`                                             | per pc: ComputerName, Items (per instelling: Desired, Current, IsOk), Status, Message |
| `GetCredentials`  | `Get-Spoor<Naam>Credential`     | `-ComputerName`                                             | per pc: ComputerName, Credential, Status, Message |
| `EnableIsolation` | `Enable-Spoor<Naam>Isolation`   | `-ComputerName`, `-Reason`                                  | per pc: ComputerName, Status, Message, RuleCount, SafetyNetConfirmed |
| `DisableIsolation`| `Disable-Spoor<Naam>Isolation`  | `-ComputerName`                                             | per pc: ComputerName, Status, Message |
| `GetIsolationStatus` | `Get-Spoor<Naam>IsolationStatus` | `-ComputerName`                                         | per pc: ComputerName, IsIsolated, IsolatedAtUtc, IsolatedBy, Reason, RuleCount, SafetyTaskPresent, Status, Message |

Bewust **geen** `-Local` bij de isolatie-operaties (in tegenstelling tot bv. `EnableLogging`): de
beheer-pc zou daarmee zichzelf van het netwerk afsluiten (ook van zichzelf, voor de
bevestigingsstap hieronder), en dat is sowieso nooit het doel — je isoleert een BESMETTE pc, niet
de beheer-pc. `Enable-Spoor<Naam>Isolation` test na de wijziging bovendien met een **nieuwe**
sessie of de doel-pc nog normaal bereikbaar is (zie de omgeving `Workgroup` voor de volledige
uitleg van dat veiligheidsnet); dat heeft an sich ook geen zin bij `-Local`.

### Code die op de doel-pc draait, buiten `Client/`

`EnableLogging`/`DisableLogging`/`GetLoggingStatus` voeren hun eigenlijke werk (auditpol,
register, wevtutil) uit OP DE DOEL-PC: via de sessie, of lokaal met `-Local` (zie de generieke
`Enable-SpoorLogging` e.a. in `Public/`). Die code moet dus **ook** Windows PowerShell
5.1-compatibel en standalone zijn, net als `Collect.ps1` van een collector — maar in
tegenstelling tot een collector hoort ze niet bij een vaste, door de kern ontdekte map. Een
omgeving die zulke code nodig heeft, zet ze in een submap `Remote/` (naast `Client/`):
`Spoor.psm1` laadt `Environments/<Naam>/*.ps1` met `-Depth 1`, dus een bestand in `Remote/`
(of `Client/`) wordt NOOIT automatisch door de module ingelezen. De gewone functie in
`Environments/<Naam>/` (die wél door de module geladen wordt en dus `$PSScriptRoot` mag
gebruiken) leest zo'n bestand zelf in en zet de tekst om naar een scriptblock, net zoals
`Get-SpoorCollector` dat met `Collect.ps1` doet — zie
`Environments/Workgroup/Remote/SpoorWorkgroupLoggingAction.ps1`.

## Waar registraties bewaard worden

Een omgeving bewaart per geregistreerde pc de niet-geheime gegevens in
`<Output.Path>\Clients\<COMPUTERNAAM>.json`. Geheimen (wachtwoorden) komen NOOIT in dat
bestand: die horen in de kluis (`Secrets.VaultName` in de configuratie, standaard `Spoor`)
onder de naam `Spoor-<COMPUTERNAAM>`.

Een nieuwe operatie toevoegen gebeurt in twee stappen: een sleutel toevoegen aan de
mapping-hashtable in `Get-SpoorEnvironmentCommand`, en de bijbehorende functie
`<Werkwoord>-Spoor<Naam><Ding>` schrijven in elke omgeving die de operatie ondersteunt.
