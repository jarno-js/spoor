@{
    Id                     = 'R2'
    Name                   = 'NewSinceBaseline'
    DisplayName            = 'Nieuw sinds de baseline'
    Description            = 'Een autostart, account of groepslid dat er in de baseline nog niet was, of een autostart die nu iets anders start.'
    RequiredCollectors     = @('Autostarts', 'Accounts')
    RequiredCollectorsMode = 'Any'
    UsesBaseline           = $true
    # Geplande taken, diensten, accounts manipuleren, andere autostarts en nieuwe accounts.
    # Elk signaal krijgt enkel de techniek die erbij past.
    MitreAttack            = @('T1053', 'T1543', 'T1098', 'T1547', 'T1136')
    Recommendation         = 'Vraag na of iemand dit bewust geïnstalleerd of gewijzigd heeft (programma, update, nieuwe collega). Is het in orde, neem dan een nieuwe baseline.'
    DefaultWeight          = 2
    Version                = '1.0.0'
    DefaultOptions         = @{
        NewAutostartWeight     = 2
        # Zwaarder: een vertrouwde naam die iets anders start, is een klassieke manier om niet op te vallen
        ChangedAutostartWeight = 3
        # Een gewijzigde autostart waarbij het bestand voor EN na de wijziging geldig ondertekend
        # is door een vertrouwde uitgever, en de argumenten (los van het pad) gelijk bleven: dat
        # is typisch een update door die uitgever (bv. Defender-definities), geen aanvaller. Toch
        # een signaal (Info, geen stilte): een onderzoeker ziet dan nog steeds WAT er precies
        # veranderd is.
        TrustedUpdateWeight    = 0
        # Een NIEUWE autostart van een vertrouwde uitgever blijft wel een signaal: een aanvaller
        # kan een ondertekend Microsoft-programma misbruiken met eigen argumenten. Wel lichter.
        TrustedNewWeight       = 1
        NewAccountWeight       = 2
        NewAdminWeight         = 4
        OtherGroupMemberWeight = 1
    }
}
