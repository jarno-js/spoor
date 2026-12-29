@{
    Id               = 'C5'
    Name             = 'Network'
    DisplayName      = 'Netwerk'
    Description      = 'TCP- en UDP-verbindingen/luisterpoorten, gekoppeld aan het proces, met Spoor''s eigen WinRM-verbinding apart gemarkeerd.'
    # Heel vluchtig, net als processen: een verbinding kan elk moment sluiten. Net na de
    # processen (Order 10), zodat het bijbehorende proces nog bestaat op het moment van lezen.
    Order            = 20
    # Zonder adminrechten is het pad van een proces van een ANDERE gebruiker niet zichtbaar
    # (zelfde reden als Processes); de verbindingen zelf zijn dat overigens wel.
    RequiresAdmin    = $true
    # Enkel een paar snelle cmdlets (geen hashes, geen events over dagen): ruim voldoende,
    # ook op een pc met duizenden verbindingen.
    TimeoutSeconds   = 120
    Version          = '1.0.0'
    DefaultOptions   = @{
        IncludeListening = $true  # TCP-verbindingen in State Listen meenemen
        IncludeUdp       = $true  # UDP-eindpunten (altijd "luisterend") meenemen
    }
    ReportProperties = @('Protocol', 'Direction', 'LocalAddress', 'LocalPort', 'RemoteAddress', 'RemotePort', 'ProcessName', 'State')
    ReportMaxRows    = 100
    # Deel 12: voor de tijdlijn (Get-SpoorTimeline). ProcessCreated is UTC (zie Collect.ps1).
    TimelineProperties = @(
        @{ Property = 'ProcessCreated'; Label = 'Verbinding (proces gestart)'; SummaryProperty = 'ProcessName' }
    )
    # Geen BaselineKeyProperty: verbindingen zijn, net als processen, een momentopname, geen
    # stabiele TOESTAND om mee te vergelijken (zie Collectors/Events/Collector.psd1 voor
    # dezelfde redenering).
}
