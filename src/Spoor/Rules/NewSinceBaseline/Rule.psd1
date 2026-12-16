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
        NewAccountWeight       = 2
        NewAdminWeight         = 4
        OtherGroupMemberWeight = 1
    }
}
