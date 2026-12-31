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

# Collectors en Rules worden NIET hier geladen. Collectors zijn geen functies van deze
# module maar scripts voor de doel-pc; Get-SpoorCollector ontdekt ze pas wanneer ze nodig
# zijn. Get-SpoorRule doet hetzelfde voor de detectieregels. De kern van de module mag
# geen kennis hebben van specifieke collectors of regels.
#
# Environments/*/ wordt hieronder wél geladen (niet-recursief: de submap Client/ van
# elke omgeving draait op de doel-pc's en wordt bewust NOOIT door de module ingelezen).
# Elke omgeving levert functies met een vaste naamgeving (zie Environments/README.md);
# de kern roept die enkel op via Get-SpoorEnvironmentCommand en kent dus nooit een
# specifieke omgeving.

$privatePath = Join-Path -Path $PSScriptRoot -ChildPath 'Private'
$environmentsPath = Join-Path -Path $PSScriptRoot -ChildPath 'Environments'
$publicPath = Join-Path -Path $PSScriptRoot -ChildPath 'Public'

# -Recurse: Private/Gui/ (deel 13, de hulpfuncties van Show-SpoorConsole) staat een niveau
# dieper dan de rest van Private/. Private/ zelf kent verder geen submappen (Collectors/Rules
# horen hierboven al niet bij de module), dus dit haalt er nergens ongewenst iets bij.
$privateFiles = Get-ChildItem -Path $privatePath -Filter '*.ps1' -File -Recurse -ErrorAction SilentlyContinue
$environmentFiles = Get-ChildItem -Path $environmentsPath -Filter '*.ps1' -File -Recurse -Depth 1 -ErrorAction SilentlyContinue
$publicFiles = Get-ChildItem -Path $publicPath -Filter '*.ps1' -File -ErrorAction SilentlyContinue

# Private eerst dot-sourcen, dan de omgevingen, dan Public: publieke functies mogen
# op private en omgevingsfuncties steunen.
foreach ($file in @($privateFiles) + @($environmentFiles) + @($publicFiles)) {
    try {
        . $file.FullName
    } catch {
        throw "Spoor: het laden van '$($file.FullName)' is mislukt: $($_.Exception.Message)"
    }
}

# Enkel de functies uit Public/ worden geëxporteerd; de bestandsnaam is de functienaam
$publicFunctionNames = @($publicFiles | ForEach-Object { $_.BaseName })
Export-ModuleMember -Function $publicFunctionNames
