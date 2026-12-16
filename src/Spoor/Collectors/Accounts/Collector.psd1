@{
    Id               = 'C3'
    Name             = 'Accounts'
    DisplayName      = 'Accounts'
    Description      = 'Lokale accounts en de leden van alle lokale groepen.'
    Order            = 40
    RequiresAdmin    = $false
    Version          = '1.0.0'
    DefaultOptions   = @{}
    ReportProperties = @('RecordType', 'GroupName', 'MemberName', 'Name', 'Enabled', 'IsAdmin', 'Groups', 'LastLogon', 'PasswordLastSet', 'PrincipalSource')
    ReportMaxRows    = 100
}
