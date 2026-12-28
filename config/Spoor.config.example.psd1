@{
    # Welke omgeving gebruikt wordt om verbinding te maken met de computers.
    # Moet overeenkomen met een mapnaam onder src/Spoor/Environments/ (bv. 'Workgroup').
    Environment    = 'Workgroup'

    # De beheer-pc van waaraf Spoor wordt uitgevoerd.
    ManagementHost = @{
        IPAddress = '192.168.1.10'  # IPv4-adres van de beheer-pc, gebruikt door collectors/omgeving voor terugkoppeling
    }

    # De computers waarop sporen verzameld worden.
    Computers      = @(
        @{ Name = 'PC-01'; Role = 'Bureau' }  # Name = NetBIOS-naam (max. 15 tekens), Role = vrij omschrijvende rol
        @{ Name = 'PC-02'; Role = 'Kassa' }
    )

    # Welke sporen verzameld worden. Elke naam is een map in src/Spoor/Collectors/ (zie de README daar).
    # De volgorde hier maakt niet uit: Spoor verzamelt altijd het meest vluchtige eerst.
    Collectors     = @{
        Enabled = @('System', 'Processes', 'Network', 'Autostarts', 'Accounts', 'Events')

        # Optioneel: instellingen per collector. Enkel wat je hier zet, wijkt af van de standaardwaarden
        # (DefaultOptions in Collector.psd1). Hashes uitzetten maakt het verzamelen bv. sneller.
        Options = @{
            Processes = @{ IncludeHashes = $true }
        }
    }

    # Welke detectieregels ingeschakeld zijn. Elke naam is een map in src/Spoor/Rules/ (zie de README daar).
    Rules          = @{
        Enabled = @('UserPathExecutable', 'NewSinceBaseline', 'EventLogCleared', 'UnusualPort')

        # Optioneel: instellingen per regel. Enkel wat je hier zet, wijkt af van DefaultOptions in Rule.psd1.
        Options = @{
            UserPathExecutable = @{ UnsignedWeight = 3 }
        }
    }

    # Optioneel: hoe signalen tot een bevinding gecombineerd worden.
    Analysis       = @{
        CriticalMinRules = 2  # Zoveel VERSCHILLENDE regels over hetzelfde onderwerp = Kritiek
        WarningMinWeight = 1  # Vanaf deze score is een bevinding een Waarschuwing, daaronder Info

        # Optioneel: hoe een VirusTotal-resultaat (deel 10) meetelt. Een bestand dat ook door
        # VirusTotal als kwaadaardig herkend wordt, telt als een EXTRA, onafhankelijke regel
        # (RuleId 'VT'): samen met bv. R1 over hetzelfde bestand wordt dat dus Kritiek.
        VirusTotal = @{
            MaliciousThreshold = 3  # Vanaf zoveel antivirusprogramma's: MaliciousWeight
            MaliciousWeight    = 5  # Gewicht bij minstens MaliciousThreshold "kwaadaardig"
            LowDetectionWeight = 2  # Gewicht bij 1-2 "kwaadaardig" of minstens 1 "verdacht"
        }
    }

    # Optioneel: uitgevers waarvan een GELDIG ondertekend programma ook in een gebruikersmap (AppData) geen
    # melding geeft. Vul aan met wat bij jou normaal is. De naam moet exact die in de handtekening zijn.
    TrustedPublishers = @(
        'Microsoft Corporation'
        'Microsoft Windows'
        'Google LLC'
        'Mozilla Corporation'
        'Discord Inc.'
        'Spotify AB'
        'Zoom Video Communications, Inc.'
    )

    # Optioneel: uitzonderingen. Een melding die overeenkomt, wordt onderdrukt, maar blijft in het rapport
    # staan onder "Onderdrukte meldingen". Een reden (Reason) is verplicht.
    #   Publisher = de uitgever; telt enkel bij een geldige handtekening
    #   Sha256    = exact dit bestand; het veiligst, maar na elke update opnieuw nodig
    #   Path      = een pad, * en ? mogen. Let op: in een map waar een gebruiker mag schrijven, kan ook
    #               malware zich daar zetten. Kies dus liever Publisher of Sha256.
    #   Rules     = optioneel: enkel voor deze regels (Id), bv. @('R1')
    Allowlist      = @(
        @{ Publisher = 'Discord Inc.'; Reason = 'Chatprogramma, staat in AppData en werkt zichzelf bij' }
        # @{ Path = 'C:\Users\*\AppData\Local\Programs\Microsoft VS Code\*'; Reason = 'Editor'; Rules = @('R1') }
    )

    # Welke poorten als normaal beschouwd worden. Gebruikt door regel R4 (UnusualPort): een
    # uitgaande verbinding of luisterende poort die hier niet in staat, geeft een signaal.
    # Procesnamen zijn niet hoofdlettergevoelig.
    AllowedPorts   = @{
        Global     = @(53, 80, 123, 443, 5986)                      # DNS, HTTP(S), NTP, WinRM-HTTPS: voor elk proces toegelaten
        PerProcess = @{ 'Teams.exe' = @(3478, 3479, 3480, 3481) }  # Extra poorten die enkel voor dit specifieke proces toegelaten zijn
    }

    # Instellingen voor de logging van Spoor zelf (niet de verzamelde sporen).
    Logging        = @{
        Level         = 'Info'              # Minimumniveau dat gelogd wordt: Debug, Verbose, Info, Warning of Error
        Path          = '.\Output\Logs'      # Map voor logbestanden, relatief ten opzichte van dit configbestand
        RetentionDays = 30                   # Aantal dagen dat oude logbestanden bewaard blijven

        # Optioneel: wat Enable-/Disable-/Get-SpoorLogging op elke pc als "gewenst" beschouwt
        # (zie Environments/README.md en Get-SpoorAuditSetting). Enkel wat je hier zet, wijkt af
        # van de standaardwaarden; laat deze sleutel gewoon weg om overal de standaardwaarden te
        # gebruiken. De GUID's zijn de taalonafhankelijke auditpol-subcategorieën (de NAMEN
        # worden vertaald op een niet-Engelse Windows, de GUID's nooit).
        Audit = @{
            Subcategories                       = @(
                @{ Guid = '{0CCE9215-69AE-11D9-BED3-505054503030}'; Name = 'Logon'; Success = $true; Failure = $true }
                @{ Guid = '{0CCE9235-69AE-11D9-BED3-505054503030}'; Name = 'User Account Management'; Success = $true; Failure = $true }
                @{ Guid = '{0CCE9237-69AE-11D9-BED3-505054503030}'; Name = 'Security Group Management'; Success = $true; Failure = $true }
                @{ Guid = '{0CCE922B-69AE-11D9-BED3-505054503030}'; Name = 'Process Creation'; Success = $true; Failure = $false }
                @{ Guid = '{0CCE9227-69AE-11D9-BED3-505054503030}'; Name = 'Other Object Access Events'; Success = $true; Failure = $true }
                @{ Guid = '{0CCE9211-69AE-11D9-BED3-505054503030}'; Name = 'Security System Extension'; Success = $true; Failure = $true }
            )
            IncludeCommandLineInProcessCreation = $true   # Volledige opdrachtregel in gebeurtenis 4688
            EnableScriptBlockLogging             = $true  # Elk uitgevoerd PowerShell-scriptblok loggen (4104)
            SecurityLogMaxSizeMB                 = 256     # Minimum; Spoor verkleint het logboek NOOIT
        }
    }

    # Waar verzamelde sporen, bewijspakketten en rapporten terechtkomen.
    Output         = @{
        # Basismap voor uitvoer, relatief ten opzichte van dit configbestand. De registraties
        # van de doel-pc's (zonder wachtwoorden) komen in de submap Clients\.
        Path = '.\Output'
    }

    # Optioneel: externe programma's die sommige collectors gebruiken (bv. Sysinternals Autoruns).
    # Download ze met Install-SpoorTool. Ze staan niet in Git, want ze mogen niet herverdeeld worden.
    Tools          = @{
        Path = '.\Tools'  # Relatief ten opzichte van dit configbestand; ook de standaardwaarde
    }

    # Optioneel: hoe lang Spoor wacht op een doel-pc, in seconden (1 t/m 3600).
    Connection     = @{
        OpenTimeoutSeconds      = 15   # Openen van de sessie: kort, zodat een pc die uit staat snel opgegeven wordt
        OperationTimeoutSeconds = 600  # Een bewerking in de sessie: lang, want een collector mag minuten duren
        # Hoeveel pc's tegelijk verzameld worden (1 t/m 16). Hoger is sneller bij veel pc's,
        # maar belast de beheer-pc (geheugen, netwerk) en de doel-pc's meer. Zie README.md.
        ThrottleLimit           = 4
    }

    # Optioneel: de SecretManagement-kluis waarin de wachtwoorden van de doel-pc's versleuteld
    # bewaard worden. Hier staat enkel de NAAM van de kluis, nooit een wachtwoord.
    Secrets        = @{
        VaultName = 'Spoor'  # 'Spoor' is ook de standaardwaarde als deze sleutel ontbreekt
    }

    # Optioneel: het lokale account dat Initialize-SpoorClient.ps1 op elke doel-pc aanmaakt om op
    # afstand te werken. Zijn eigen aanmelding laat ook sporen na (bv. zijn profielmap, een
    # OneDrive-autostart die erbij hoort); de analyse onderdrukt die EIGEN voetafdruk apart,
    # zichtbaar als 'Spoor-voetafdruk' in de onderdrukte meldingen, niet stilzwijgend. Ook te
    # overschrijven via de omgevingsvariabele SPOOR_ACCOUNT_NAME (die gaat voor op deze sleutel).
    SpoorAccount   = @{
        Name = 'spoor-admin'  # 'spoor-admin' is ook de standaardwaarde als dit alles ontbreekt
    }

    # Optioneel: instellingen voor het isoleren van een pc van het netwerk (deel 11,
    # Invoke-SpoorContainment). Enkel het IP-adres van de beheer-pc (ManagementHost.IPAddress)
    # blijft toegelaten; de rest wordt geblokkeerd met firewallregels.
    Containment    = @{
        AllowDhcp      = $true  # DHCP (UDP 67/68) blijft toegelaten, anders verliest de geïsoleerde pc na verloop van tijd haar eigen IP-adres
        ConfirmSeconds = 120    # Veiligheidsnet: na zoveel seconden draait de doel-pc de isolatie zelf terug als de beheer-pc ze niet bevestigd heeft
    }

    # Instellingen voor de (optionele) VirusTotal-controle van verdachte bestanden (deel 10).
    # De API-SLEUTEL ZELF staat hier bewust NOOIT in: enkel de NAAM van de omgevingsvariabele
    # waarin ze staat (ApiKeyEnvVar). Dit bestand kan in Git belanden of gedeeld worden; de
    # sleutel zelf nooit. Spoor leest de sleutel enkel uit die omgevingsvariabele en logt ze
    # nooit (ook niet in een foutmelding of met -Verbose).
    VirusTotal     = @{
        Enabled           = $true                # Op $false: geen enkele VirusTotal-aanvraag, de rest van de analyse werkt gewoon door
        ApiKeyEnvVar      = 'SPOOR_VT_APIKEY'     # Naam van de omgevingsvariabele met de API-sleutel
        RequestsPerMinute = 4                     # Snelheidslimiet (glijdend venster) om de gratis API niet te overschrijden
        DailyLimit        = 500                   # Hoogstens zoveel aanvragen per dag (teller in <Output.Path>\Cache)
        CacheDays         = 7                     # Zolang blijft een GEVONDEN resultaat geldig in de cache
        NotFoundCacheDays = 1                     # Zolang blijft een ONBEKEND resultaat geldig (korter: kan snel veranderen)
        TimeoutSeconds    = 20                    # Hoogstens zolang wachten op een antwoord van VirusTotal
    }
}
