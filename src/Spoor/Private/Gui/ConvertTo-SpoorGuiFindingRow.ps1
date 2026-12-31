function ConvertTo-SpoorGuiFindingRow {
    <#
    .SYNOPSIS
        Zet bevindingen (Findings) om naar rijen voor de Bevindingen-tab.

    .DESCRIPTION
        Pure weergavefunctie: voegt Color toe op basis van Severity (zie
        ConvertTo-SpoorGuiStatusDisplay) en zet Rules/MitreAttack om naar leesbare,
        kommagescheiden tekst voor de tabel. Verwerkt de bevindingen zelf NIET (dat is
        Invoke-SpoorAnalysis/Invoke-SpoorCollection); deze functie werkt enkel op het al
        berekende resultaat.

    .PARAMETER Finding
        De Finding-objecten (Severity, Score, ComputerName, Subject, Rules, MitreAttack, ...).

    .EXAMPLE
        $run.Findings | ConvertTo-SpoorGuiFindingRow
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [PSObject[]]
        $Finding
    )

    process {
        foreach ($item in $Finding) {
            $weergave = ConvertTo-SpoorGuiStatusDisplay -Status "$($item.Severity)"
            [PSCustomObject]@{
                FindingId    = $item.FindingId
                ComputerName = $item.ComputerName
                Severity     = $item.Severity
                Color        = $weergave.Color
                Score        = $item.Score
                Subject      = $item.Subject
                Rules        = (@($item.Rules) -join ', ')
                MitreAttack  = (@($item.MitreAttack) -join ', ')
                Recommendations = @($item.Recommendations)
            }
        }
    }
}
