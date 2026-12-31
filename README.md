# Spoor

## Wat is Spoor

Spoor is een PowerShell-toolkit voor een eerste reactie op een vermoed incident op Windows
11-pc's in een werkgroep (geen domein). Vanaf één beheer-pc verzamelt het via PowerShell
Remoting (HTTPS) sporen op de computers in het netwerk — draaiende processen, netwerk­
verbindingen, autostarts, accounts, logboekgebeurtenissen en systeeminformatie — beveiligt dat
bewijs met hashes, beoordeelt het met een eigen set detectieregels en stelt alles samen in één
leesbaar, offline te bekijken rapport.

**Spoor is geen EDR en geen antivirus.** Het verzamelt geen gegevens in real time, blokkeert
geen malware tijdens de uitvoering, en stuurt geen telemetrie naar een cloud-dienst. Het is een
*point-in-time* onderzoeksinstrument: je start het bewust, op een moment dat je iets wilt
nakijken, en het legt vast wat er op dat moment te zien is — zoals een rechercheur die langskomt
om sporen te verzamelen, niet een alarmsysteem dat voortdurend meekijkt. De enige actie die
verder gaat dan "kijken" is quarantaine (een pc expliciet van het netwerk afsluiten), en dat
gebeurt altijd enkel na een bewuste beslissing van de gebruiker.

## Architectuur

```
   Beheer-pc                              Doel-pc's (werkgroep, geen domein)
   ┌───────────────────────────┐          ┌─────────────────┐
   │ PowerShell 7.2+            │          │ Windows 11      │
   │ module Spoor               │  WinRM   │ Home of Pro     │
   │  - Collectors ophalen      │◄────────►│ PowerShell 5.1  │
   │  - analyseren, rapporteren │  HTTPS   │ account         │
   │  - bewijs verzegelen       │  :5986   │ spoor-admin     │
   └───────────────────────────┘          └─────────────────┘
          │ leest/schrijft
          ▼
   <Output.Path>\
     ├── Collections\<run>\<PC>\...   (sporen, per pc, per collector)
     ├── Baselines\, Analyses\, Cache\, Containment\, Clients\, Logs\
```

Verbinding gebeurt altijd via **PowerShell Remoting over HTTPS** (poort 5986, zelfondertekend
certificaat, volledige validatie — nooit `-SkipCACheck`): zie "Beveiligingskeuzes" hieronder.
De kern van de module kent geen enkele collector, regel of omgeving bij naam; alles daaronder
wordt automatisch ontdekt:

- **Kern** (`src/Spoor/Public`, `src/Spoor/Private`): configuratie laden, verzamelen,
  bewijspakket, analyse en rapport.
