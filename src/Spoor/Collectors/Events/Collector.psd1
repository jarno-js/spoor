@{
    Id                = 'C4'
    Name              = 'Events'
    DisplayName       = 'Events'
    Description       = 'Aanmeldingen, accountwijzigingen, procesaanmaak, geplande taken, nieuwe diensten en gewiste logboeken uit Security/System, plus de audit-status en loggegevens zelf.'
    # 50: volatieler dan autostarts/taken (60-89) omdat een live-respons events wil zien VOOR
    # een reboot het Security-logboek eventueel leegt; stabieler dan processen/verbindingen (1-29)
    Order             = 50
    # Het Security-logboek is enkel als administrator leesbaar
    RequiresAdmin     = $true
    # Honderden/duizenden events per log ophalen en ontleden kan enkele minuten duren op een
    # pc die lang niet opgekuist is; de sessie zelf mag dus geen idle-timeout geven (Fix 4),
    # maar oneindig lang mag het ook niet duren.
    TimeoutSeconds    = 900
    Version           = '1.0.0'
    DefaultOptions    = @{
        DaysBack          = 7
        MaxEventsPerId    = 2000
        # Logontype 0 = System, 5 = Service: dat zijn geen "aanmeldingen" van een persoon
        ExcludeLogonTypes = @(0, 5)
        ExcludeAccounts   = @('SYSTEM', 'LOCAL SERVICE', 'NETWORK SERVICE', 'DWM-*', 'UMFD-*', '*$')
    }
    # Geen BaselineKeyProperty: events zijn geen TOESTAND (zoals een autostart die er al dan
    # niet is), maar een geschiedenis van wat er gebeurd is. "Vergelijken met de baseline" zou
    # hier geen zin hebben: een aanmelding van gisteren staat nooit meer in de baseline van
    # vandaag, en dat zou als "Verdwenen" gemeld worden terwijl er niets mis is.
    ReportProperties = @('TimeCreatedUtc', 'Category', 'Summary', 'SubjectUserName', 'TargetUserName')
    ReportMaxRows    = 100
    # Deel 12: voor de tijdlijn (Get-SpoorTimeline). TimeCreatedUtc is al UTC (zie Collect.ps1).
    TimelineProperties = @(
        @{ Property = 'TimeCreatedUtc'; Label = 'Gebeurtenis'; SummaryProperty = 'Summary' }
    )
}
