<#
    Bouwt een nep-run op schijf, zoals Invoke-SpoorCollection die maakt. Gedeeld door de tests
    van het bewijspakket en het rapport. Dot-source dit bestand in BeforeAll.
#>

function New-SpoorTestEnvelope {
    param([string]$Map, [string]$Id, [string]$Naam, $Data = @(), [string]$Status = 'OK', [string]$Melding = '')
    [PSCustomObject]@{
        CollectorId = $Id; CollectorName = $Naam; ComputerName = (Split-Path -Path $Map -Leaf)
        StartedAt = '2026-12-16T10:00:00.0000000Z'; EndedAt = '2026-12-16T10:00:01.0000000Z'; DurationMs = 1000
        Status = $Status; Message = $Melding; ItemCount = @($Data).Count; Data = @($Data)
    } | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path -Path $Map -ChildPath "$Id-$Naam.json") -Encoding utf8
    # Wat er in collection.json over deze collector staat
    [PSCustomObject]@{ CollectorId = $Id; Collector = $Naam; Status = $Status; ItemCount = @($Data).Count; DurationMs = 1000; Message = $Melding }
}

function New-SpoorTestComputer {
    param([string]$Run, [string]$Naam, [scriptblock]$Collectors = {}, [string]$Status = 'OK', [string]$Melding = '', $Klok = 1.5)
    $map = Join-Path -Path $Run -ChildPath $Naam
    New-Item -ItemType Directory -Path $map -Force | Out-Null
    $overzicht = @(& $Collectors $map)
    [PSCustomObject]@{
        ComputerName = $Naam; RunId = '11111111-2222-3333-4444-555555555555'
        StartedAt = '2026-12-16T10:00:00.0000000Z'; EndedAt = '2026-12-16T10:01:00.0000000Z'
        Status = $Status; Message = $Melding
        ManagementHost = [PSCustomObject]@{ ComputerName = 'BEHEER'; CurrentTimeUtc = '2026-12-16T10:01:00.0000000Z' }
        ClockOffsetSeconds = $Klok; Collectors = $overzicht
    } | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path -Path $map -ChildPath 'collection.json') -Encoding utf8
}

# Een gewone, geslaagde run met een pc en twee collectors. Geeft het pad terug.
function New-SpoorTestRun {
    param([string]$Basis)
    $run = Join-Path -Path $Basis -ChildPath "$([guid]::NewGuid())\20261216-100000_11111111"
    New-SpoorTestComputer -Run $run -Naam 'PC-01' -Collectors {
        param($Map)
        New-SpoorTestEnvelope -Map $Map -Id 'C1' -Naam 'Alfa' -Data @([PSCustomObject]@{ A = 1 }, [PSCustomObject]@{ A = 2 })
        New-SpoorTestEnvelope -Map $Map -Id 'C6' -Naam 'Beta' -Data @([PSCustomObject]@{ B = 'x' })
    }
    $run
}
