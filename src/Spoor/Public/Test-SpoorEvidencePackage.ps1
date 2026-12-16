function Test-SpoorEvidencePackage {
    <#
    .SYNOPSIS
        Controleert of een bewijspakket nog ongewijzigd is.

    .DESCRIPTION
        Herberekent alle hashes en vergelijkt ze met het manifest. Meldt welke bestanden
        ontbreken, gewijzigd zijn of toegevoegd werden. Werkt op een run-map en op een zip; een
        zip wordt uitgepakt in een tijdelijke map die daarna weer verdwijnt.

        Zonder -ExpectedManifestSha256 bewijst de controle enkel dat het pakket met zichzelf
        klopt. Pas met de hash die bij het verzegelen APART genoteerd werd, is ook uitgesloten
        dat iemand het hele pakket inclusief manifest vervangen heeft.

        Bij een run-map komt er een regel bij in custody.jsonl.

    .PARAMETER Path
        De run-map, of het zip-bestand.

    .PARAMETER ExpectedManifestSha256
        De apart genoteerde hash van het manifest.

    .EXAMPLE
        Test-SpoorEvidencePackage -Path $run.Path

        Controleert een run-map.

    .EXAMPLE
        Test-SpoorEvidencePackage -Path '.\20261216-104800_596f5d1d.zip' -ExpectedManifestSha256 $genoteerdeHash

        Controleert een zip, ook tegen de apart genoteerde hash.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $Path,

        [Parameter()]
        [ValidatePattern('^[0-9A-Fa-f]{64}$')]
        [string]
        $ExpectedManifestSha256
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        throw "Spoor: '$Path' bestaat niet."
    }
    $volledigPad = Convert-Path -LiteralPath $Path
    $isZip = Test-Path -LiteralPath $volledigPad -PathType Leaf

    $problemen = [System.Collections.Generic.List[string]]::new()
    $ontbrekend = @()
    $gewijzigd = @()
    $onverwacht = @()
    $manifestOk = $false
    $zipOk = $null   # $null = niet van toepassing, of niet te controleren
    $manifestHash = ''
    $tijdelijkeMap = $null

    try {
        $runMap = $volledigPad
        if ($isZip) {
            $zipHashPad = "$volledigPad.sha256"
            if (Test-Path -LiteralPath $zipHashPad -PathType Leaf) {
                $verwacht = ("$(Get-Content -LiteralPath $zipHashPad -TotalCount 1)" -split '\s+')[0]
                $zipOk = (Get-FileHash -LiteralPath $volledigPad -Algorithm SHA256 -ErrorAction Stop).Hash -eq $verwacht
                if (-not $zipOk) {
                    $problemen.Add('de zip komt niet overeen met zijn .sha256-bestand')
                }
            }

            $tijdelijkeMap = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "Spoor-$([guid]::NewGuid())"
            try {
                # ExtractToDirectory weigert paden als '..\..\iets' in een vervalste zip, die
                # anders bestanden buiten de tijdelijke map zouden kunnen schrijven
                [System.IO.Compression.ZipFile]::ExtractToDirectory($volledigPad, $tijdelijkeMap)
            } catch {
                throw "Spoor: '$volledigPad' kon niet uitgepakt worden, mogelijk is de zip beschadigd: $($_.Exception.Message)"
            }
            # In de zip zit de run-map zelf als enige map
            $runMap = $tijdelijkeMap
            $inhoud = @(Get-ChildItem -LiteralPath $tijdelijkeMap -Force)
            if ($inhoud.Count -eq 1 -and $inhoud[0].PSIsContainer) {
                $runMap = $inhoud[0].FullName
            }
        }

        $manifestPad = Join-Path -Path $runMap -ChildPath 'manifest.json'
        if (-not (Test-Path -LiteralPath $manifestPad -PathType Leaf)) {
            throw "Spoor: '$volledigPad' bevat geen manifest.json. De run is nooit verzegeld (New-SpoorEvidencePackage), of het manifest is verwijderd."
        }

        # 1. Klopt het manifest zelf nog?
        $manifestHash = (Get-FileHash -LiteralPath $manifestPad -Algorithm SHA256 -ErrorAction Stop).Hash
        $manifestHashPad = Join-Path -Path $runMap -ChildPath 'manifest.sha256'
        if (Test-Path -LiteralPath $manifestHashPad -PathType Leaf) {
            $verwacht = ("$(Get-Content -LiteralPath $manifestHashPad -TotalCount 1)" -split '\s+')[0]
            $manifestOk = $manifestHash -eq $verwacht
            if (-not $manifestOk) {
                $problemen.Add('manifest.json komt niet overeen met manifest.sha256')
            }
        } else {
            $problemen.Add('manifest.sha256 ontbreekt')
        }
        if ($ExpectedManifestSha256 -and $manifestHash -ne $ExpectedManifestSha256) {
            $manifestOk = $false
            $problemen.Add('manifest.json komt niet overeen met de apart genoteerde hash')
        }

        # 2. Kloppen de bestanden met het manifest?
        $verwachteBestanden = @{}
        try {
            $manifest = Get-Content -LiteralPath $manifestPad -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
            foreach ($item in $manifest.Files) {
                $verwachteBestanden[$item.RelativePath] = $item.Sha256
            }
        } catch {
            $manifestOk = $false
            $problemen.Add('manifest.json is onleesbaar')
        }

        # Vertrekken van wat er ECHT staat, en niet van de paden in het manifest: zo kan een
        # vervalst manifest ons nooit bestanden buiten de run-map laten lezen.
        $gevonden = @{}
        foreach ($bestand in (Get-SpoorEvidenceFile -Path $runMap)) {
            $gevonden[$bestand.RelativePath] = $bestand.FullName
        }
        $ontbrekend = @($verwachteBestanden.Keys | Where-Object { -not $gevonden.ContainsKey($_) } | Sort-Object)
        $onverwacht = @($gevonden.Keys | Where-Object { -not $verwachteBestanden.ContainsKey($_) } | Sort-Object)
        $gewijzigd = @(
            foreach ($naam in ($verwachteBestanden.Keys | Where-Object { $gevonden.ContainsKey($_) } | Sort-Object)) {
                if ((Get-FileHash -LiteralPath $gevonden[$naam] -Algorithm SHA256 -ErrorAction Stop).Hash -ne $verwachteBestanden[$naam]) {
                    $naam
                }
            }
        )
    } finally {
        # De uitgepakte kopie bevat gevoelige gegevens: altijd opruimen
        if ($null -ne $tijdelijkeMap -and (Test-Path -LiteralPath $tijdelijkeMap)) {
            Remove-Item -LiteralPath $tijdelijkeMap -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    if ($gewijzigd.Count -gt 0) { $problemen.Add("gewijzigd: $($gewijzigd -join ', ')") }
    if ($ontbrekend.Count -gt 0) { $problemen.Add("ontbreekt: $($ontbrekend -join ', ')") }
    if ($onverwacht.Count -gt 0) { $problemen.Add("toegevoegd na het verzegelen: $($onverwacht -join ', ')") }

    $isIntact = $problemen.Count -eq 0
    if ($isIntact) {
        $samenvatting = "INTACT: alle $($verwachteBestanden.Count) bestand(en) zijn ongewijzigd sinds het verzegelen."
        if (-not $ExpectedManifestSha256) {
            $samenvatting += ' Niet vergeleken met een apart genoteerde hash (-ExpectedManifestSha256).'
        }
        if ($isZip -and $null -eq $zipOk) {
            $samenvatting += ' Er staat geen .sha256-bestand naast de zip.'
        }
    } else {
        $samenvatting = "NIET INTACT: $($problemen -join '; ')."
    }

    if (-not $isZip) {
        try {
            Add-SpoorCustodyEntry -Path $volledigPad -Action 'Gecontroleerd' -ManifestSha256 $manifestHash -Comment $samenvatting
        } catch {
            # Bv. op een alleen-lezen medium. Het resultaat van de controle blijft geldig.
            Write-Warning "Spoor: de controle kon niet in custody.jsonl genoteerd worden: $($_.Exception.Message)"
        }
    }
    $niveau = 'Info'
    if (-not $isIntact) {
        $niveau = 'Warning'
    }
    Write-SpoorLog -Message "Controle van '$volledigPad': $samenvatting" -Level $niveau -Component 'Evidence'

    [PSCustomObject]@{
        Path       = $volledigPad
        IsIntact   = $isIntact
        ManifestOk = $manifestOk
        ZipOk      = $zipOk
        Missing    = $ontbrekend
        Modified   = $gewijzigd
        Unexpected = $onverwacht
        Summary    = $samenvatting
    }
}
