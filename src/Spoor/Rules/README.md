# Detectieregels

Een regel beoordeelt verzamelde sporen en geeft **signalen** terug: aanwijzingen dat er iets
niet klopt. Regels zijn losse bouwstenen: de kern kent er geen enkele bij naam.

**Een regel toevoegen = één map toevoegen.** Zet de naam daarna bij `Rules.Enabled` in de
configuratie.

```
src/Spoor/Rules/<Naam>/
├── Rule.psd1      # verplicht: de metadata
└── Evaluate.ps1   # verplicht: het script dat beoordeelt
```

## Rule.psd1

| Veld | Betekenis |
|------|-----------|
| `Id` | Uniek, `R` gevolgd door een getal. |
| `Name` | Exact de mapnaam. Deze naam gebruik je in de configuratie. |
| `DisplayName`, `Description` | Leesbare naam en uitleg. |
| `RequiredCollectors` | De collectors waar de regel gegevens van nodig heeft. |
| `RequiredCollectorsMode` | Optioneel. `All` (standaard): ze zijn allemaal nodig. `Any`: één is genoeg. |
| `UsesBaseline` | Optioneel. `$true`: zonder vergelijking met een baseline wordt de regel overgeslagen. |
| `MitreAttack` | De technieken uit MITRE ATT&CK, bv. `@('T1036')`. |
| `Recommendation` | Wat de onderzoeker best doet. Komt in het rapport. |
| `DefaultWeight` | Het gewicht van een signaal dat zelf geen `Weight` opgeeft. |
| `Version` | Versie van de regel. |
| `DefaultOptions` | Optioneel. ALLE opties met hun standaardwaarde; te overschrijven met `Rules.Options.<Naam>`. |

## Evaluate.ps1

```powershell
[CmdletBinding()]
param([hashtable]$Context)
```

Het script draait op de **beheer-pc**, in PowerShell 7 en met `Set-StrictMode -Version Latest`.
Het gebruikt geen functies van Spoor en geen netwerk: het beoordeelt enkel wat in `$Context` zit.

| Sleutel | Inhoud |
|---------|--------|
| `ComputerName` | De pc waar het over gaat. |
| `Collectors` | Hashtable: naam van de collector → lijst met items. Enkel collectors met status OK. |
| `BaselineDiff` | Lijst met verschillen (zie `Compare-SpoorBaseline`), of `$null` als er niet vergeleken is. |
| `Options` | `DefaultOptions`, samengevoegd met de configuratie. |
| `TrustedPublishers` | De vertrouwde uitgevers uit de configuratie. |
| `AllowedPorts` | `Global`/`PerProcess` uit de configuratie (deel 9), of `@{}` als die ontbreekt. |

Wijzig niets in `$Context`: andere regels krijgen dezelfde items.

## Een signaal

