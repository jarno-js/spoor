@{
    Id                 = 'R3'
    Name               = 'EventLogCleared'
    DisplayName        = 'Logboek gewist'
    Description        = 'Het Security- of System-logboek is gewist (1102/104), of een audit-subcategorie die Spoor verwacht staat uit.'
    RequiredCollectors = @('Events')
    # T1070.001: Indicator Removal: Clear Windows Event Logs
    MitreAttack        = @('T1070.001')
    Recommendation     = 'Vraag na wie en waarom het logboek gewist heeft. Is dat niet te verklaren, behandel dit dan als een actief incident: een aanvaller die zijn sporen wist, is meestal nog niet klaar. Zet ontbrekende auditing terug aan met Enable-SpoorLogging.'
    DefaultWeight      = 4
    Version            = '1.0.0'
    DefaultOptions     = @{
        # Dezelfde zes subcategorieën als Get-SpoorAuditSetting (Private/), hier ONAFHANKELIJK
        # gedupliceerd: een regel mag geen functies van Spoor aanroepen (zie Rules/README.md),
        # dus kan dit niet naar één plaats verwijzen. Enkel de GUID's doen er echt toe (die zijn
        # taalonafhankelijk); de namen zijn hier enkel voor een leesbare titel.
        RequiredAuditSubcategories = @(
            @{ Guid = '{0CCE9215-69AE-11D9-BED3-505054503030}'; Name = 'Aanmelden/afmelden' }
            @{ Guid = '{0CCE9235-69AE-11D9-BED3-505054503030}'; Name = 'Accountbeheer' }
            @{ Guid = '{0CCE9237-69AE-11D9-BED3-505054503030}'; Name = 'Groepsbeheer' }
            @{ Guid = '{0CCE922B-69AE-11D9-BED3-505054503030}'; Name = 'Procesaanmaak' }
            @{ Guid = '{0CCE9227-69AE-11D9-BED3-505054503030}'; Name = 'Overige objecttoegang' }
            @{ Guid = '{0CCE9211-69AE-11D9-BED3-505054503030}'; Name = 'Beveiligingssysteemuitbreiding' }
        )
    }
}
