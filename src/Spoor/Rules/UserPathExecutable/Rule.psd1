@{
    Id                     = 'R1'
    Name                   = 'UserPathExecutable'
    DisplayName            = 'Programma in een gebruikersmap'
    Description            = 'Een proces of autostart uit AppData, Temp, Downloads of Public, zonder handtekening van een vertrouwde uitgever.'
    RequiredCollectors     = @('Processes', 'Autostarts')
    # Elk van beide is op zich al nuttig
    RequiredCollectorsMode = 'Any'
    UsesBaseline           = $false
    # Masquerading: malware die zich voordoet als een gewoon programma
    MitreAttack            = @('T1036')
    Recommendation         = 'Ga na waar het bestand vandaan komt en of de gebruiker het zelf installeerde. Zoek de SHA-256-hash op, en bewaar een kopie voor je iets verwijdert.'
    DefaultWeight          = 3
    Version                = '1.0.0'
    DefaultOptions         = @{
        # Mappen waar een gewone gebruiker, en dus ook malware zonder adminrechten, mag schrijven
        SuspiciousPaths          = @('*\AppData\*', '*\Temp\*', '*\Downloads\*', 'C:\Users\Public\*')
        UnsignedWeight           = 3
        UntrustedPublisherWeight = 1
        # Lichter dan UnsignedWeight: een AUTOSTART die naar een ontbrekend bestand verwijst is
        # vaak gewoon een restant van een verwijderd/ge-update programma, geen aanvaller die zijn
        # spoor probeert te verbergen. De handtekening kan hier sowieso niet gecontroleerd worden.
        MissingFileWeight        = 1
    }
}
