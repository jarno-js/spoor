# Collectors

Een collector verzamelt één soort sporen op een doel-pc (bv. de draaiende processen).
Collectors zijn losse bouwstenen: de kern van Spoor kent er geen enkele bij naam en laadt
automatisch wat er in deze map staat.

**Een collector toevoegen = één map toevoegen.** In de kern moet niets aangepast worden.
Zet de naam daarna bij `Collectors.Enabled` in de configuratie.

## Mapstructuur

```
src/Spoor/Collectors/<Naam>/
├── Collector.psd1   # verplicht: de metadata
└── Collect.ps1      # verplicht: het script dat op de doel-pc draait
```

## Collector.psd1

```powershell
@{
    Id             = 'C1'
    Name           = 'Processes'
    DisplayName    = 'Processen'
    Description    = 'Korte omschrijving van wat er verzameld wordt.'
    Order          = 10
    RequiresAdmin  = $true
    Version        = '1.0.0'
    DefaultOptions = @{ IncludeHashes = $true }
    ReportProperties = @('ProcessId', 'Name')
    ReportMaxRows  = 50
}
```

| Veld | Betekenis |
|------|-----------|
| `Id` | Uniek, `C` gevolgd door een getal. Komt in de bestandsnaam van het resultaat. |
| `Name` | Exact de mapnaam. Deze naam gebruik je in de configuratie. |
| `DisplayName`, `Description` | Leesbare naam en uitleg. |
| `Order` | Geheel getal: de plaats in de volgorde van verzamelen (zie hieronder). |
| `RequiresAdmin` | `$true` als de gegevens zonder adminrechten onvolledig zijn. |
| `Version` | Versie van de collector. |
| `DefaultOptions` | Optioneel. ALLE opties die de collector kent, met hun standaardwaarde. |
| `ReportProperties` | Optioneel. Welke eigenschappen het rapport als kolommen toont, in deze volgorde. Standaard de eerste 8. |
| `ReportMaxRows` | Optioneel. Hoeveel rijen het rapport maximaal toont. Standaard 50. Het JSON-bestand bevat altijd alles. |
| `RequiredTools` | Optioneel. Externe programma's waar de collector niet zonder kan. Ontbreekt er een, dan krijgt de collector de status `Overgeslagen`. |
| `OptionalTools` | Optioneel. Externe programma's die de collector gebruikt als ze er zijn. |
| `SkipToolsWhen` | Optioneel. `@{ Optie = waarde }`: heeft een optie deze waarde, dan zijn de tools niet nodig en worden ze niet gekopieerd. |
| `BaselineKeyProperty` | Optioneel. De eigenschap die een item uniek en stabiel benoemt. Enkel collectors met dit veld worden met een baseline vergeleken. |
| `BaselineCompareProperties` | Optioneel. Welke eigenschappen een wijziging betekenen. |
| `BaselineSourceProperty` | Optioneel. De eigenschap die zegt met welke methode een item verzameld is. Verschilt die tussen de baseline en nu, dan wordt er niet vergeleken. |
| `TimelineProperties` | Optioneel. Welke eigenschappen een tijdstip bevatten, voor de tijdlijn (zie hieronder). |

Een collector met een fout in zijn metadata of script wordt met een waarschuwing
overgeslagen; de andere blijven werken.

### Order: eerst wat het snelst verdwijnt

De volgorde volgt de *order of volatility* uit RFC 3227 (richtlijnen voor het verzamelen van
digitaal bewijs): hoe vluchtiger een spoor, hoe lager het getal, en dus hoe vroeger
verzameld. Een proces kan elke seconde stoppen en is dan voorgoed weg uit het geheugen; de
Windows-versie is er morgen nog. Zou je met het trage, stabiele deel beginnen, dan kan
vluchtig bewijs ondertussen verdwijnen, en ook het verzamelen zelf start processen.

| Order | Soort sporen |
|-------|--------------|
| 1-29  | Heel vluchtig: processen, netwerkverbindingen |
| 30-59 | Vluchtig: aangemelde gebruikers, sessies |
| 60-89 | Stabieler: autostart, geplande taken, logboeken |
| 90+   | Weinig vluchtig: systeemgegevens |

