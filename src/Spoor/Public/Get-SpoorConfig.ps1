function Get-SpoorConfig {
    <#
    .SYNOPSIS
        Zoekt, leest en valideert de Spoor-configuratie.

    .DESCRIPTION
        Zoekt het configuratiebestand in deze volgorde: de parameter -Path, de
        omgevingsvariabele SPOOR_CONFIG, en anders '.\Spoor.config.psd1' in de
        huidige map. Leest het bestand in en valideert het met Test-SpoorConfig.
        Bij ongeldige configuratie wordt één terminating error gegooid met alle
        gevonden fouten in een lijstje. Relatieve paden in Logging.Path,
        Output.Path en Tools.Path (standaard '.\Tools') worden omgezet naar absolute paden, relatief ten opzichte van
        de map waarin het configbestand zelf staat (zodat Spoor correct werkt
        ongeacht vanuit welke map het opgestart wordt).

    .PARAMETER Path
        Expliciet pad naar het .psd1-configuratiebestand. Heeft voorrang op alle andere bronnen.

    .EXAMPLE
        Get-SpoorConfig

        Zoekt de configuratie via de omgevingsvariabele SPOOR_CONFIG of de huidige map.

    .EXAMPLE
        Get-SpoorConfig -Path 'C:\Spoor\config\Spoor.config.psd1'

        Leest en valideert expliciet het opgegeven configuratiebestand.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter()]
        [string]
        $Path
    )

    $gekozenPad = $null
    if (-not [string]::IsNullOrWhiteSpace($Path)) {
        $gekozenPad = $Path
    } elseif (-not [string]::IsNullOrWhiteSpace($env:SPOOR_CONFIG)) {
        $gekozenPad = $env:SPOOR_CONFIG
    } else {
        $gekozenPad = Join-Path -Path (Get-Location).Path -ChildPath 'Spoor.config.psd1'
    }

    if (-not (Test-Path -Path $gekozenPad -PathType Leaf)) {
        throw "Spoor: er is geen configuratiebestand gevonden op '$gekozenPad'. Geef -Path op, zet de omgevingsvariabele SPOOR_CONFIG, of plaats 'Spoor.config.psd1' in de huidige map."
    }

    $config = Import-SpoorConfigFile -Path $gekozenPad
    $validatie = Test-SpoorConfig -Config $config

    if (-not $validatie.IsValid) {
        $foutenLijst = ($validatie.Errors | ForEach-Object { " - $_" }) -join [System.Environment]::NewLine
        throw "Spoor: de configuratie in '$gekozenPad' is ongeldig:$([System.Environment]::NewLine)$foutenLijst"
    }

    $configMap = Split-Path -Path (Resolve-Path -Path $gekozenPad).Path -Parent

    if ($config.Contains('Logging') -and $config.Logging.Contains('Path') -and -not [System.IO.Path]::IsPathRooted($config.Logging.Path)) {
        $config.Logging.Path = [System.IO.Path]::GetFullPath((Join-Path -Path $configMap -ChildPath $config.Logging.Path))
    }
    if ($config.Contains('Output') -and $config.Output.Contains('Path') -and -not [System.IO.Path]::IsPathRooted($config.Output.Path)) {
        $config.Output.Path = [System.IO.Path]::GetFullPath((Join-Path -Path $configMap -ChildPath $config.Output.Path))
    }

    # Optioneel in het bestand, maar hierna altijd aanwezig
    if (-not $config.Contains('Tools')) {
        $config.Tools = @{}
    }
    if (-not $config.Tools.Contains('Path')) {
        $config.Tools.Path = '.\Tools'
    }
    if (-not [System.IO.Path]::IsPathRooted($config.Tools.Path)) {
        $config.Tools.Path = [System.IO.Path]::GetFullPath((Join-Path -Path $configMap -ChildPath $config.Tools.Path))
    }

    # Zodat een run kan vastleggen met welk configuratiebestand hij uitgevoerd werd
    $config.ConfigPath = (Resolve-Path -Path $gekozenPad).Path

    return $config
}
