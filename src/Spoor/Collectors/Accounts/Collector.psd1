@{
    Id                        = 'C3'
    Name                      = 'Accounts'
    DisplayName               = 'Accounts'
    Description               = 'Lokale accounts en de leden van alle lokale groepen.'
    Order                     = 40
    RequiresAdmin             = $false
    Version                   = '1.0.0'
    DefaultOptions            = @{}
    BaselineKeyProperty       = 'Key'
    # LastLogon staat er bewust NIET bij: dat verandert bij elke aanmelding. PasswordLastSet wel:
    # dat verandert enkel als iemand het wachtwoord wijzigt, en dat is net wat we willen weten.
    BaselineCompareProperties = @('Enabled', 'IsAdmin', 'Groups', 'PasswordLastSet')
    ReportProperties          = @('RecordType', 'GroupName', 'MemberName', 'Name', 'Enabled', 'IsAdmin', 'Groups', 'LastLogon', 'PasswordLastSet', 'PrincipalSource')
    ReportMaxRows             = 100
}