- **Omgevingen** (`src/Spoor/Environments/`): hoe er verbonden wordt met de computers. Zie
  `src/Spoor/Environments/README.md` voor het contract waaraan een omgeving moet voldoen.
  Vandaag bestaat enkel `Workgroup` (pc's zonder domein); die bevat ook een submap `Client/`
  met standalone scripts voor de eenmalige onboarding van een doel-pc.
- **Collectors** (`src/Spoor/Collectors/`): één map per collector, automatisch ontdekt. Zie
  [Collectors/README.md](src/Spoor/Collectors/README.md) om er zelf een toe te voegen.
- **Regels** (`src/Spoor/Rules/`): één map per detectieregel, automatisch ontdekt. Zie
  [Rules/README.md](src/Spoor/Rules/README.md) om er zelf een toe te voegen.

### Het verloop van één run

```
Test-SpoorPrerequisite   (controles: zie hieronder; stopt vooraf bij een Fout)
        │
        ▼
  verzamelen (per pc, meest vluchtige collector eerst, parallel over de pc's)
        │
        ▼
  vergelijken met de baseline (indien aanwezig)       → <PC>\baseline-diff.json
        │
        ▼
  analyseren met de detectieregels + VirusTotal        → <PC>\analysis.json
        │
        ▼
  rapport maken (New-SpoorReport)                      → report.html
        │
        ▼
  verzegelen (New-SpoorEvidencePackage)                 → manifest.json, manifest.sha256, <run>.zip
```

`Invoke-SpoorCollection` doorloopt dit hele pad in één aanroep; elke stap kan ook apart (zie
"Snelstart" en de hoofdstukken hieronder).

## Installatie

### Vereisten (beheer-pc)

- PowerShell 7.2 of hoger
- Pester 5 of hoger, PSScriptAnalyzer (voor de tests, zie "Tests draaien")
- `Microsoft.PowerShell.SecretManagement` en `Microsoft.PowerShell.SecretStore` (kluis voor de
  credentials):
  `Install-Module Microsoft.PowerShell.SecretManagement, Microsoft.PowerShell.SecretStore -Scope CurrentUser`

`Test-SpoorPrerequisite` (zie verderop) controleert dit alles in één keer, inclusief wat er nog
ontbreekt en hoe je het oplost.

### De module en de configuratie

```powershell
Import-Module .\src\Spoor\Spoor.psd1

Copy-Item .\config\Spoor.config.example.psd1 .\config\Spoor.config.psd1
# ... pas IP-adressen, computernamen en de rest aan naar je eigen omgeving ...
$config = Get-SpoorConfig -Path .\config\Spoor.config.psd1
```

`config/Spoor.config.psd1` wordt niet mee opgenomen in Git (zie `.gitignore`): de echte
configuratie bevat omgevingsspecifieke gegevens (IP's, computernamen), enkel het voorbeeld gaat
naar Git.

### Een doel-pc onboarden (Workgroup)

Op de beheer-pc maakt onderstaande functie een installatiepakket voor een doel-pc (bv. op een
USB-stick). Dat pakket bevat alles om de doel-pc eenmalig te onboarden: een apart lokaal
admin-account, PowerShell Remoting enkel via HTTPS met een self-signed certificaat, en een
firewallregel die enkel de beheer-pc toelaat.

```powershell
New-SpoorClientPackage -Destination 'D:\'
```

Dit maakt `D:\SpoorClient\` aan. Zie `D:\SpoorClient\LEESMIJ.txt` voor de instructies om **op de
doel-pc** uit te voeren (`Initialize-SpoorClient.ps1`, en om alles terug te draaien:
`Uninstall-SpoorClient.ps1`). Die scripts draaien standalone in Windows PowerShell 5.1 en hebben
de Spoor-module niet nodig.

Daarna, **terug op de beheer-pc**, registreer je die pc. Voorwaarden: PowerShell 7 als
administrator (het certificaat komt in `Cert:\LocalMachine\Root`), hetzelfde Windows-account
waarmee `New-SpoorClientPackage` draaide (enkel daar zit de private sleutel om de credentials
te ontsleutelen), en de pc staat al bij `Computers` in de configuratie.

```powershell
$env:SPOOR_CONFIG = (Resolve-Path .\config\Spoor.config.psd1).Path
Register-SpoorClient -RegistrationPath 'E:\SpoorClient\Registrations'   # test meteen de verbinding
```

| Wat | Waar |
|-----|------|
| Wachtwoord van `spoor-admin` | kluis `Spoor` (instelbaar met `Secrets.VaultName`), als `Spoor-<PC>` |
| Certificaat van de doel-pc | `Cert:\LocalMachine\Root` op de beheer-pc |
| Poort, IP-adressen, thumbprint | `<Output.Path>\Clients\<PC>.json` (geen geheimen) |

De eerste keer laat SecretStore je een wachtwoord voor de kluis kiezen. Dat wachtwoord kan niet
hersteld worden: ben je het kwijt, dan moet je de pc's opnieuw registreren (met
`Initialize-SpoorClient.ps1 -ResetPassword`).

## Snelstart

```powershell
Import-Module .\src\Spoor\Spoor.psd1

Test-SpoorPrerequisite                        # 1. is deze beheer-pc klaar?
Enable-SpoorLogging                            # 2. audits aanzetten op de doel-pc's (eenmalig)
New-SpoorBaseline                              # 3. vastleggen hoe een schone pc eruitziet
$run = Invoke-SpoorCollection                  # 4. verzamelen + vergelijken + analyseren + rapport + verzegelen
$run.Findings | Where-Object Severity -eq 'Kritiek'
Test-SpoorEvidencePackage -Path $run.Path -ExpectedManifestSha256 $run.ManifestSha256
Invoke-SpoorContainment -ComputerName 'PC-01' -Isolate -Reason 'Verdachte C2-verbinding'  # bij nood
```

Elke stap heeft een eigen hoofdstuk hieronder, met de volledige uitleg en alle opties.

## Controles bij de start

`Test-SpoorPrerequisite` controleert in één keer of een beheer-pc klaar is: PowerShell-versie,
de vereiste modules (met minimumversie), de configuratie zelf (`Test-SpoorConfig`), het
beheercertificaat (aanwezig, niet binnen 30 dagen verlopend), de secretkluis, of `Output.Path`
echt schrijfbaar is (geen giswerk op basis van of de map bestaat), externe hulpprogramma's zoals
Autoruns als die voor een collector verplicht zijn, de VirusTotal-sleutel (enkel OF ze gezet is,
nooit de waarde), en — enkel bij `-Local` — of de sessie als administrator draait.

```powershell
Test-SpoorPrerequisite | Where-Object Status -ne 'OK'
Test-SpoorPrerequisite -Local                 # inclusief de admin-controle, voor een lokale run
```

Elk resultaat heeft een `Status` (`OK`, `Waarschuwing` of `Fout`), een `Detail` en een `Fix` (wat
je concreet moet doen). **Geen enkel resultaat toont ooit een wachtwoord of API-sleutel** — van
de kluis en de VirusTotal-sleutel wordt enkel gecontroleerd OF ze bestaan/gezet zijn, nooit wat
erin zit. `Invoke-SpoorCollection` roept dit zelf aan vóór het verzamelen en stopt met een
duidelijke fout zodra één controle `Fout` is (`-SkipPrerequisiteCheck` om dat in tests over te
slaan — niet bedoeld voor een echte run).

## Logging aanzetten (lokaal beleid)

Standaard staan belangrijke audits (aanmeldingen, procesaanmaak, geplande taken, ...) niet of
nauwelijks aan op Windows: zonder dat is er bij een incident geen bewijs. `Enable-SpoorLogging`
zet dat recht, per pc, via **lokaal beleid**: `auditpol.exe`, twee registersleutels
(`ProcessCreationIncludeCmdLine_Enabled`, Script Block Logging) en de maximale grootte van het
Security-logboek (`wevtutil`). Dat werkt ook op **Windows Home**, die geen Local Security Policy
(`secpol.msc`) of Local Group Policy (`gpedit.msc`) heeft: de onderliggende mechanismes bestaan
daar wel, enkel de MMC-snap-ins ontbreken. Zie de WHY-uitleg in
[Remote/SpoorWorkgroupLoggingAction.ps1](src/Spoor/Environments/Workgroup/Remote/SpoorWorkgroupLoggingAction.ps1).

```powershell
Get-SpoorLoggingStatus                         # status bekijken (leest enkel)
Enable-SpoorLogging -WhatIf                    # eerst zien wat er zou wijzigen, per instelling, per pc
Enable-SpoorLogging
Disable-SpoorLogging                           # terugdraaien naar exact de staat van voor de eerste keer (vraagt bevestiging)
```

De oorspronkelijke staat wordt **enkel bij de eerste uitvoering** bewaard (`auditpol /backup` en
de registerwaarden/loggrootte in `HKLM:\SOFTWARE\Spoor\Logging`), zodat een latere
`Enable-SpoorLogging` (bv. om een extra instelling aan te zetten) die niet overschrijft met een
inmiddels al gewijzigde staat. De loggrootte wordt nooit verkleind. `-ComputerName`/`-Local`
werken zoals bij `Invoke-SpoorCollection`.

**Let op:** `Enable-SpoorLogging -Local` wijzigt de audit-instellingen en de loggrootte van
**deze pc echt**. Draai dat enkel kort voor een demo, en meteen erna `Disable-SpoorLogging
-Local` terug. Vergelijk voor en na met `auditpol /get /category:* /r` om te bewijzen dat alles
exact terug staat zoals het was. Wis **nooit** een echt logboek op een pc waar je niet zeker van
bent (geen `wevtutil cl`, geen `Clear-EventLog`): regel R3 hieronder test dat enkel met testdata,
nooit op een echte pc.

## Sporen verzamelen

```powershell
Invoke-SpoorCollection                                        # alle pc's, alle ingeschakelde collectors
Invoke-SpoorCollection -ComputerName 'PC-01'
Invoke-SpoorCollection -ComputerName 'PC-01' -Collector 'Processes'
$run = Invoke-SpoorCollection -Local                           # deze pc zelf, zonder remoting (PowerShell 7 als administrator)
Get-ChildItem $run.Path -Recurse
```

De doel-pc's moeten eerst geregistreerd zijn (zie "Installatie"). De resultaten:

```
<Output.Path>\Collections\<datum-tijd>_<run>\
└── PC-01\
    ├── C1-Processes.json   # per collector: wie, waar, wanneer, status en de gegevens (Data)
    ├── C6-System.json
    └── collection.json     # overzicht van deze pc, met de klokafwijking
```

Spoor verzamelt het meest vluchtige spoor eerst. Een pc die niet bereikbaar is of een collector
die faalt, houdt de rest niet tegen. Welke collectors draaien en met welke opties, staat in de
configuratie (`Collectors.Enabled` en `Collectors.Options`); zie het overzicht hieronder.

**Let op:** command lines kunnen wachtwoorden bevatten. Behandel `Collections\` als vertrouwelijk.

Lukt het openen van een sessie te traag of duurt een collector te lang, pas dan `Connection`
(`OpenTimeoutSeconds`, `OperationTimeoutSeconds`) aan in de configuratie.

### Parallel verzamelen (meerdere pc's)

Meerdere pc's worden PARALLEL verzameld (thread jobs, hoogstens `Connection.ThrottleLimit`
tegelijk, standaard 4): op een VM duurde één pc tot 16 minuten, dus bij meerdere pc's na elkaar
zou dat zich gewoon optellen. `-Local` blijft enkelvoudig (één pc, geen remoting, dus geen
threads nodig). Zie "Ontwerpkeuzes t.o.v. het voorstel" voor de reden waarom dit thread jobs
zijn in plaats van één gedeelde `Invoke-Command -ComputerName <lijst>`.

Terwijl het verzamelen bezig is, toont de hoofdthread per pc de status (Wachten/Bezig/Klaar/
Fout) met verstreken tijd: `Write-Progress` heeft namelijk geen zichtbaar effect als het vanuit
een thread aangeroepen wordt. Credentials worden voor alle pc's in ÉÉN keer, in de hoofdthread,
uit de kluis gehaald (nooit vanuit een thread: een wachtwoordprompt van SecretStore zou daar
onzichtbaar blijven hangen), en het logbestand is veilig voor gelijktijdig schrijven (een
benoemde mutex rond elke regel).

Verhoog `Connection.ThrottleLimit` (1 t/m 16) voorzichtig: meer pc's tegelijk is sneller, maar
belast de beheer-pc (geheugen, netwerkverbindingen) en de doel-pc's meer.

## Collectors en regels

### Collectors (C1–C6)

| Id | Naam | Admin nodig | Wat |
|----|------|:-----------:|-----|
| C1 | Processes | ja | Draaiende processen: pad, command line, handtekening, hash. |
| C2 | Autostarts | ja | Alles wat automatisch start: diensten, geplande taken, Run-sleutels, drivers (via Autoruns of ingebouwd, zie [Collectors/README.md](src/Spoor/Collectors/README.md)). |
| C3 | Accounts | nee | Lokale accounts en groepslidmaatschap. |
| C4 | Events | ja | Security-/Sysmon-logboekgebeurtenissen (aanmeldingen, procesaanmaak, een gewist logboek, audit-status). |
| C5 | Network | ja | Actieve TCP/UDP-verbindingen en luisterende poorten, met het proces dat erbij hoort. |
| C6 | System | nee | Basisinformatie: OS-versie, uptime, de huidige tijd (voor de klokafwijking). |

Volledige details (velden, opties, hoe een eigen collector toe te voegen) in
[Collectors/README.md](src/Spoor/Collectors/README.md).

### Detectieregels (R1–R4, + VirusTotal)

| Id | Naam | MITRE ATT&CK | Wat |
|----|------|--------------|-----|
| R1 | UserPathExecutable | T1036 (Masquerading) | Een (niet vertrouwd ondertekend) programma dat draait vanuit een gebruikersmap (AppData e.d.) in plaats van Program Files/System32. |
| R2 | NewSinceBaseline | T1053, T1543, T1098, T1547, T1136 | Nieuw of gewijzigd sinds de baseline: autostarts en accounts, met een hoger gewicht voor een nieuw admin-account of een gewijzigde handtekening/pad. |
| R3 | EventLogCleared | T1070.001 | Het Security-logboek is gewist, of de audit-instellingen staan (gedeeltelijk) uit. |
| R4 | UnusualPort | T1571 (Non-Standard Port) | Een uitgaande verbinding of luisterende poort die niet in `AllowedPorts` staat. |
| VT | VirusTotal (geen eigen regel, zie hieronder) | – | Een al verdacht bestand dat VirusTotal ook als kwaadaardig herkent (of nooit eerder gezien is). |

Volledige details (opties, gewichten, hoe een eigen regel toe te voegen) in
[Rules/README.md](src/Spoor/Rules/README.md).

`Invoke-SpoorCollection` beoordeelt de sporen automatisch (niet met `-NoAnalysis`). Elke regel
geeft signalen; signalen over hetzelfde bestand of account worden samen één bevinding:

| Niveau | Wanneer |
|--------|---------|
| Kritiek | minstens `Analysis.CriticalMinRules` (2) **verschillende** regels, elk met Weight > 0, wijzen hetzelfde aan |
| Waarschuwing | één regel, met een score vanaf `Analysis.WarningMinWeight` (1) |
| Info | een lagere score, of een louter informatief signaal (Weight 0, zie VirusTotal hieronder) |

```powershell
$run = Invoke-SpoorCollection
$run.Findings | Where-Object Severity -eq 'Kritiek'
Invoke-SpoorAnalysis -RunPath $run.Path      # opnieuw beoordelen, bv. met een andere allowlist
```

Een verzegelde run wordt nooit gewijzigd. Een nieuwe analyse daarvan komt in
`<Output.Path>\Analyses\<RunId>_<datum-tijd>\<PC>\analysis.json`.

Is iets onschuldig, zet het dan met een reden in de `Allowlist` van de configuratie:

```powershell
Allowlist = @(
    @{ Publisher = 'Discord Inc.'; Reason = 'Chatprogramma, staat in AppData' }
    @{ Sha256 = '<64 tekens>'; Reason = 'Eigen hulpprogramma'; Rules = @('R1') }
)
```

- `Publisher` telt enkel bij een geldige handtekening. `Path` is het zwakste criterium: in een map
  van de gebruiker kan ook malware zich een toegelaten naam geven.
- Onderdrukte meldingen verdwijnen niet: het rapport toont ze, met de reden.
- `TrustedPublishers` is iets anders: daarvoor maakt regel R1 gewoon geen signaal.
- Staat een collector uit of is er geen baseline, dan zegt het rapport welke regel daardoor
  overgeslagen is. "Niet beoordeeld" betekent dus niet "in orde".
- Na een grote Windows-update geeft R2 veel waarschuwingen. Neem dan een nieuwe baseline.

### Toegelaten poorten (R4)

```powershell
AllowedPorts = @{
    Global     = @(53, 80, 123, 443, 5986)            # voor elk proces toegelaten
    PerProcess = @{ 'Teams.exe' = @(3478, 3479, 3480, 3481) }  # enkel voor dit proces
}
```

Procesnamen zijn niet hoofdlettergevoelig. Een niet-toegelaten **uitgaande** verbinding kan
command-and-control zijn; een niet-toegelaten **luisterende** poort kan een achterdeur zijn die
iemand zelf opende, en weegt daarom zwaarder. Vul de lijst aan zodra iets legitiems een melding
geeft, in plaats van de regel uit te schakelen.

### VirusTotal-controle

Naast de eigen regels kan Spoor verdachte bestanden (die al door een regel aangewezen zijn)
laten controleren bij [VirusTotal](https://www.virustotal.com). Dat gebeurt automatisch bij
`Invoke-SpoorCollection`/`Invoke-SpoorAnalysis`, als `VirusTotal.Enabled` op `$true` staat:

```powershell
VirusTotal = @{
    Enabled           = $true
    ApiKeyEnvVar      = 'SPOOR_VT_APIKEY'  # naam van de omgevingsvariabele; NOOIT de sleutel zelf hier
    RequestsPerMinute = 4                  # snelheidslimiet van de gratis API
    DailyLimit        = 500
    CacheDays         = 7                  # zolang blijft een GEVONDEN resultaat geldig
    NotFoundCacheDays = 1                  # zolang blijft een ONBEKEND resultaat geldig
    TimeoutSeconds    = 20
}
```

Maak eerst een (gratis) VirusTotal-account en -API-sleutel, en zet die in een omgevingsvariabele
(nooit in de configuratie, nooit in Git):

```powershell
[System.Environment]::SetEnvironmentVariable('SPOOR_VT_APIKEY', '<jouw sleutel>', 'User')
```

**Enkel de SHA-256-hash van een bestand gaat naar VirusTotal, nooit het bestand zelf.** Een
geüpload bestand wordt bij VirusTotal zichtbaar voor andere gebruikers van de dienst (een
privacyrisico voor alles wat niet overduidelijk malware is), en het bewijs van een onderzoek mag
de beheer-pc sowieso niet verlaten. Een hash verraadt enkel of *exact hetzelfde* bestand al eens
gezien is; de inhoud zelf blijft lokaal.

Een bestand dat VirusTotal als kwaadaardig herkent, telt als een **onafhankelijke, extra regel**
(`RuleId` `VT`): is hetzelfde bestand ook al door bv. R1 aangewezen, dan wordt die bevinding
Kritiek (twee verschillende regels over hetzelfde bestand, zie "Ontwerpkeuzes" hieronder voor de
WHY). Staat VirusTotal het bestand niet, dan verschijnt enkel het resultaat in het rapport
("VirusTotal: 0/70"), zonder het bestand zwaarder te laten wegen. Is de hash onbekend bij
VirusTotal (nooit gezien), dan geeft dat ook een signaal, maar met gewicht 0: louter informatief
("zeldzaam of nieuw bestand"), het blijft bij de bevinding staan maar telt niet mee voor Kritiek.

```powershell
Invoke-SpoorCollection -NoVirusTotal      # of Invoke-SpoorAnalysis -NoVirusTotal
Get-SpoorVirusTotalReport -Sha256 '<64 hex-tekens>'   # handmatig, voor één hash
Get-SpoorVirusTotalReport -Path 'C:\Verdacht\x.exe'   # berekent de hash lokaal, uploadt niets
```

Zonder sleutel, zonder internet, bij een timeout of bij de daglimiet wordt de controle gewoon
overgeslagen (zichtbaar in het rapport, met de reden); de rest van de analyse gaat altijd door.
Resultaten komen in `<Output.Path>\Cache\virustotal.json` (hash -> resultaat), zodat hetzelfde
bestand niet telkens opnieuw opgevraagd wordt.

## Baseline nemen en vergelijken

Een baseline is een verzegelde run die vastlegt hoe een pc eruitziet als alles in orde is. Neem
ze enkel van een pc waarvan je zeker bent dat hij schoon is.

```powershell
New-SpoorBaseline                            # alle pc's, enkel de collectors die zich ertoe lenen
New-SpoorBaseline -Local                     # deze pc
Set-SpoorBaseline -RunPath $run.Path         # of een bestaande run als baseline aanduiden

$run = Invoke-SpoorCollection                # vergelijkt automatisch
$run.BaselineChanges | Where-Object ChangeType -eq 'Nieuw'
Compare-SpoorBaseline -RunPath $run.Path     # later opnieuw vergelijken
```

De verschillen (Nieuw, Gewijzigd, Verdwenen) staan in het rapport en in
`<PC>\baseline-diff.json`, dat mee verzegeld wordt. Een verschil is nog geen aanval: ook updates
en nieuwe programma's geven verschillen.

- In `<Output.Path>\Baselines\<PC>.json` staat naar welke run de baseline verwijst, met de hash
  van het manifest. **Verwijder die run dus niet**, en noteer ook deze hash apart.
- Is de baseline gewijzigd, dan weigert Spoor ze te gebruiken.
- Een baseline met Autoruns wordt niet vergeleken met een run zonder (of omgekeerd). Neem een
  nieuwe baseline nadat je de tool geïnstalleerd hebt.

## Externe tools installeren

De collector `Autostarts` vindt veel meer met Autoruns van Sysinternals. Die tool mag niet met
Spoor meegeleverd worden, dus download je ze eenmalig op de beheer-pc:

```powershell
Install-SpoorTool -Name Autoruns    # komt in Tools.Path uit de configuratie
```

Spoor controleert bij het installeren én voor elk gebruik of het bestand een geldige
handtekening van Microsoft heeft. Op een doel-pc komt de tool in een tijdelijke map
(`%TEMP%\Spoor-<RunId>`) die na het verzamelen weer verwijderd wordt. De naam, versie en hash
staan in het resultaat bij `ToolsUsed`. Zonder de tool werkt de collector ook, maar beperkter.

## Het rapport

`Invoke-SpoorCollection` maakt na het verzamelen automatisch `report.html`, vóór het
verzegelen (zodat het rapport zelf mee beschermd wordt — zie "Bewijs verzegelen" hieronder).
Het is één op zichzelf staand HTML-bestand, zodat het samen met de rest van het bewijspakket
geopend kan worden op een andere pc, zonder internet:

1. **Samenvatting**: run-id, onderzoeker, tijdstip, aantal pc's, per pc het aantal
   Kritiek/Waarschuwing/Info (met kleur) en de quarantainestatus, en de verzegelingsstatus.
2. **Bevindingen** per pc, gesorteerd op ernst, met de regels, de MITRE ATT&CK-techniek (link
   naar attack.mitre.org), het VirusTotal-resultaat en het bewijsmateriaal.
3. **Verschillen met de baseline** (Nieuw/Verdwenen/Gewijzigd).
4. **Tijdlijn**: alle sporen met een tijdstip, van alle pc's en collectors door elkaar, met
   filters (pc, bron, enkel-bevindingen) en een zoekveld.
5. **Ruwe gegevens per collector**, ingeklapt (`<details>`) zodat de samenvatting bovenaan
   leesbaar blijft.
6. **Bewijsketen en integriteit** (`custody.jsonl`), als die al bestaat.
7. **Verzamelen: status per pc**, met collectors die overgeslagen zijn of faalden, en waarom.

### Tijdlijn en klokcorrectie

Elke collector kan in zijn `Collector.psd1` aangeven welke velden een tijdstip zijn
(`TimelineProperties`, zie [Collectors/README.md](src/Spoor/Collectors/README.md)).
`Get-SpoorTimeline` zet die, samen met de bevindingen zelf, het collectiemoment per collector en
een eventuele quarantaine-actie, op één tijdlijn, standaard beperkt tot de laatste
`-TimelineDays` (7) dagen (`-TimelineFindingsOnly` om enkel wat bij een bevinding hoort te
tonen; boven 5000 regels wordt afgekapt tot de meest recente, met een melding).

**Elk tijdstip van een doel-pc wordt gecorrigeerd met de klokafwijking van die pc** (dezelfde
`ClockOffsetSeconds` als in `collection.json`): loopt de klok van PC-02 een paar minuten voor op
die van PC-01, dan lijkt het anders of een gebeurtenis op PC-02 vóór of na een gebeurtenis op
PC-01 plaatsvond dan in werkelijkheid het geval was — en bij het reconstrueren van een aanval
over meerdere pc's kan dat de volgorde van oorzaak en gevolg door elkaar halen. Het rapport
toont daarom zowel de gecorrigeerde tijd (vergelijkbaar tussen pc's) als de oorspronkelijke tijd
die de pc zelf rapporteerde, in een aparte kolom.

### Interactiviteit, CSP en print

De filters van de tijdlijn (en niets anders) werken via één klein, eigen, inline `<script>`:
geen extern bestand, geen CDN, geen framework zoals PSWriteHTML (zie "Ontwerpkeuzes" hieronder
voor de reden). De `Content-Security-Policy`-meta-tag staat op `script-src 'sha256-<hash>'`: de
hash van PRECIES die ene scripttekst, berekend bij het maken van het rapport. De browser voert
dus enkel dat exacte script uit; zou een doel-pc ooit script-achtige tekst in een proces- of
bestandsnaam hebben (die toch al overal met `WebUtility.HtmlEncode` geneutraliseerd wordt), dan
zou die als platte tekst getoond worden, nooit als uitvoerbare code — een hash is daarmee
strenger dan een nonce, en hoeft niet bij elke keer openen opnieuw gegenereerd te worden (dit
rapport verandert immers nooit meer na het maken). **Met JavaScript uitgeschakeld (of door de
CSP geweigerd) blijven gewoon de volledige, ongefilterde tabellen zichtbaar**: de filters zijn
`<select>`/`<input>`-elementen die zonder dat scriptje niets doen, maar de inhoud zelf staat er
altijd.

Bij afdrukken (`@media print`) verdwijnen de filters (op papier kan je er toch niet op klikken)
en klappen alle `<details>`-secties automatisch open, zodat een afgedrukt rapport (of "opslaan
als PDF") altijd alles toont, nooit enkel wat toevallig open stond op het scherm.

Alle waarden, kolomkoppen en meldingen — ook als die van een (mogelijk gecompromitteerde)
doel-pc komen — gaan door `[System.Net.WebUtility]::HtmlEncode`. De enige externe links die het
rapport bevat, zijn gewone `<a>`-links naar `attack.mitre.org` en `virustotal.com`; nergens een
`<script>`-, `<link>`- of `<img>`-verwijzing naar iets buiten het bestand zelf (de
`Content-Security-Policy` staat dat ook simpelweg niet toe: `default-src 'none'`).

## Een pc in quarantaine zetten

**Waarschuwing:** dit sluit de doel-pc écht af van het netwerk (enkel de beheer-pc blijft erbij
kunnen). Gebruik dit enkel op een pc waarvan je redelijk zeker bent dat hij besmet is, en nooit
op de beheer-pc zelf.

```powershell
Invoke-SpoorContainment -ComputerName 'PC-01' -Isolate -Reason 'Verdachte C2-verbinding'

Get-SpoorContainmentStatus -ComputerName 'PC-01'
Undo-SpoorContainment -ComputerName 'PC-01'
```

Spoor zet op de doel-pc firewall-**blokkeerregels** (groep 'Spoor Isolatie', inkomend én
uitgaand, voor TCP, UDP en ICMP apart) die al het verkeer tegenhouden behalve van/naar het
IP-adres van de beheer-pc, en alle IPv6-verkeer. Bewust GEEN wijziging van enkel de
standaardactie van de firewall: in Windows Firewall wint een blokkeerregel altijd van een
toestaanregel, dus enkel een EXPLICIETE regel kan bestaande, al jarenlang opgebouwde
toestaanregels overstemmen.

Twee bewuste uitzonderingen, allebei om te vermijden dat de isolatie de geïsoleerde pc zelf
onnodig kapotmaakt (niet om de isolatie zelf lekker te maken):
- **DHCP** (UDP 67/68) blijft toegelaten (`Containment.AllowDhcp`): anders verliest de
  geïsoleerde pc na verloop van tijd haar eigen IP-adres en daarmee alsnog haar bereikbaarheid.
- **ICMPv6 Neighbor Discovery** (Router/Neighbor Solicitation/Advertisement, Redirect) blijft
  toegelaten: dat is link-local adresresolutie die de eigen IPv6-stack van de pc nodig heeft om
  normaal te blijven werken op haar eigen netwerk. De beheer-pc heeft er sowieso niets aan (haar
  adres is altijd IPv4), en Neighbor Discovery is niet routeerbaar, dus een aanvaller op afstand
  kan er niets mee: blokkeren zou enkel risico geven, niet de isolatie effectiever maken. Van
  ICMPv6 wordt daarom enkel Echo Request/Reply (ping) geblokkeerd; van ICMPv4 (dat geen
  vergelijkbare taak heeft) gewoon alles.

Omdat elke uitzondering een EIGEN blokkeerregel per protocol vereist (een blokkeerregel met
-Protocol Any zou de latere, specifiekere uitzonderingen zelf ook blokkeren — zie hierboven),
dekken deze regels enkel TCP, UDP en ICMP. Andere IP-protocollen (bv. GRE, IPsec ESP/AH, IGMP,
...) worden NIET apart geblokkeerd: die allemaal opsommen zou de regelset eindeloos maken, en ze
zijn voor lateraal bewegen of command-and-control veel minder gebruikelijk. Zet
`Containment.AllowDhcp` op `$false` om in plaats daarvan één brede `-Protocol Any`-regel te
gebruiken (dan ook ÉCHT alles, inclusief DHCP en Neighbor Discovery): de geïsoleerde pc verliest
dan wel na verloop van tijd haar IP-adres.

**Veiligheidsnet:** vóór de wijziging maakt de doel-pc een eenmalige geplande taak (als SYSTEM)
die de isolatie na `Containment.ConfirmSeconds` (standaard 120 s) automatisch terugdraait. Spoor
test nadien, via een NIEUWE sessie, of de pc nog normaal bereikbaar is: lukt dat, dan wordt die
taak verwijderd (bevestigd); lukt dat niet, dan herstelt de doel-pc zichzelf, en toont
`Invoke-SpoorContainment` Status `Teruggedraaid`. Zo kan een fout in de regels (bv. een verkeerd
IP-adres voor de beheer-pc) een doel-pc nooit blijvend onbereikbaar maken.

`Invoke-SpoorContainment`/`Undo-SpoorContainment` schrijven een registratie weg in
`<Output.Path>\Containment\<PC>.json` en voegen, als er al een verzamelrun van die pc bestaat,
een regel toe aan de bewijsketen (`custody.jsonl`) van de meest recente run.

## Bewijs verzegelen en controleren

`Invoke-SpoorCollection` maakt na het verzamelen automatisch een rapport en verzegelt daarna de
run. Met `-NoPackage` gebeurt dat niet; het kan later nog met de hand:

```powershell
$run = Invoke-SpoorCollection -NoPackage
New-SpoorReport -Path $run.Path             # eerst het rapport...
New-SpoorEvidencePackage -Path $run.Path    # ...dan verzegelen, zodat het rapport mee beschermd is
```

| Bestand | Inhoud |
|---------|--------|
| `report.html` | het rapport zelf (zie "Het rapport" hierboven), zonder externe bestanden |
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

## De beheerconsole (GUI)

`Show-SpoorConsole` opent een WPF-venster op de beheer-pc met alle bovenstaande handelingen in
één scherm: geen aparte installatie nodig (WPF zit in Windows/PowerShell 7 zelf), geen externe
modules.

```powershell
Show-SpoorConsole                              # SPOOR_CONFIG, anders config\Spoor.config.psd1
Show-SpoorConsole -ConfigPath '.\mijn.config.psd1'
```

De GUI is een **dunne laag**: ze roept enkel de bestaande publieke functies hierboven aan en
dupliceert geen logica. Wat op de doel-pc's zelf gebeurt (`Initialize-SpoorClient.ps1`) blijft
dan ook buiten de GUI; dat script voer je nog steeds rechtstreeks op de doel-pc uit.

Boven de tabbladen staan het configuratiebestand en een aanvinkbare lijst van de pc's uit
`Computers`; elk tabblad werkt met de aangevinkte pc's. Onderaan staan een logvenster
(`Write-SpoorLog`, component `Gui`) en de statusbalk.

| Tabblad | Komt overeen met |
|---|---|
| **Status** | `Test-SpoorPrerequisite`, `Test-SpoorConnection` |
| **Netwerk** | beheer-IP tonen/wijzigen, lokale IPv4-adressen, registraties per doel-pc, heronboarding-wizard na een IP-wijziging |
| **Logging** | `Get-/Enable-/Disable-SpoorLogging` |
| **Baseline** | bestaande baseline per pc, `New-SpoorBaseline` |
| **Verzamelen** | `Invoke-SpoorCollection` (collectors, `-NoVirusTotal`, `-NoBaselineCompare`), live voortgang |
| **Bevindingen** | runs en bevindingen per run, rapport/map openen, `Test-SpoorEvidencePackage` |
| **Quarantaine** | `Get-SpoorContainmentStatus`, `Invoke-SpoorContainment -Isolate`, `Undo-SpoorContainment` |
| **Beheer** | VirusTotal-sleutel (enkel in het geheugen), clientpakket maken, pc's (de)registreren, testsuite draaien |

Drie keuzes die niet voor de hand liggen:

- **Lange acties draaien in een achtergrond-runspace**, niet op de UI-thread: anders bevriest het
  venster zodra je bv. op 6 pc's tegelijk verzamelt. Een `ConcurrentQueue` + `DispatcherTimer`
  (150 ms) brengt logregels en het resultaat terug naar de UI-thread — WPF-besturingselementen
  mogen namelijk enkel vanuit hun eigen thread aangeraakt worden.
- **De kluis wordt nooit vanuit een achtergrondthread ontgrendeld.** Een `Unlock-SecretStore`-prompt
  die in een achtergrondthread zou hangen, blijft onzichtbaar en onbereikbaar. De GUI vraagt het
  kluiswachtwoord daarom in een eigen `PasswordBox`-dialoog in de hoofdthread, vóór de actie start,
  en logt of toont het nooit. Elke actie met `ConfirmImpact High` krijgt bovendien eerst een
  bevestigingsdialoog die zegt wat er gebeurt en op welke pc's.
- **Het beheer-IP wijzigen in de configuratie gebeurt met een chirurgische tekstvervanging**
  (op basis van de AST van het `.psd1`-bestand), niet door de hele configuratie opnieuw weg te
  schrijven: zo blijven commentaar en opmaak van de rest van het bestand volledig behouden, en
  wordt er altijd eerst een back-up gemaakt.

PowerShell 7 (`pwsh`) start standaard in een MTA-thread, terwijl WPF een STA-thread nodig heeft;
`Show-SpoorConsole` herkent dat zelf en start het venster dan in een nieuwe STA-runspace.

## Beveiligingskeuzes

- **Nooit `-SkipCACheck`/`-SkipCNCheck`.** Verbindingen lopen altijd via HTTPS met een volledige
  certificaatcontrole; zonder die controle zou een aanvaller zich als een doel-pc kunnen
  voordoen (of omgekeerd).
- **Credentials nooit in platte tekst onderweg of op schijf.** Het wachtwoord van `spoor-admin`
  wordt met CMS (`Protect-/Unprotect-CmsMessage`) versleuteld met het beheercertificaat
  (`NonExportable`, enkel bruikbaar op de pc en het account waar het aangemaakt is) en bewaard
  in de SecretStore-kluis; het staat nooit in de configuratie of in Git.
- **Enkel een hash naar VirusTotal**, nooit een bestand: zie "VirusTotal-controle" hierboven.
- **Logs en foutmeldingen bevatten nooit geheimen.** Geen wachtwoord, geen API-sleutel, geen
  kluisinhoud — ook niet met `-Verbose` of in een gegooide fout. `Test-SpoorPrerequisite`
  controleert bv. enkel OF de VirusTotal-sleutel gezet is, nooit wat ze is.
- **Het bewijs zelf is alleen-lezen** (bestandsattributen) na het verzegelen; de hashes in
  `manifest.json`/`manifest.sha256` zijn het eigenlijke bewijs tegen wijzigingen, niet het
  bestandsattribuut zelf (dat is makkelijk weer af te zetten).
- **`LocalAccountTokenFilterPolicy = 1` is een bewust aanvaard risico.** Zonder domein filtert
  Windows ("remote UAC") de beheerrechten van een lokaal account weg zodra het via het netwerk
  aanmeldt, ook al is het lid van Administrators. Deze instelling schakelt dat uit voor **alle**
  lokale accounts op de doel-pc, niet enkel `spoor-admin`. Dat risico wordt beperkt door een
  apart account te gebruiken, de firewall enkel het IP-adres van de beheer-pc op poort 5986 toe
  te laten, en door `Uninstall-SpoorClient.ps1` de oorspronkelijke waarde exact terug te zetten.
- **Isolatie heeft een veiligheidsnet** (zie "Een pc in quarantaine zetten"): een geplande taak
  op de doel-pc draait de wijziging zelf terug als de beheer-pc niet binnen
  `Containment.ConfirmSeconds` bevestigt dat de pc nog bereikbaar is.

## Ontwerpkeuzes t.o.v. het voorstel

- **Thread jobs in plaats van één `Invoke-Command -ComputerName <lijst>`.** Elke pc heeft zijn
  eigen collector-volgorde, eigen tools die gekopieerd/opgeruimd worden en een eigen harde
  timeout per collector; dat past niet in één scriptblock dat alle pc's tegelijk zou delen.
  Thread jobs (`Start-ThreadJob`, zie "Parallel verzamelen") laten elke pc gewoon zijn volledige,
  ongewijzigde verzamel-logica doorlopen, N keer parallel, in plaats van die logica te
  herschrijven tot één gedeelde aanroep. Dat kostte wel een eigen oplossing voor voortgang
  (`Write-Progress` werkt niet zichtbaar vanuit een thread) en gelijktijdig loggen (een benoemde
  mutex), maar won aan betrouwbaarheid: één pc die om een onverwachte reden vastloopt, kan nooit
  de andere pc's meeslepen.
- **Een eigen, minimale HTML-generator in plaats van PSWriteHTML.** Het rapport hoort bij het
  bewijspakket: het moet offline kunnen opengaan, zonder dat Spoor zelf internettoegang nodig
  heeft om een module te installeren, en de bestaande `Content-Security-Policy`
  (`default-src 'none'`) staat geen externe bron toe — een module die zelf CDN-scripts of een
  eigen stylesheet-bestand verwacht, past daar niet bovenop zonder de CSP te verzwakken.
  `ConvertTo-Html` (ingebouwd) plus eigen, kleine helpers geven exact dezelfde controle over
  HTML-encodering en CSP die een los bewijsstuk nodig heeft, zonder een extra, niet-Spoor
  afhankelijkheid.
- **Kritiek vereist minstens 2 regels met Weight > 0.** Een signaal met gewicht 0 (bv. "dit
  bestand is nooit eerder gezien bij VirusTotal", op zich geen aanwijzing van iets fout) telde
  aanvankelijk gewoon mee als "een andere regel", waardoor elk al verdacht bestand dat toevallig
  onbekend was bij VirusTotal ten onrechte Kritiek werd. Kritiek telt nu enkel regels die ECHT
  iets zeggen; een gewicht-0-signaal blijft wel gewoon zichtbaar bij de bevinding (zie
  "VirusTotal-controle" hierboven).

## Tests draaien

```powershell
pwsh -NoProfile -File .\scripts\Invoke-SpoorTests.ps1

# Ook de integratietests: voeren de collectors echt uit op deze pc (enkele minuten).
# Een deel ervan draait enkel als administrator, en met Autoruns in config\Tools.
pwsh -NoProfile -File .\scripts\Invoke-SpoorTests.ps1 -IncludeIntegration
```

Dit draait PSScriptAnalyzer op `src/` en daarna alle Pester-tests in `tests/`, en geeft een
samenvatting. Het script sluit af met exitcode 1 zodra er iets faalt. De scripts in
`Environments/Workgroup/Client/` en de collectors worden daarnaast ook nog apart gecontroleerd
op compatibiliteit met Windows PowerShell 5.1 Desktop (`PSScriptAnalyzerSettings.Client.psd1`),
omdat die standalone op de doel-pc draaien, los van de PowerShell 7.2 van de module zelf.

## Bekende beperkingen

Getest met echte VM's (VirtualBox, werkgroep, Windows PowerShell 5.1 op de doel-pc's); dat
testen bracht deze beperkingen aan het licht die (nog) niet opgelost zijn:

- **WinRM start vertraagd na het opstarten van de doel-pc.** Vlak na een herstart kan
  `Register-SpoorClient`/`Test-SpoorConnection` de poort nog niet bereiken, ook al staat de pc
  al aan: de WinRM-dienst heeft na het opstarten nog even nodig. Wacht een minuut en probeer
  opnieuw.
- **Autoruns is de eerste keer per pc traag.** Autorunsc controleert bij elk bestand online of
  de uitgever nog vertrouwd is (bij Microsoft/VirusTotal); de eerste keer op een doel-pc kan dat
  merkbaar lang duren (en vereist internettoegang op die pc). Nadien is dat sneller, vermoedelijk
  door caching aan de kant van Autoruns zelf.
- **Quarantaine is nog niet getest op een echte VM.** De firewall-/geplande-taak-cmdlets zijn in
  de tests volledig gemockt; de echte test (met een tweede pc die PC-01 wel/niet meer kan
  bereiken) moet nog op VirtualBox-VM's gebeuren.
- **Windows 11 Pro is nog niet getest.** Enkel Windows 11 Home-VM's zijn tot nu toe doorlopen.

## Mogelijke uitbreidingen

- **Een domeinomgeving (Active Directory, Kerberos, GPO).** Het omgevingscontract
  (`src/Spoor/Environments/README.md`) is daar al op voorbereid: een nieuwe map
  `Environments/Domain/` met dezelfde functienamen (`New-SpoorDomainSession`, enz.) zou volstaan,
  zonder dat de kern, de collectors of de regels iets hoeven te weten van het verschil. Audits
  zouden daar via een GPO lopen in plaats van `Enable-SpoorLogging`'s lokaal beleid.
- **Windows 11 Pro grondig testen** (zie "Bekende beperkingen").
- **Meer collectors**, bv. geplande PowerShell-scriptblokken uit het Operationele logboek apart,
  WMI-persistentie, of browserextensies — telkens gewoon een nieuwe map onder `Collectors/`
  (zie [Collectors/README.md](src/Spoor/Collectors/README.md)), zonder iets aan de kern te
  wijzigen.
- **Meer regels**, bv. bekende LOLBins (`living-off-the-land`-binaries) met verdachte argumenten,
  of een regel die meerdere mislukte aanmeldingen gevolgd door een geslaagde aanmelding herkent.

## Status

Deel 13 – GUI: klaar (branch deel-13)
