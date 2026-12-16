function New-SpoorEvidencePackage {
    <#
    .SYNOPSIS
        Verzegelt een verzamelrun tot een bewijspakket.

    .DESCRIPTION
        Berekent de SHA-256-hash van elk bestand in de run-map en schrijft die in manifest.json.
        Daarna volgen manifest.sha256, een regel in custody.jsonl, het alleen-lezen-attribuut
        en een zip met eigen hash naast de run-map.

        De hashes vormen een ketting: de bestanden worden beschermd door het manifest, en het
        manifest door zijn eigen hash. De laatste schakel moet BUITEN het pakket liggen. Wie de
        hele map kan aanpassen, kan immers ook manifest.json en manifest.sha256 opnieuw maken.
        Noteer de getoonde hash daarom apart, bv. in het incidentverslag of in een e-mail.

    .PARAMETER Path
        De run-map, bv. '.\Output\Collections\20261216-104800_596f5d1d'.

    .PARAMETER ConfigSha256
        De hash van het gebruikte configuratiebestand, als die bekend is. Invoke-SpoorCollection
        geeft die zelf door.

    .EXAMPLE
        New-SpoorEvidencePackage -Path $run.Path

        Verzegelt de run en toont de hash van het manifest.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $Path,

        [Parameter()]
        [string]
        $ConfigSha256
    )

    $InformationPreference = 'Continue'

    $run = Get-SpoorRunInfo -Path $Path
    $manifestPad = Join-Path -Path $run.Path -ChildPath 'manifest.json'
    $zipPad = "$($run.Path).zip"

    # Opnieuw verzegelen zou gewijzigd bewijs een nieuw, kloppend manifest geven
    if (Test-Path -LiteralPath $manifestPad) {
        throw "Spoor: '$($run.Path)' is al verzegeld. Controleer het pakket met Test-SpoorEvidencePackage."
    }
    if (Test-Path -LiteralPath $zipPad) {
        throw "Spoor: '$zipPad' bestaat al en wordt niet overschreven."
    }
    if (-not $PSCmdlet.ShouldProcess($run.Path, 'Bewijspakket verzegelen')) {
        return
    }

    # De gebruiker heeft hierboven al bevestigd: niet opnieuw vragen bij elk bestand
    $ConfirmPreference = 'None'

    $bestanden = @(Get-SpoorEvidenceFile -Path $run.Path)
    $items = @(
        foreach ($bestand in $bestanden) {
            $delen = $bestand.RelativePath -split '/'
            $computer = $null
            if ($delen.Count -gt 1) {
                $computer = $delen[0]
            }
            $collectorId = $null
            if ($delen[-1] -match '^(C\d+)-') {
                $collectorId = $Matches[1]
            }
            [PSCustomObject]@{
                RelativePath = $bestand.RelativePath
                SizeBytes    = $bestand.SizeBytes
                Sha256       = (Get-FileHash -LiteralPath $bestand.FullName -Algorithm SHA256 -ErrorAction Stop).Hash
                ComputerName = $computer
                CollectorId  = $collectorId
            }
        }
    )

    $configHash = $null
    if ($ConfigSha256) {
        $configHash = $ConfigSha256
    }
    $moduleManifest = Import-PowerShellDataFile -Path (Join-Path -Path $PSScriptRoot -ChildPath '..\Spoor.psd1')
    [PSCustomObject]@{
        RunId          = $run.RunId
        CreatedAtUtc   = [datetime]::UtcNow.ToString('o')
        Examiner       = Get-SpoorExaminer
        ManagementHost = $env:COMPUTERNAME
        SpoorVersion   = $moduleManifest.ModuleVersion
        ConfigSha256   = $configHash
        Files          = $items
    } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $manifestPad -Encoding utf8 -ErrorAction Stop

    # Het formaat van het Linux-programma sha256sum: zo kan iemand het pakket controleren
    # ZONDER Spoor te moeten vertrouwen. Daarom ook een gewone LF op het einde (met CRLF zou
    # sha256sum een bestand zoeken waarvan de naam op een CR eindigt).
    $manifestHash = (Get-FileHash -LiteralPath $manifestPad -Algorithm SHA256 -ErrorAction Stop).Hash
    $manifestHashPad = Join-Path -Path $run.Path -ChildPath 'manifest.sha256'
    Set-Content -LiteralPath $manifestHashPad -Value "$manifestHash  manifest.json`n" -NoNewline -Encoding ascii -ErrorAction Stop

    # Voor het zippen, zodat ook de zip vertelt wie het pakket verzegelde
    Add-SpoorCustodyEntry -Path $run.Path -Action 'Verzegeld' -ManifestSha256 $manifestHash -Comment "$($items.Count) bestand(en) verzegeld."

    # Alleen-lezen voorkomt dat iemand PER ONGELUK iets wijzigt. Het is GEEN beveiliging: wie
    # bij de bestanden kan, kan het attribuut ook weer uitzetten. Het echte bewijs dat er niets
    # veranderd is, zijn de hashes. custody.jsonl blijft beschrijfbaar, want dat groeit nog.
    foreach ($pad in @($bestanden.FullName) + $manifestPad + $manifestHashPad) {
        Set-ItemProperty -LiteralPath $pad -Name IsReadOnly -Value $true -ErrorAction Stop
    }

    try {
        $ProgressPreference = 'SilentlyContinue'
        Compress-Archive -LiteralPath $run.Path -DestinationPath $zipPad -ErrorAction Stop
        $zipHash = (Get-FileHash -LiteralPath $zipPad -Algorithm SHA256 -ErrorAction Stop).Hash
        Set-Content -LiteralPath "$zipPad.sha256" -Value "$zipHash  $(Split-Path -Path $zipPad -Leaf)`n" -NoNewline -Encoding utf8NoBOM -ErrorAction Stop
    } catch {
        throw "Spoor: de run-map is verzegeld (hash van het manifest: $manifestHash), maar de zip kon niet gemaakt worden: $($_.Exception.Message)"
    }

    Write-SpoorLog -Message "Bewijspakket verzegeld: $($items.Count) bestand(en), zip: $zipPad" -Level Info -Component 'Evidence'
    Write-SpoorLog -Message "SHA-256 van het manifest: $manifestHash" -Level Info -Component 'Evidence'
    Write-Information 'Noteer deze hash APART (bv. in het incidentverslag of een e-mail). Wie het manifest vervangt, moet dan ook die genoteerde hash vervalsen.'

    [PSCustomObject]@{
        Path           = $run.Path
        ManifestSha256 = $manifestHash
        ZipPath        = $zipPad
        ZipSha256      = $zipHash
        FileCount      = $items.Count
    }
}
