# Spoor

Spoor is een incident response-toolkit in PowerShell voor Windows 11 Home/Pro-pc's in
een werkgroep (geen domein). Vanaf één beheer-pc verzamelt Spoor sporen op de computers
in het netwerk, beveiligt het bewijs met hashes, analyseert het met detectieregels en
stelt het resultaat samen in een rapport.

Het project is strikt modulair opgebouwd:

- **Kern** (`src/Spoor/Public`, `src/Spoor/Private`): configuratie laden, verzamelen,
  bewijspakket, analyse en rapport. De kern kent geen specifieke collector, regel of omgeving.
- **Omgevingen** (`src/Spoor/Environments/`): hoe er verbonden wordt met de computers. Zie
  `src/Spoor/Environments/README.md` voor het contract waaraan een omgeving moet voldoen.
  De omgeving `Workgroup` (pc's zonder domein) bevat ook een submap `Client/` met
  standalone scripts voor de eenmalige onboarding van een doel-pc (zie hieronder).
- **Collectors** (`src/Spoor/Collectors/`): één map per collector, automatisch ontdekt. Zie
  [Collectors/README.md](src/Spoor/Collectors/README.md) om er zelf een toe te voegen.
- **Regels** (`src/Spoor/Rules/`): één bestand per detectieregel.

## Vereisten

- PowerShell 7.2 of hoger
- Pester 5 of hoger
- PSScriptAnalyzer
- `Microsoft.PowerShell.SecretManagement` en `Microsoft.PowerShell.SecretStore` (kluis voor de
  credentials): `Install-Module Microsoft.PowerShell.SecretManagement, Microsoft.PowerShell.SecretStore -Scope CurrentUser`

## Configuratie

Kopieer de voorbeeldconfiguratie en pas ze aan naar je eigen omgeving:

```powershell
Copy-Item .\config\Spoor.config.example.psd1 .\config\Spoor.config.psd1
```

`config/Spoor.config.psd1` wordt niet mee opgenomen in Git (zie `.gitignore`), enkel
het voorbeeld.

## De module importeren

```powershell
Import-Module .\src\Spoor\Spoor.psd1

$config = Get-SpoorConfig -Path .\config\Spoor.config.psd1
```

## Het clientpakket maken (Workgroup)

Op de beheer-pc maakt onderstaande functie een installatiepakket voor een doel-pc
(bv. op een USB-stick). Dat pakket bevat alles wat nodig is om de doel-pc eenmalig te
onboarden: een apart lokaal admin-account, PowerShell Remoting enkel via HTTPS met een
self-signed certificaat, en een firewallregel die enkel de beheer-pc toelaat.

```powershell
Import-Module .\src\Spoor\Spoor.psd1
New-SpoorClientPackage -Destination 'D:\'
```

Dit maakt `D:\SpoorClient\` aan. Zie `D:\SpoorClient\LEESMIJ.txt` voor de instructies om
op de doel-pc uit te voeren (`Initialize-SpoorClient.ps1`, en om alles terug te draaien:
`Uninstall-SpoorClient.ps1`). Die scripts draaien standalone op de doel-pc in Windows
PowerShell 5.1 en hebben de Spoor-module niet nodig.

## Registreren en verbinden (Workgroup)

Nadat `Initialize-SpoorClient.ps1` op de doel-pc uitgevoerd is, registreer je die pc op de
beheer-pc. Voorwaarden:

- PowerShell 7 **als administrator** (het certificaat komt in `Cert:\LocalMachine\Root`);
- dezelfde pc en hetzelfde Windows-account waarmee `New-SpoorClientPackage` uitgevoerd
  werd: enkel daar zit de private sleutel om de credentials te ontsleutelen;
- de doel-pc staat bij `Computers` in de configuratie.

```powershell
Import-Module .\src\Spoor\Spoor.psd1
$env:SPOOR_CONFIG = (Resolve-Path .\config\Spoor.config.psd1).Path

# Registreren vanaf de USB-stick; test daarna automatisch de verbinding
Register-SpoorClient -RegistrationPath 'E:\SpoorClient\Registrations'

# De verbinding later opnieuw testen (alle pc's, of enkel de opgegeven pc's)
Test-SpoorConnection
Test-SpoorConnection -ComputerName 'PC-01'

# Zelf in een sessie werken
$sessie = New-SpoorSession -ComputerName 'PC-01'
Enter-PSSession -Session $sessie    # verlaten met: exit
Remove-PSSession -Session $sessie

# De registratie op de beheer-pc verwijderen (vraagt bevestiging)
Unregister-SpoorClient -ComputerName 'PC-01'
```

De eerste keer laat SecretStore je een wachtwoord voor de kluis kiezen. Dat wachtwoord kan
niet hersteld worden: ben je het kwijt, dan moet je de pc's opnieuw registreren (met
`Initialize-SpoorClient.ps1 -ResetPassword`).

| Wat | Waar |
|-----|------|
| Wachtwoord van `spoor-admin` | kluis `Spoor` (instelbaar met `Secrets.VaultName`), als `Spoor-<PC>` |
| Certificaat van de doel-pc | `Cert:\LocalMachine\Root` op de beheer-pc |
| Poort, IP-adressen, thumbprint | `<Output.Path>\Clients\<PC>.json` (geen geheimen) |

Verbindingen lopen altijd via HTTPS met een volledige certificaatcontrole. Spoor gebruikt
nooit `-SkipCACheck` of `-SkipCNCheck`: daarmee zou een aanvaller zich als een doel-pc
kunnen voordoen.

## Sporen verzamelen

```powershell
# Alle pc's uit de configuratie, met alle ingeschakelde collectors
Invoke-SpoorCollection

# Eén pc, of enkel bepaalde collectors
Invoke-SpoorCollection -ComputerName 'PC-01'
Invoke-SpoorCollection -ComputerName 'PC-01' -Collector 'Processes'

# Op deze pc zelf, zonder remoting (PowerShell 7 als administrator)
$run = Invoke-SpoorCollection -Local
Get-ChildItem $run.Path -Recurse
```

De doel-pc's moeten eerst geregistreerd zijn (zie hierboven). De resultaten:

```
<Output.Path>\Collections\<datum-tijd>_<run>\
└── PC-01\
    ├── C1-Processes.json   # per collector: wie, waar, wanneer, status en de gegevens (Data)
    ├── C6-System.json
    └── collection.json     # overzicht van deze pc, met de klokafwijking
```

Spoor verzamelt het meest vluchtige spoor eerst. Een pc die niet bereikbaar is of een
collector die faalt, houdt de rest niet tegen. Welke collectors draaien en met welke opties,
staat in de configuratie (`Collectors.Enabled` en `Collectors.Options`). Alle beschikbare
collectors staan in [Collectors/README.md](src/Spoor/Collectors/README.md).

**Let op:** command lines kunnen wachtwoorden bevatten. Behandel `Collections\` als vertrouwelijk.

Lukt het openen van een sessie te traag of duurt een collector te lang, pas dan `Connection`
(`OpenTimeoutSeconds`, `OperationTimeoutSeconds`) aan in de configuratie.

## Bewijs verzegelen en controleren

`Invoke-SpoorCollection` maakt na het verzamelen automatisch een rapport en verzegelt daarna
de run. Met `-NoPackage` gebeurt dat niet; het kan later nog met de hand:

```powershell
$run = Invoke-SpoorCollection -NoPackage
New-SpoorReport -Path $run.Path             # eerst het rapport...
New-SpoorEvidencePackage -Path $run.Path    # ...dan verzegelen, zodat het rapport mee beschermd is
```

| Bestand | Inhoud |
|---------|--------|
| `report.html` | eenvoudig rapport, zonder JavaScript of externe bestanden |
| `manifest.json` | wie, waar, wanneer, en de SHA-256 van elk bestand |
| `manifest.sha256` | de hash van `manifest.json` |
| `custody.jsonl` | de bewijsketen: wie verzegelde of controleerde wanneer (groeit, dus niet in het manifest) |
| `<run>.zip` en `<run>.zip.sha256` | naast de run-map: alles in één bestand, met zijn hash |

**Noteer de getoonde hash van het manifest apart**, bv. in het incidentverslag of een e-mail.
Wie de hele map kan aanpassen, kan ook het manifest opnieuw maken. Enkel een hash die ergens
anders staat, verraadt dat.

```powershell
Test-SpoorEvidencePackage -Path $run.Path -ExpectedManifestSha256 '<genoteerde hash>'
Test-SpoorEvidencePackage -Path '.\20261216-104800_596f5d1d.zip'    # werkt ook op de zip
```

Het resultaat toont `IsIntact` en de lijsten `Modified`, `Missing` en `Unexpected`. Dat de
bestanden alleen-lezen zijn, voorkomt enkel vergissingen; de hashes zijn het echte bewijs.

## Tests draaien

```powershell
pwsh -NoProfile -File .\scripts\Invoke-SpoorTests.ps1

# Ook de integratietests: voeren de collectors echt uit op deze pc (enkele minuten)
pwsh -NoProfile -File .\scripts\Invoke-SpoorTests.ps1 -IncludeIntegration
```

Dit draait PSScriptAnalyzer op `src/` en daarna alle Pester-tests in `tests/`, en geeft
een samenvatting. Het script sluit af met exitcode 1 zodra er iets faalt. De scripts in
`Environments/Workgroup/Client/` en de collectors worden daarnaast ook nog apart gecontroleerd op
compatibiliteit met Windows PowerShell 5.1 Desktop (`PSScriptAnalyzerSettings.Client.psd1`),
omdat die standalone op de doel-pc draaien, los van de PowerShell 7.2 van de module zelf.

## Status

Deel 1 – fundament: klaar.
Deel 2 – omgevingscontract + client-installatie: klaar.
Deel 3 – registratie + verbinding: klaar (branch deel-3, nog te testen op VM's).
Deel 4 – collector-systeem + C1, C6: klaar (branch deel-4).
Deel 5 – bewijspakket + eenvoudig rapport: klaar (branch deel-5).
