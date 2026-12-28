function Get-SpoorVirusTotalCache {
    <#
    .SYNOPSIS
        Leest de VirusTotal-cache in.

    .DESCRIPTION
        De cache (<Output.Path>\Cache\virustotal.json) bevat de daglimiet-teller en eerder
        opgevraagde resultaten per hash, zodat Spoor hetzelfde bestand niet onnodig opnieuw bij
        VirusTotal opvraagt. Ontbreekt of is onleesbaar het bestand, dan wordt gewoon een lege
        cache teruggegeven: dat is nooit een reden om de analyse te laten crashen.

    .PARAMETER Path
        Pad naar virustotal.json.

    .EXAMPLE
        Get-SpoorVirusTotalCache -Path "$($config.Output.Path)\Cache\virustotal.json"
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $Path
    )

    $leeg = @{ DailyCounter = @{ Date = ''; Count = 0 }; Entries = @{} }

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return $leeg
    }

    try {
        $json = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
    } catch {
        return $leeg
    }

    $cache = @{ DailyCounter = @{ Date = "$($json.DailyCounter.Date)"; Count = [int]$json.DailyCounter.Count }; Entries = @{} }
    if ($null -ne $json.Entries) {
        foreach ($eigenschap in $json.Entries.PSObject.Properties) {
            $cache.Entries[$eigenschap.Name] = $eigenschap.Value
        }
    }
    return $cache
}
