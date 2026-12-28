@{
    Id                 = 'R4'
    Name               = 'UnusualPort'
    DisplayName        = 'Niet-toegelaten poort'
    Description        = 'Een uitgaande verbinding naar, of een luisterende poort op, een poort die niet in AllowedPorts staat.'
    RequiredCollectors = @('Network')
    # T1571: Non-Standard Port
    MitreAttack        = @('T1571')
    Recommendation     = 'Ga na welk programma dit is en waarom het die poort gebruikt. Hoort dat zo (bv. een nieuwe dienst, een update), vul dan AllowedPorts (globaal of per proces) aan. Is het onverklaarbaar, behandel een luisterende poort als een mogelijke achterdeur.'
    DefaultWeight      = 2
    Version            = '1.0.0'
    DefaultOptions     = @{
        OutboundWeight          = 2
        ListenWeight            = 2
        # Een niet-toegelaten uitgaande verbinding naar een PUBLIEK adres weegt zwaarder dan
        # naar een ander toestel in hetzelfde (interne) netwerk.
        PublicRemoteExtraWeight = 1
        # Windows zelf heeft tientallen programma's die op allerlei poorten verbinden/luisteren
        # (Updates, telemetrie, ...): dat is voor Spoor geen incident-signaal.
        IgnoreProcessPaths      = @('C:\Windows\*')
        IgnoreLoopback          = $true
    }
}
