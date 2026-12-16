@{
    Id               = 'C2'
    Name             = 'Autostarts'
    DisplayName      = 'Autostarts'
    Description      = 'Programma''s die automatisch starten: diensten, geplande taken, Run-sleutels, Startup-mappen en (met Autoruns) tientallen andere plaatsen.'
    # Staat op schijf en in het register, dus weinig vluchtig. Wel voor de systeemgegevens.
    Order            = 30
    # Zonder adminrechten zijn o.a. taken en registersleutels van andere gebruikers niet zichtbaar
    RequiresAdmin    = $true
    Version          = '1.0.0'
    DefaultOptions   = @{
        Mode = 'Auto'  # Auto = Autoruns als het er is, anders ingebouwd; 'Autoruns' of 'Builtin' om te forceren
    }
    OptionalTools    = @('autorunsc64.exe')
    # Met Builtin is de tool nergens voor nodig, dus ook niet naar de doel-pc kopiëren
    SkipToolsWhen    = @{ Mode = 'Builtin' }
    ReportProperties = @('Category', 'Entry', 'ImagePath', 'LaunchString', 'Enabled', 'SignatureStatus', 'Signer', 'Location')
    ReportMaxRows    = 50
}
