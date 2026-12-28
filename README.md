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
- **Regels** (`src/Spoor/Rules/`): één map per detectieregel, automatisch ontdekt. Zie
  [Rules/README.md](src/Spoor/Rules/README.md) om er zelf een toe te voegen.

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

## Logging aanzetten (lokaal beleid)

Standaard staan belangrijke audits (aanmeldingen, procesaanmaak, geplande taken, ...) niet of
nauwelijks aan op Windows: zonder dat is er bij een incident geen bewijs. `Enable-SpoorLogging`
zet dat recht, per pc, via **lokaal beleid**: `auditpol.exe`, twee registersleutels
(`ProcessCreationIncludeCmdLine_Enabled`, Script Block Logging) en de maximale grootte van het
Security-logboek (`wevtutil`). Dat werkt ook op **Windows Home**, die geen Local Security
Policy (`secpol.msc`) of Local Group Policy (`gpedit.msc`) heeft: de onderliggende mechanismes
bestaan daar wel, enkel de MMC-snap-ins ontbreken. Zie de WHY-uitleg in
[Remote/SpoorWorkgroupLoggingAction.ps1](src/Spoor/Environments/Workgroup/Remote/SpoorWorkgroupLoggingAction.ps1).

```powershell
# Status bekijken (leest enkel)
Get-SpoorLoggingStatus

# Aanzetten, met -WhatIf om eerst te zien wat er zou wijzigen (per instelling, per pc)
Enable-SpoorLogging -WhatIf
Enable-SpoorLogging

# Terugdraaien naar exact de staat van voor de eerste Enable-SpoorLogging (vraagt bevestiging)
Disable-SpoorLogging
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
bent (geen `wevtutil cl`, geen `Clear-EventLog`): regel R3 hieronder test dat enkel met
testdata, nooit op een echte pc.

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

### Parallel verzamelen (meerdere pc's)

Meerdere pc's worden PARALLEL verzameld (thread jobs, hoogstens `Connection.ThrottleLimit`
tegelijk, standaard 4): op een VM duurde één pc tot 16 minuten, dus bij meerdere pc's na
elkaar zou dat zich gewoon optellen. `-Local` blijft enkelvoudig (één pc, geen remoting, dus
geen threads nodig).

Bewust **geen** `Invoke-Command -ComputerName <lijst>`: elke pc heeft zijn eigen
collector-volgorde, eigen tools die gekopieerd/opgeruimd worden en een eigen harde timeout per
collector (zie `Invoke-SpoorComputerCollection`); dat past niet in één scriptblock dat alle
pc's tegelijk zou delen. Thread jobs laten elke pc gewoon zijn volledige, ongewijzigde
verzamel-logica doorlopen, N keer parallel, in plaats van die logica te herschrijven tot één
gedeelde aanroep.

Terwijl het verzamelen bezig is, toont de hoofdthread per pc de status (Wachten/Bezig/Klaar/
Fout) met verstreken tijd: `Write-Progress` heeft namelijk geen zichtbaar effect als het
vanuit een thread aangeroepen wordt. Credentials worden voor alle pc's in ÉÉN keer, in de
hoofdthread, uit de kluis gehaald (nooit vanuit een thread: een wachtwoordprompt van
SecretStore zou daar onzichtbaar blijven hangen), en het logbestand is veilig voor
gelijktijdig schrijven (een benoemde mutex rond elke regel).

Verhoog `Connection.ThrottleLimit` (1 t/m 16) voorzichtig: meer pc's tegelijk is sneller, maar
belast de beheer-pc (geheugen, netwerkverbindingen) en de doel-pc's meer.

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
`<PC>\baseline-diff.json`, dat mee verzegeld wordt. Een verschil is nog geen aanval: ook
updates en nieuwe programma's geven verschillen.

- In `<Output.Path>\Baselines\<PC>.json` staat naar welke run de baseline verwijst, met de hash
  van het manifest. **Verwijder die run dus niet**, en noteer ook deze hash apart.
- Is de baseline gewijzigd, dan weigert Spoor ze te gebruiken.
- Een baseline met Autoruns wordt niet vergeleken met een run zonder (of omgekeerd). Neem een
  nieuwe baseline nadat je de tool geïnstalleerd hebt.

## Analyseren en de allowlist

`Invoke-SpoorCollection` beoordeelt de sporen automatisch met de regels uit `Rules.Enabled`
(niet met `-NoAnalysis`). Elke regel geeft signalen; signalen over hetzelfde bestand of account
worden samen één bevinding:

| Niveau | Wanneer |
|--------|---------|
| Kritiek | minstens `Analysis.CriticalMinRules` (2) **verschillende** regels wijzen hetzelfde aan |
| Waarschuwing | één regel, met een score vanaf `Analysis.WarningMinWeight` (1) |
| Info | een lagere score |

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

### Toegelaten poorten

Regel R4 (`UnusualPort`) vergelijkt elke niet-toegelaten uitgaande verbinding of luisterende
poort (collector `Network`) met `AllowedPorts` in de configuratie:

```powershell
AllowedPorts = @{
    Global     = @(53, 80, 123, 443, 5986)            # voor elk proces toegelaten
    PerProcess = @{ 'Teams.exe' = @(3478, 3479, 3480, 3481) }  # enkel voor dit proces
}
```

Procesnamen zijn niet hoofdlettergevoelig. Een niet-toegelaten **uitgaande** verbinding kan
command-and-control zijn; een niet-toegelaten **luisterende** poort kan een achterdeur zijn
die iemand zelf opende, en weegt daarom zwaarder. Vul de lijst aan zodra iets legitiems een
melding geeft, in plaats van de regel uit te schakelen.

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
Kritiek (twee verschillende regels over hetzelfde bestand). Staat VirusTotal het bestand niet,
dan verschijnt enkel het resultaat in het rapport ("VirusTotal: 0/70"), zonder het bestand
zwaarder te laten wegen. Is de hash onbekend bij VirusTotal (nooit gezien), dan geeft dat ook een
signaal, maar met gewicht 0: louter informatief ("zeldzaam of nieuw bestand"), het blijft bij de
bevinding staan maar telt niet mee voor Kritiek (dat vereist regels die ECHT iets zeggen).

```powershell
Invoke-SpoorCollection -NoVirusTotal      # of Invoke-SpoorAnalysis -NoVirusTotal
Get-SpoorVirusTotalReport -Sha256 '<64 hex-tekens>'   # handmatig, voor één hash
Get-SpoorVirusTotalReport -Path 'C:\Verdacht\x.exe'   # berekent de hash lokaal, uploadt niets
```

Zonder sleutel, zonder internet, bij een timeout of bij de daglimiet wordt de controle gewoon
overgeslagen (zichtbaar in het rapport, met de reden); de rest van de analyse gaat altijd door.
Resultaten komen in `<Output.Path>\Cache\virustotal.json` (hash -> resultaat), zodat hetzelfde
bestand niet telkens opnieuw opgevraagd wordt.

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

# Ook de integratietests: voeren de collectors echt uit op deze pc (enkele minuten).
# Een deel ervan draait enkel als administrator, en met Autoruns in config\Tools.
pwsh -NoProfile -File .\scripts\Invoke-SpoorTests.ps1 -IncludeIntegration
```

