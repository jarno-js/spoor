function Install-SpoorTool {
    <#
    .SYNOPSIS
        Downloadt een externe tool bij de maker en controleert de handtekening.

    .DESCRIPTION
        Sommige collectors werken beter met een externe tool, zoals Autoruns van Sysinternals.
        Die mag niet met Spoor meegeleverd worden (licentie), dus deze functie haalt ze
        rechtstreeks bij Microsoft op en zet ze in Tools.Path uit de configuratie.

        Een bestand komt daar pas terecht nadat vaststaat dat het een geldige handtekening van
        Microsoft heeft. Een ongeldig bestand wordt verwijderd.

    .PARAMETER Name
        De naam van de tool, bv. 'Autoruns'.

    .PARAMETER ConfigPath
        Optioneel pad naar het configuratiebestand. Zie Get-SpoorConfig voor de zoekvolgorde.

    .EXAMPLE
        Install-SpoorTool -Name Autoruns

        Downloadt autorunsc64.exe naar de map met tools.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $Name,

        [Parameter()]
        [string]
        $ConfigPath
    )

    # Een tool toevoegen = hier een regel toevoegen
    $beschikbaar = @{
        Autoruns = @{ Url = 'https://download.sysinternals.com/files/Autoruns.zip'; Files = @('autorunsc64.exe') }
    }

    $InformationPreference = 'Continue'
    if (-not $beschikbaar.ContainsKey($Name)) {
        throw "Spoor: de tool '$Name' is onbekend. Beschikbaar: $(@($beschikbaar.Keys | Sort-Object) -join ', ')."
    }
    $bron = $beschikbaar[$Name]
    $config = Get-SpoorConfig -Path $ConfigPath
    Initialize-SpoorLog -Path $config.Logging.Path -Level $config.Logging.Level -RetentionDays $config.Logging.RetentionDays

    if (-not $PSCmdlet.ShouldProcess($config.Tools.Path, "$Name downloaden van $($bron.Url)")) {
        return
    }

    $tijdelijkeMap = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "Spoor-$([guid]::NewGuid())"
    try {
        New-Item -ItemType Directory -Path $tijdelijkeMap -ErrorAction Stop | Out-Null
        $zip = Join-Path -Path $tijdelijkeMap -ChildPath 'download.zip'
        $uitgepakt = Join-Path -Path $tijdelijkeMap -ChildPath 'inhoud'

        # De voortgangsbalk maakt een download in PowerShell veel trager
        $ProgressPreference = 'SilentlyContinue'
        try {
            Invoke-WebRequest -Uri $bron.Url -OutFile $zip -ErrorAction Stop
            Expand-Archive -LiteralPath $zip -DestinationPath $uitgepakt -ErrorAction Stop
        } catch {
            throw "Spoor: $Name kon niet gedownload worden van $($bron.Url): $($_.Exception.Message)"
        }

        # Eerst ALLES controleren, dan pas verplaatsen: een ongecontroleerd bestand komt zo nooit
        # in de map waaruit Spoor programma's uitvoert
        foreach ($bestand in $bron.Files) {
            $pad = Join-Path -Path $uitgepakt -ChildPath $bestand
            if (-not (Test-Path -LiteralPath $pad -PathType Leaf)) {
                throw "Spoor: $bestand zit niet in de download van $Name."
            }
            if (-not (Test-SpoorMicrosoftSignature -Path $pad)) {
                throw "Spoor: $bestand heeft geen geldige handtekening van Microsoft Corporation. Het bestand is verwijderd. Mogelijk werd de download onderweg gewijzigd."
            }
        }

        New-Item -ItemType Directory -Path $config.Tools.Path -Force -Confirm:$false -ErrorAction Stop | Out-Null
        foreach ($bestand in $bron.Files) {
            Copy-Item -LiteralPath (Join-Path -Path $uitgepakt -ChildPath $bestand) -Destination $config.Tools.Path -Force -Confirm:$false -ErrorAction Stop
            $tool = Get-SpoorTool -Name $bestand -Path $config.Tools.Path
            Write-SpoorLog -Message "$bestand $($tool.Version) geïnstalleerd in '$($config.Tools.Path)' (SHA-256: $($tool.Sha256))." -Level Info -Component 'Tools'
            $tool | Select-Object -Property Name, Version, Sha256, Path
        }
    } finally {
        if (Test-Path -LiteralPath $tijdelijkeMap) {
            Remove-Item -LiteralPath $tijdelijkeMap -Recurse -Force -Confirm:$false -ErrorAction SilentlyContinue
        }
    }
}
