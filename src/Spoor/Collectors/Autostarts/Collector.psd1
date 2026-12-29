@{
    Id                        = 'C2'
    Name                      = 'Autostarts'
    DisplayName               = 'Autostarts'
    Description               = 'Programma''s die automatisch starten: diensten, geplande taken, Run-sleutels, Startup-mappen en (met Autoruns) tientallen andere plaatsen.'
    # Staat op schijf en in het register, dus weinig vluchtig. Wel voor de systeemgegevens.
    Order                     = 30
    # Zonder adminrechten zijn o.a. taken en registersleutels van andere gebruikers niet zichtbaar
    RequiresAdmin             = $true
    Version                   = '1.0.0'
    DefaultOptions            = @{
        Mode = 'Auto'  # Auto = Autoruns als het er is, anders ingebouwd; 'Autoruns' of 'Builtin' om te forceren
    }
    OptionalTools             = @('autorunsc64.exe')
    # Met Builtin is de tool nergens voor nodig, dus ook niet naar de doel-pc kopiëren
    SkipToolsWhen             = @{ Mode = 'Builtin' }
    BaselineKeyProperty       = 'Key'
    # LastModified staat er bewust NIET bij: wat telt, is of de INHOUD (Sha256) veranderd is
    BaselineCompareProperties = @('ImagePath', 'LaunchString', 'Sha256', 'Enabled', 'Signer')
    # Autoruns kent veel meer plaatsen dan Builtin. Die twee vergelijken zou meer dan duizend
    # schijnverschillen geven.
    BaselineSourceProperty    = 'Source'
    ReportProperties          = @('Category', 'Entry', 'ImagePath', 'LaunchString', 'Enabled', 'SignatureStatus', 'Signer', 'Location')
    ReportMaxRows             = 50
    # Deel 12: voor de tijdlijn (Get-SpoorTimeline). LastModified ontbreekt soms (zie Evaluate.ps1
    # van R1/R2); zo'n item wordt dan gewoon overgeslagen in de tijdlijn.
    TimelineProperties        = @(
        @{ Property = 'LastModified'; Label = 'Bestand gewijzigd'; SummaryProperty = 'Entry' }
    )
}