### Opties

Opties in de configuratie (`Collectors.Options.<Naam>`) overschrijven per sleutel de
`DefaultOptions`. Een optie die niet in `DefaultOptions` staat, is een fout in de
configuratie: zo valt een tikfout op in plaats van stilzwijgend genegeerd te worden.

### Externe tools

Vraagt een collector een tool, dan zoekt Spoor die in `Tools.Path` (zie `Install-SpoorTool`) en
controleert de handtekening van Microsoft. Op een doel-pc komt de tool in een tijdelijke map
`%TEMP%\Spoor-<RunId>`, die daarna altijd weer verwijderd wordt. De collector vindt het pad in
`$Options.ToolPaths['tool.exe']` (leeg als de tool er niet is). Zet eventuele tijdelijke
uitvoer in dezelfde map. In het resultaat staat bij `ToolsUsed` de naam, hash en versie.

Een bestand kopiëren is een kleine wijziging aan het bewijs. Vraag dus enkel een tool als ze
echt iets toevoegt.

#### Een optioneel hulpprogramma verplicht maken (deel 12)

`Test-SpoorPrerequisite` controleert vóór het verzamelen of externe hulpprogramma's bruikbaar
zijn. Omdat de kern geen enkele collector bij naam kent, gebeurt dat via een afspraak in plaats
van een naam te noemen: heeft de EFFECTIEVE optie `Mode` (na `Collectors.Options.<Naam>`, zie
hierboven) de waarde `'Autoruns'`, dan behandelt `Test-SpoorPrerequisite` alle `RequiredTools`
én `OptionalTools` van die collector als verplicht (Status `Fout` als ze ontbreken of een
ongeldige handtekening hebben). Zonder die waarde wordt er niets over gemeld: `OptionalTools`
blijft dan gewoon optioneel, precies zoals `SkipToolsWhen` hierboven al aangeeft. Vandaag is
`Autostarts` de enige collector die dit gebruikt (zie `Collect.ps1` daar); een latere collector
kan dezelfde afspraak hergebruiken zonder dat `Test-SpoorPrerequisite` ervoor aangepast moet
worden.

### Vergelijken met een baseline

- Kies een sleutel die na een herstart dezelfde blijft (dus geen proces-id).
- Neem in `BaselineCompareProperties` geen tijdstippen op die vanzelf veranderen, zoals de
  laatste aanmelding: dan is alles altijd "gewijzigd" en valt het echte verschil niet meer op.
- Voor sporen die voortdurend veranderen (processen) heeft een baseline geen zin.

### Tijdlijn (deel 12)

`TimelineProperties` zegt welke eigenschappen van een item een tijdstip bevatten, zodat
`Get-SpoorTimeline` daar een tijdlijnregel van kan maken (zie `New-SpoorReport`):

```powershell
TimelineProperties = @(
    @{ Property = 'CreationDate'; Label = 'Proces gestart'; SummaryProperty = 'Name' }
)
```

| Veld | Betekenis |
|------|-----------|
| `Property` | De eigenschap met het tijdstip (ISO 8601, UTC, zoals altijd — zie hierboven). |
| `Label` | Korte, leesbare naam voor dit soort tijdlijnregel. |
| `SummaryProperty` | Optioneel. De eigenschap die als korte omschrijving in de tijdlijn komt. |

