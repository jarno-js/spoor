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
        'Disable-SpoorLogging',
        'Enable-SpoorLogging',
        'Get-SpoorConfig',
        'Get-SpoorContainmentStatus',
        'Get-SpoorLoggingStatus',
        'Get-SpoorVirusTotalReport',
        'Install-SpoorTool',
        'Invoke-SpoorAnalysis',
        'Invoke-SpoorCollection',
        'Invoke-SpoorContainment',
        'New-SpoorBaseline',
        'New-SpoorClientPackage',
        'New-SpoorEvidencePackage',
        'New-SpoorReport',
        'New-SpoorSession',
        'Register-SpoorClient',
        'Set-SpoorBaseline',
        'Show-SpoorConsole',
        'Test-SpoorConfig',
        'Test-SpoorConnection',
        'Test-SpoorEvidencePackage',
        'Test-SpoorPrerequisite',
        'Undo-SpoorContainment',
        'Unregister-SpoorClient'
    )
    CmdletsToExport       = @()
    VariablesToExport     = @()
    AliasesToExport       = @()

    # Eigen tabelweergave voor de teruggegeven objecten (zie Spoor.Format.ps1xml en Fix 8):
    # gegevens (de functie geeft enkel objecten terug) en weergave (dit bestand zegt hoe zo'n
    # object getoond wordt) zijn zo gescheiden, in plaats van dat een functie zelf al een tabel
    # naar het scherm schrijft EN de objecten teruggeeft (dat toonde het resultaat tweemaal).
    FormatsToProcess      = @('Spoor.Format.ps1xml')

    PrivateData           = @{
        PSData = @{
            Tags = @('IncidentResponse', 'Security', 'Forensics')
        }
    }
}
