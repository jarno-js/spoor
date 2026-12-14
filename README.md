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
- **Collectors** (`src/Spoor/Collectors/`): één bestand per collector.
- **Regels** (`src/Spoor/Rules/`): één bestand per detectieregel.

## Vereisten

- PowerShell 7.2 of hoger
- Pester 5 of hoger
- PSScriptAnalyzer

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

## Tests draaien

```powershell
pwsh -NoProfile -File .\scripts\Invoke-SpoorTests.ps1
```

Dit draait PSScriptAnalyzer op `src/` en daarna alle Pester-tests in `tests/`, en geeft
een samenvatting. Het script sluit af met exitcode 1 zodra er iets faalt. De scripts in
`Environments/Workgroup/Client/` worden daarnaast ook nog apart gecontroleerd op
compatibiliteit met Windows PowerShell 5.1 Desktop (`PSScriptAnalyzerSettings.Client.psd1`),
omdat die standalone op de doel-pc draaien, los van de PowerShell 7.2 van de module zelf.

## Status

Deel 1 – fundament: klaar.
Deel 2 – omgevingscontract + client-installatie: klaar.
