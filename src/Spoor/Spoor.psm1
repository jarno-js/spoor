Set-StrictMode -Version Latest

# Modulebrede toestand voor logging. Bestaat al voordat Initialize-SpoorLog ooit
# aangeroepen is, zodat Write-SpoorLog altijd veilig naar de console kan loggen
# (bv. tijdens configuratie-fouten, nog voor er een logbestand is).
$script:SpoorLogState = [PSCustomObject]@{
    Path               = $null
    Level              = 'Info'
    RunId              = $null
    # Onthoudt of we de gebruiker al gewaarschuwd hebben dat het logbestand niet
    # schrijfbaar is, zodat die waarschuwing maar één keer per sessie verschijnt.
    WriteFailureWarned = $false
}

# Environments, Collectors en Rules worden NIET hier geladen. Die mappen krijgen
# in een later deel een eigen dynamische loader (auto-discovery op basis van de
# geconfigureerde omgeving en de ingeschakelde collectors/regels). De kern van de
# module mag geen kennis hebben van specifieke collectors, regels of omgevingen.

$privatePath = Join-Path -Path $PSScriptRoot -ChildPath 'Private'
$publicPath = Join-Path -Path $PSScriptRoot -ChildPath 'Public'

$privateFiles = Get-ChildItem -Path $privatePath -Filter '*.ps1' -File -ErrorAction SilentlyContinue
$publicFiles = Get-ChildItem -Path $publicPath -Filter '*.ps1' -File -ErrorAction SilentlyContinue

# Private eerst dot-sourcen: publieke functies mogen op private functies steunen
foreach ($file in @($privateFiles) + @($publicFiles)) {
    try {
        . $file.FullName
    } catch {
        throw "Spoor: het laden van '$($file.FullName)' is mislukt: $($_.Exception.Message)"
    }
}

# Enkel de functies uit Public/ worden geëxporteerd; de bestandsnaam is de functienaam
$publicFunctionNames = @($publicFiles | ForEach-Object { $_.BaseName })
Export-ModuleMember -Function $publicFunctionNames