Dit draait PSScriptAnalyzer op `src/` en daarna alle Pester-tests in `tests/`, en geeft
een samenvatting. Het script sluit af met exitcode 1 zodra er iets faalt. De scripts in
`Environments/Workgroup/Client/` en de collectors worden daarnaast ook nog apart gecontroleerd op
compatibiliteit met Windows PowerShell 5.1 Desktop (`PSScriptAnalyzerSettings.Client.psd1`),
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
- **Quarantaine (deel 11) is nog niet getest op een echte VM.** De firewall-/geplande-taak-
  cmdlets zijn in de tests volledig gemockt; de echte test (met een tweede pc die PC-01 wel/niet
  meer kan bereiken) moet nog op VirtualBox-VM's gebeuren.
- **Windows 11 Pro is nog niet getest.** Deel 2 t/m 7 zijn enkel getest op Windows 11 Home-VM's.
  Test-SpoorClientPrerequisite herkent Pro al wel (Edition), maar het volledige traject is er
  nog niet mee doorlopen.

## Status

Deel 1 – fundament: klaar.
Deel 2 – omgevingscontract + client-installatie: klaar.
Deel 3 – registratie + verbinding: klaar (branch deel-3, nog te testen op VM's).
Deel 4 – collector-systeem + C1, C6: klaar (branch deel-4).
Deel 5 – bewijspakket + eenvoudig rapport: klaar (branch deel-5).
Deel 6 – Autostarts, Accounts, baseline: klaar (branch deel-6).
Deel 7 – regelsysteem, allowlist, R1, R2: klaar (branch deel-7).
Deel 8 – Events, logging, R3: klaar (branch deel-8).
Deel 9 – parallel, C5, R4: klaar (branch deel-9).
Deel 10 – VirusTotal: klaar (branch deel-10).
Deel 11 – quarantaine: klaar (branch deel-11).
