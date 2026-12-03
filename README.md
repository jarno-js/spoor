# Spoor

Spoor is een incident response-toolkit in PowerShell voor Windows 11 Home/Pro-pc's in
een werkgroep (geen domein). Vanaf één beheer-pc verzamelt Spoor sporen op de computers
in het netwerk, beveiligt het bewijs met hashes, analyseert het met detectieregels en
stelt het resultaat samen in een rapport.

Het project is strikt modulair opgebouwd:

- **Kern** (`src/Spoor/Public`, `src/Spoor/Private`): configuratie laden, verzamelen,
  bewijspakket, analyse en rapport. De kern kent geen specifieke collector, regel of omgeving.
- **Omgevingen** (`src/Spoor/Environments/`): hoe er verbonden wordt met de computers.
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

## Tests draaien

```powershell
pwsh -NoProfile -File .\scripts\Invoke-SpoorTests.ps1
```

Dit draait PSScriptAnalyzer op `src/` en daarna alle Pester-tests in `tests/`, en geeft
een samenvatting. Het script sluit af met exitcode 1 zodra er iets faalt.

## Status

Deel 1 – fundament: klaar.
