function Merge-SpoorSignal {
    <#
    .SYNOPSIS
        Combineert signalen over hetzelfde onderwerp tot bevindingen.

    .DESCRIPTION
        Eén signaal is een aanwijzing, geen bewijs. Een niet-ondertekend programma in AppData is
        vaak een onschuldig hulpprogramma, en een nieuwe autostart vaak gewoon een installatie.
        Zou elk signaal Kritiek zijn, dan krijgt de onderzoeker zoveel vals alarm dat het echte
        geval niet meer opvalt.

        Wijzen twee VERSCHILLENDE regels hetzelfde bestand of account aan, dan is toeval veel
        minder waarschijnlijk: de regels kijken elk naar iets anders. Daarom telt voor Kritiek het
        aantal verschillende regels en niet de score. Een regel die hetzelfde twee keer ziet (als
        proces en als autostart), of een regel met een heel hoog gewicht, blijft een Waarschuwing.

        Voor Kritiek telt enkel een regel die hier ECHT iets over zegt: een signaal met Weight 0
        (bv. "onbekend bij VirusTotal: zeldzaam of nieuw bestand") is op zich geen aanwijzing en
        telt dus niet mee in dat aantal. Zo'n signaal blijft wel gewoon bij de bevinding (Signals,
        het rapport): louter informatief, maar niet weggegooid.

    .PARAMETER Signal
        De signalen van alle regels voor deze pc.

    .PARAMETER ComputerName
        De naam van de pc.

    .PARAMETER Rule
        De regels (van Get-SpoorRule), voor hun aanbevelingen.

    .PARAMETER CriticalMinRules
        Vanaf hoeveel verschillende regels een bevinding Kritiek is.

    .PARAMETER WarningMinWeight
        Vanaf welke score een bevinding een Waarschuwing is.

    .EXAMPLE
        Merge-SpoorSignal -Signal $signalen -ComputerName 'PC-01' -Rule $regels

        Geeft de bevindingen terug, de ernstigste eerst.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [PSCustomObject[]]
        $Signal,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $ComputerName,

        [Parameter()]
        [AllowEmptyCollection()]
        [PSCustomObject[]]
        $Rule = @(),

        [Parameter()]
        [ValidateRange(1, 100)]
        [int]
        $CriticalMinRules = 2,

        [Parameter()]
        [ValidateRange(1, 100)]
        [int]
        $WarningMinWeight = 1
    )

    $bevindingen = foreach ($groep in ($Signal | Group-Object -Property SubjectType, SubjectKey)) {
        $signalen = @($groep.Group | Sort-Object -Property Weight -Descending)
        $eerste = $signalen[0]
        $regelIds = @($signalen.RuleId | Sort-Object -Unique)
        # Enkel regels met een ECHT signaal (Weight > 0) tellen mee voor Kritiek: zie de WHY
        # hierboven. $regelIds zelf blijft wel ALLE regels bevatten (incl. gewicht 0), voor Rules
        # en Recommendations: die horen de bevinding volledig te beschrijven, niet enkel het deel
        # dat voor Kritiek meetelde.
        $regelIdsMetGewicht = @($signalen | Where-Object { $_.Weight -gt 0 } | ForEach-Object { $_.RuleId } | Sort-Object -Unique)
        $score = ($signalen | Measure-Object -Property Weight -Sum).Sum

        $ernst = 'Info'
        if ($regelIdsMetGewicht.Count -ge $CriticalMinRules) {
            $ernst = 'Kritiek'
        } elseif ($score -ge $WarningMinWeight) {
            $ernst = 'Waarschuwing'
        }

        $onderwerp = $eerste.SubjectKey
        foreach ($item in $signalen) {
            if ($null -ne $item.PSObject.Properties['Subject'] -and $item.Subject) {
                $onderwerp = $item.Subject
                break
            }
        }

        # Dezelfde bevinding krijgt in elke run dezelfde id, zodat je er in een verslag naar kan verwijzen
        $tekst = "$ComputerName|$($eerste.SubjectType)|$($eerste.SubjectKey)".ToLowerInvariant()
        $hash = [System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes($tekst))

        [PSCustomObject]@{
            FindingId       = [System.Convert]::ToHexString($hash).Substring(0, 12)
            ComputerName    = $ComputerName
            Severity        = $ernst
            Score           = [int]$score
            SubjectType     = $eerste.SubjectType
            SubjectKey      = $eerste.SubjectKey
            Subject         = $onderwerp
            Rules           = $regelIds
            # Niet $signalen.MitreAttack (dotted-array-member access): onder Set-StrictMode
            # -Version Latest geeft dat een "property cannot be found"-fout zodra ALLE signalen
            # in de groep een LEGE MitreAttack-lijst hebben (bv. enkel VT-signalen, die geen
            # ATT&CK-techniek hebben) - een eigenaardigheid van PowerShell's strict mode bij het
            # samenvouwen van lege verzamelingen. ForEach-Object leest elk signaal apart en heeft
            # dat probleem niet.
            MitreAttack     = @($signalen | ForEach-Object { $_.MitreAttack } | Sort-Object -Unique)
            Signals         = $signalen
            Recommendations = @($Rule | Where-Object { $_.Id -in $regelIds } | ForEach-Object { $_.Recommendation })
        }
    }

    $bevindingen | Sort-Object -Property @{ Expression = { @('Kritiek', 'Waarschuwing', 'Info').IndexOf($_.Severity) } }, @{ Expression = 'Score'; Descending = $true }, Subject
}
