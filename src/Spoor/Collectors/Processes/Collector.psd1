@{
    Id               = 'C1'
    Name             = 'Processes'
    DisplayName      = 'Processen'
    Description      = 'Draaiende processen met ouderproces, command line, eigenaar, SHA256-hash en digitale handtekening.'
    # Heel vluchtig: een proces dat stopt, is voorgoed weg uit het geheugen. Dus eerst verzamelen.
    Order            = 10
    # Zonder adminrechten zijn command lines en eigenaars van andere gebruikers niet zichtbaar
    RequiresAdmin    = $true
    Version          = '1.1.0'
    DefaultOptions   = @{
        IncludeHashes     = $true  # SHA256 van elk programmabestand
        IncludeSignatures = $true  # digitale handtekening van elk programmabestand
        IncludeOwner      = $true  # gebruiker waaronder het proces draait
    }
    # De command line als laatste: die is vaak lang en krijgt zo de resterende breedte
    ReportProperties = @('ProcessId', 'ParentName', 'Name', 'Owner', 'ExecutablePath', 'SignatureStatus', 'Signer', 'CommandLine')
    ReportMaxRows    = 50
    # Deel 12: voor de tijdlijn (Get-SpoorTimeline). CreationDate is UTC (zie Collect.ps1).
    TimelineProperties = @(
        @{ Property = 'CreationDate'; Label = 'Proces gestart'; SummaryProperty = 'Name' }
    )
}
