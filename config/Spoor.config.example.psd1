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
        Enabled = @('System', 'Processes', 'Autostarts', 'Accounts')

        # Optioneel: instellingen per collector. Enkel wat je hier zet, wijkt af van de standaardwaarden
        # (DefaultOptions in Collector.psd1). Hashes uitzetten maakt het verzamelen bv. sneller.
        Options = @{
            Processes = @{ IncludeHashes = $true }
        }
    }

    # Welke detectieregels ingeschakeld zijn. Namen verwijzen naar bestanden in src/Spoor/Rules/.
    # Wordt pas effectief gebruikt in een later deel.
    Rules          = @{ Enabled = @() }

    # Uitzonderingen die de analyse als goedaardig mag beschouwen (later gebruikt door de regels).
    Allowlist      = @{
        Publishers = @('Discord Inc.')  # Vertrouwde digitale handtekening-uitgevers
        Paths      = @()                # Vertrouwde bestandspaden (volledig of met wildcards)
        Hashes     = @()                # Vertrouwde SHA256-hashes van bestanden
    }

    # Welke poorten als normaal beschouwd worden (later gebruikt door netwerkregels).
    AllowedPorts   = @{
        Global     = @(53, 80, 443)                        # Poorten die voor elk proces toegelaten zijn
        PerProcess = @{ 'Teams.exe' = @(3478, 3479, 3480, 3481) }  # Extra poorten die enkel voor dit specifieke proces toegelaten zijn
    }

    # Instellingen voor de logging van Spoor zelf (niet de verzamelde sporen).
    Logging        = @{
        Level         = 'Info'              # Minimumniveau dat gelogd wordt: Debug, Verbose, Info, Warning of Error
        Path          = '.\Output\Logs'      # Map voor logbestanden, relatief ten opzichte van dit configbestand
        RetentionDays = 30                   # Aantal dagen dat oude logbestanden bewaard blijven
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
    }

    # Optioneel: de SecretManagement-kluis waarin de wachtwoorden van de doel-pc's versleuteld
    # bewaard worden. Hier staat enkel de NAAM van de kluis, nooit een wachtwoord.
    Secrets        = @{
        VaultName = 'Spoor'  # 'Spoor' is ook de standaardwaarde als deze sleutel ontbreekt
    }

    # Instellingen voor de (optionele) VirusTotal-verrijking van gevonden bestanden/hashes.
    VirusTotal     = @{
        ApiKeyEnvVar      = 'SPOOR_VT_APIKEY'  # Naam van de omgevingsvariabele die de API-sleutel bevat (nooit de sleutel zelf in deze config!)
        RequestsPerMinute = 4                  # Snelheidslimiet om de gratis VirusTotal-API niet te overschrijden
    }
}
