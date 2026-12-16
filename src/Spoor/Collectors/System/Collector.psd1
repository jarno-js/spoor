@{
    Id               = 'C6'
    Name             = 'System'
    DisplayName      = 'Systeem'
    Description      = 'Windows-versie, hardware, opstarttijd, tijdzone en de huidige tijd op de pc.'
    # Weinig vluchtig: deze gegevens zijn er na het verzamelen van de andere sporen nog steeds
    Order            = 90
    RequiresAdmin    = $false
    Version          = '1.0.0'
    DefaultOptions   = @{}
    ReportProperties = @('ComputerName', 'OSCaption', 'OSBuild', 'LastBootUpTime', 'UptimeHours', 'TimeZoneId', 'UtcOffset', 'CurrentTimeUtc', 'Manufacturer', 'Model', 'MemoryGB')
}
