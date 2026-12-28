function Set-SpoorVirusTotalCache {
    <#
    .SYNOPSIS
        Schrijft de VirusTotal-cache atomisch weg.

    .DESCRIPTION
        Eerst naar een tijdelijk bestand, dan pas hernoemen naar de echte naam: zo kan een
        andere, gelijktijdige Spoor-aanroep (of een crash halverwege) nooit een half
        weggeschreven, onleesbaar cachebestand aantreffen.

    .PARAMETER Path
        Pad naar virustotal.json.

    .PARAMETER Cache
        De cache-hashtable (DailyCounter, Entries), zoals van Get-SpoorVirusTotalCache.

    .EXAMPLE
        Set-SpoorVirusTotalCache -Path $pad -Cache $cache
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Low')]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $Path,

        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $Cache
    )

    if (-not $PSCmdlet.ShouldProcess($Path, 'VirusTotal-cache wegschrijven')) {
        return
    }

    $map = Split-Path -Path $Path -Parent
    New-Item -ItemType Directory -Path $map -Force -ErrorAction Stop | Out-Null

    $tijdelijk = "$Path.tmp"
    $Cache | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $tijdelijk -Encoding utf8 -ErrorAction Stop
    Move-Item -LiteralPath $tijdelijk -Destination $Path -Force -ErrorAction Stop
}
