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
| `Register`          | Registreert een doel-pc op de beheer-pc na de onboarding             | Deel 3 |
| `NewSession`        | Maakt een (remote) sessie naar een geregistreerde doel-pc             | Deel 3 |
| `TestConnection`    | Controleert of een doel-pc bereikbaar en correct geconfigureerd is    | Deel 3 |

Een nieuwe operatie toevoegen gebeurt in twee stappen: een sleutel toevoegen aan de
mapping-hashtable in `Get-SpoorEnvironmentCommand`, en de bijbehorende functie
`<Werkwoord>-Spoor<Naam><Ding>` schrijven in elke omgeving die de operatie ondersteunt.
