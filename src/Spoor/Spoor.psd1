@{
    RootModule           = 'Spoor.psm1'
    ModuleVersion         = '0.1.0'
    GUID                  = 'b6f1b6b0-2e59-4b2a-9b7b-9a9a2c2a9b0e'
    Author                = 'Jarno Janssens'
    CompanyName           = 'Onbekend'
    Copyright             = '(c) 2026 Jarno Janssens. Alle rechten voorbehouden.'
    Description           = 'Spoor is een incident response-toolkit voor Windows-werkgroepen: verzamelt sporen, beveiligt bewijs met hashes, analyseert met detectieregels en maakt een rapport.'
    PowerShellVersion     = '7.2'
    CompatiblePSEditions  = @('Core')

    # Expliciet opgesomd (geen wildcard): dit is het volledige, bewuste publieke oppervlak van de module
    FunctionsToExport     = @(
        'Compare-SpoorBaseline',
        'Get-SpoorConfig',
        'Install-SpoorTool',
        'Invoke-SpoorAnalysis',
        'Invoke-SpoorCollection',
        'New-SpoorBaseline',
        'New-SpoorClientPackage',
        'New-SpoorEvidencePackage',
        'New-SpoorReport',
        'New-SpoorSession',
        'Register-SpoorClient',
        'Set-SpoorBaseline',
        'Test-SpoorConfig',
        'Test-SpoorConnection',
        'Test-SpoorEvidencePackage',
        'Unregister-SpoorClient'
    )
    CmdletsToExport       = @()
    VariablesToExport     = @()
    AliasesToExport       = @()

    PrivateData           = @{
        PSData = @{
            Tags = @('IncidentResponse', 'Security', 'Forensics')
        }
    }
}