Eén collector mag meerdere tijdlijnregels per item opleveren (bv. "aangemaakt" én "laatst
gebruikt") door meerdere elementen op te geven. Een item zonder waarde voor `Property` levert
gewoon geen tijdlijnregel op (bv. een autostart waarvan `LastModified` niet gekend is).

`Get-SpoorTimeline` corrigeert elk tijdstip met de klokafwijking van die pc (zie
`Get-SpoorClockOffset`) en toont zowel de gecorrigeerde als de oorspronkelijke tijd: zo zijn de
tijdlijnen van meerdere pc's onderling vergelijkbaar, ook al loopt de klok van de ene pc een paar
minuten voor of achter op die van de andere.

## Collect.ps1

```powershell
[CmdletBinding()]
param([hashtable]$Options)
```

Spoor stuurt de tekst van dit script als scriptblock naar de doel-pc. Daarom deze regels:

- **Windows PowerShell 5.1.** Op de doel-pc staat geen PowerShell 7. Dus geen `??`, `?.`,
  ternary (`a ? b : c`), `ForEach-Object -Parallel`, `ConvertFrom-Json -AsHashtable`, enz.
- **Standalone.** Geen functies van Spoor, geen `$PSScriptRoot` (het bestand staat niet op
  de doel-pc) en geen modules die niet standaard op Windows 11 staan.
- **Enkel lezen.** Een collector wijzigt NOOIT iets op de doel-pc: bewijs mag niet aangetast
  worden. (Een bestand lezen om het te hashen kan, afhankelijk van de instellingen van
  Windows, wel zijn "laatst geopend"-tijd bijwerken. Vertrouw daar dus niet blind op.)
- **Enkel objecten als uitvoer.** Geef `[PSCustomObject]`'s terug, geen `Write-Host`.
- **Eenvoudige types.** Enkel string, int, getal, bool of `$null`, zodat alles ongewijzigd
  door PowerShell Remoting en JSON gaat.
- **Datums als tekst in UTC**, ISO 8601: `$datum.ToUniversalTime().ToString('o')`. In UTC,
  zodat tijdstippen van verschillende pc's vergelijkbaar zijn.
- **Fouten per item opvangen.** Is één bestand niet leesbaar, laat dan het veld leeg, vul het
  veld `Error` van dat object in en ga verder. Een fout die toch ontsnapt, geeft de hele
  collector de status `Fout`; wat al verzameld was, blijft bewaard.

### Afgesproken veld: CurrentTimeUtc

Geeft een collector een object terug met het veld `CurrentTimeUtc` (de huidige tijd op de
doel-pc), dan berekent Spoor daarmee de klokafwijking van die pc. Bepaal die tijd als
allerlaatste in het script: Spoor vergelijkt ze met het moment waarop de collector klaar is.

## Beschikbare collectors

| Id | Naam | Order | Admin | Verzamelt |
|----|------|-------|-------|-----------|
| C1 | `Processes` | 10 | ja | Draaiende processen met ouder, command line, eigenaar, hash en handtekening |
| C5 | `Network` | 20 | ja | TCP-/UDP-verbindingen en luisterpoorten, gekoppeld aan het proces |
| C2 | `Autostarts` | 30 | ja | Alles wat automatisch start: diensten, taken, Run-sleutels, Startup (met Autoruns nog veel meer) |
| C3 | `Accounts` | 40 | nee | Lokale accounts en de leden van lokale groepen |
| C4 | `Events` | 50 | ja | Aanmeldingen, accountwijzigingen, procesaanmaak, taken, diensten en gewiste logboeken (Security/System), plus de audit-status en loggegevens zelf |
| C6 | `System` | 90 | nee | Windows-versie, hardware, opstarttijd, tijdzone en klok |

### C2 Autostarts: Mode Autoruns vult altijd aan met Builtin

In Mode `Autoruns` (en `Auto`, als de tool aanwezig is) komt het veld `Source` niet enkel met de
waarde `'Autoruns'` voor. Autoruns draait via remoting als het Spoor-account (een
netwerk-aanmelding) en ziet de HKCU-hive van een ANDERE, echt lokaal aangemelde gebruiker
daardoor niet betrouwbaar. Daarom vult de collector, ook in Mode Autoruns, altijd aan met de
ingebouwde methode voor net de twee gebruikersgebonden bronnen die dat wel zien (Run/RunOnce en
de Startup-map van elke aangemelde gebruiker) - die aangevulde items krijgen `Source = 'Builtin'`,
ontdubbeld op `Key` zodat een item dat Autoruns zelf al correct zag niet dubbel telt. Machine-
brede bronnen (diensten, taken, HKLM) komen altijd via Autoruns zelf; enkel de twee
gebruikersgebonden bronnen kunnen dus ooit `'Builtin'` naast `'Autoruns'` opleveren. Zie
`Get-SpoorAutostartSupplement` in `Collect.ps1`, en `BaselineSourceProperty` hierboven voor hoe
de baseline hiermee omgaat.