| Veld | Betekenis |
|------|-----------|
| `RuleId` | De `Id` van de regel. |
| `SubjectType` | `File`, `Account`, `Autostart`, `Process` of `Log`. `Log` is voor signalen over het logboek/de auditinstellingen zelf (bv. "auditing staat uit"), niet over een gebeurtenis die erin staat — die hoort bij `Account` (wie deed het). Uitzondering: een gewist logboek (R3) waarvan het account onbekend bleef heeft geen account om naar te verwijzen, en wordt dan ook `Log` (zie R3 hieronder) — dat signaal mag namelijk nooit stilzwijgend vervallen, enkel omdat er toevallig geen account bekend is. |
| `SubjectKey` | Waar het over gaat, genormaliseerd: bij `File` het volledige pad in kleine letters zonder `\\?\`, bij `Account` de SID. |
| `Subject` | Optioneel. Leesbare naam, bv. het pad met hoofdletters of de accountnaam. |
| `Title`, `Detail` | Korte titel en uitleg. |
| `Weight` | Geheel getal: hoe sterk de aanwijzing is. |
| `MitreAttack` | Lijst met technieken. |
| `Evidence` | Lijst met verwijzingen naar items: `CollectorId` plus `Key` of `ProcessId`. |
| `Timestamp` | ISO 8601 in UTC, of leeg. |

**`SubjectKey` is het belangrijkste veld.** Signalen over hetzelfde onderwerp worden samen één
bevinding, en pas als verschillende regels hetzelfde onderwerp aanwijzen, wordt die Kritiek.
Gebruik dus `File` met het pad zodra dat bekend is, ook als de regel over een autostart gaat.

Via `Evidence` zoekt de kern het item op voor de allowlist. Daarvoor gebruikt ze de afgesproken
velden `ImagePath` of `ExecutablePath`, `Signer`, `SignatureStatus` en `Sha256`.

## Beschikbare regels

| Id | Naam | Nodig | Vindt |
|----|------|-------|-------|
| R1 | `UserPathExecutable` | Processes of Autostarts | Programma's in een gebruikersmap zonder handtekening van een vertrouwde uitgever |
| R2 | `NewSinceBaseline` | Autostarts of Accounts, en een baseline | Nieuwe of omgeleide autostarts, nieuwe accounts en groepsleden |
| R3 | `EventLogCleared` | Events | Een gewist logboek (sterke aanwijzing dat sporen gewist zijn), en audit-subcategorieën die uitstaan |
| R4 | `UnusualPort` | Network | Een uitgaande verbinding of luisterende poort die niet in `AllowedPorts` staat |

**R3 en een onbekend account (deel 12).** Event 1102 (Security) bewaart zijn velden in
`UserData`, niet in `EventData` (zie `Collectors/Events/Collect.ps1`); zonder dat te lezen bleven
`SubjectUserName`/`SubjectUserSid` altijd leeg en gaf R3 voor een gewist logboek *geen enkel*
signaal. Dat was dubbel fout: een gewist logboek is op zich al verdacht, ONGEACHT wie het deed,
en net "geen account bekend" zou voor wie zijn sporen wil wissen het makkelijkste pad zijn om
ook zelf onvindbaar te blijven. R3 slaat een gewist logboek daarom NOOIT meer over: is het account
bekend, dan zoals voorheen (`SubjectType` `Account`, sleutel de SID); is dat niet bekend (bv. bij
event 104, dat geen account-veld heeft), dan wordt het logboek zelf het onderwerp (`SubjectType`
`Log`, sleutel de logboeknaam), met hetzelfde gewicht.

**R4 en een onbekend procespad (deel 12).** `Collectors/Network/Collect.ps1` geeft soms geen
pad voor een proces (`ProcessPath` leeg, `PathSource` `'Onbekend'`): Windows beschermt bepaalde
processen (PPL: `lsass.exe`, `services.exe`, `wininit.exe`, en bv. `svchost.exe` zodra het
luistert op een netwerkpoort) tegen de module-informatie die WMI daarvoor nodig heeft, en ook
`Get-Process.Path` (die intern `QueryFullProcessImageName` gebruikt, en daarmee WEL werkt met
beperkte rechten) geeft dan soms niets. Zonder pad kan `IgnoreProcessPaths` niet matchen, en de
procesNAAM alleen is geen betrouwbaar bewijs (malware kan zich net zo goed `svchost.exe` noemen).
R4 geeft in dat geval daarom GEEN Waarschuwing, enkel een informatief signaal (gewicht 0,
SubjectType `Process`): zichtbaar bij de bevinding, maar telt niet mee voor Kritiek — dezelfde
afweging als "onbekend bij VirusTotal" hieronder.

Daarnaast bestaat `RuleId` `VT` (VirusTotal, deel 10): geen map hier, maar een vaste verrijking
in `Invoke-SpoorComputerAnalysis` (zie `Get-SpoorVirusTotalSignal`) die draait ná alle regels
hierboven en vóór de allowlist. Een VT-signaal met gewicht > 0 (kwaadaardig of verdacht) telt mee
als een onafhankelijke regel voor Kritiek (bv. R1 + VT over hetzelfde bestand), op voorwaarde dat
`VirusTotal.Enabled` in de configuratie op `$true` staat. "Onbekend bij VirusTotal" heeft gewicht
0: dat is louter informatief en telt NIET mee voor Kritiek (zie `Merge-SpoorSignal`), al blijft
het signaal wel zichtbaar bij de bevinding. Zie de README voor de volledige uitleg.
