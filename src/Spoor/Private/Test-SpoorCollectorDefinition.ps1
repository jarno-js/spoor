function Test-SpoorCollectorDefinition {
    <#
    .SYNOPSIS
        Controleert of een collector voldoet aan het collectorcontract.

    .DESCRIPTION
        Controleert de metadata uit Collector.psd1 en het script Collect.ps1 (zie
        Collectors/README.md). Verzamelt alle fouten, zodat wie een collector schrijft ze in
        één keer ziet. Het script wordt enkel ontleed (geparsed) en nooit uitgevoerd.

    .PARAMETER Definition
        De inhoud van Collector.psd1 als hashtable.

    .PARAMETER Path
        De map van de collector.

    .PARAMETER ExistingId
        De Id's van de collectors die al geladen zijn, om dubbele te ontdekken.

    .EXAMPLE
        Test-SpoorCollectorDefinition -Definition $metadata -Path '.\Collectors\Processes'

        Geeft een object terug met IsValid en Errors.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $Definition,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $Path,

        [Parameter()]
        [AllowEmptyCollection()]
        [string[]]
        $ExistingId = @()
    )

    $fouten = [System.Collections.Generic.List[string]]::new()

    foreach ($veld in @('Id', 'Name', 'DisplayName', 'Description', 'Order', 'RequiresAdmin', 'Version')) {
        if (-not $Definition.Contains($veld) -or [string]::IsNullOrWhiteSpace("$($Definition[$veld])")) {
            $fouten.Add("Het verplichte veld '$veld' ontbreekt of is leeg.")
        }
    }

    if ($Definition.Contains('Id')) {
        if ("$($Definition.Id)" -cnotmatch '^C\d+$') {
            $fouten.Add("Id '$($Definition.Id)' is ongeldig: verwacht wordt een hoofdletter C gevolgd door een getal, bv. 'C1'.")
        } elseif ($Definition.Id -in $ExistingId) {
            $fouten.Add("Id '$($Definition.Id)' wordt al door een andere collector gebruikt.")
        }
    }

    # De mapnaam is de naam waaronder de configuratie de collector kent; die twee mogen niet verschillen
    $mapNaam = Split-Path -Path $Path -Leaf
    if ($Definition.Contains('Name') -and $Definition.Name -ne $mapNaam) {
        $fouten.Add("Name '$($Definition.Name)' komt niet overeen met de mapnaam '$mapNaam'.")
    }
    if ($Definition.Contains('Order') -and $Definition.Order -isnot [int]) {
        $fouten.Add("Order '$($Definition.Order)' moet een geheel getal zijn.")
    }
    # Een tekst als 'nee' zou PowerShell als $true behandelen
    if ($Definition.Contains('RequiresAdmin') -and $Definition.RequiresAdmin -isnot [bool]) {
        $fouten.Add('RequiresAdmin moet $true of $false zijn.')
    }
    if ($Definition.Contains('DefaultOptions') -and $Definition.DefaultOptions -isnot [hashtable]) {
        $fouten.Add('DefaultOptions moet een hashtable zijn (@{ ... }).')
    }

    if ($Definition.Contains('ReportProperties')) {
        $ongeldig = @($Definition.ReportProperties | Where-Object { $_ -isnot [string] -or [string]::IsNullOrWhiteSpace($_) })
        if (@($Definition.ReportProperties).Count -eq 0 -or $ongeldig.Count -gt 0) {
            $fouten.Add('ReportProperties moet een lijst met namen van eigenschappen zijn.')
        }
    }
    if ($Definition.Contains('ReportMaxRows') -and ($Definition.ReportMaxRows -isnot [int] -or $Definition.ReportMaxRows -lt 1)) {
        $fouten.Add('ReportMaxRows moet een geheel getal van minstens 1 zijn.')
    }
    if ($Definition.Contains('TimeoutSeconds') -and ($Definition.TimeoutSeconds -isnot [int] -or $Definition.TimeoutSeconds -lt 1)) {
        $fouten.Add('TimeoutSeconds moet een geheel getal van minstens 1 zijn.')
    }
    if ($Definition.Contains('TimelineProperties')) {
        foreach ($item in @($Definition.TimelineProperties)) {
            if ($item -isnot [hashtable] -or -not $item.Contains('Property') -or [string]::IsNullOrWhiteSpace("$($item.Property)") -or -not $item.Contains('Label') -or [string]::IsNullOrWhiteSpace("$($item.Label)")) {
                $fouten.Add("TimelineProperties moet een lijst van @{ Property = ...; Label = ... } zijn (SummaryProperty optioneel).")
                break
            }
        }
    }

    # Enkel een bestandsnaam: met '..\iets.exe' zou een collector een programma van buiten de
    # map met gecontroleerde tools kunnen laten kopiëren en uitvoeren
    foreach ($veld in @('RequiredTools', 'OptionalTools')) {
        if ($Definition.Contains($veld)) {
            $ongeldig = @($Definition[$veld] | Where-Object { $_ -isnot [string] -or $_ -notmatch '^[A-Za-z0-9._-]+\.exe$' })
            if (@($Definition[$veld]).Count -eq 0 -or $ongeldig.Count -gt 0) {
                $fouten.Add("$veld moet een lijst met bestandsnamen van programma's zijn, bv. @('tool.exe').")
            }
        }
    }
    if ($Definition.Contains('SkipToolsWhen') -and $Definition.SkipToolsWhen -isnot [hashtable]) {
        $fouten.Add('SkipToolsWhen moet een hashtable zijn (@{ Optie = waarde }).')
    }

    foreach ($veld in @('BaselineKeyProperty', 'BaselineSourceProperty')) {
        if ($Definition.Contains($veld) -and ($Definition[$veld] -isnot [string] -or [string]::IsNullOrWhiteSpace($Definition[$veld]))) {
            $fouten.Add("$veld moet de naam van een eigenschap zijn.")
        }
    }
    if ($Definition.Contains('BaselineCompareProperties')) {
        $ongeldig = @($Definition.BaselineCompareProperties | Where-Object { $_ -isnot [string] -or [string]::IsNullOrWhiteSpace($_) })
        if (@($Definition.BaselineCompareProperties).Count -eq 0 -or $ongeldig.Count -gt 0) {
            $fouten.Add('BaselineCompareProperties moet een lijst met namen van eigenschappen zijn.')
        }
    }
    # Zonder sleutel zou de rest stilzwijgend genegeerd worden
    if (-not $Definition.Contains('BaselineKeyProperty') -and ($Definition.Contains('BaselineCompareProperties') -or $Definition.Contains('BaselineSourceProperty'))) {
        $fouten.Add('BaselineCompareProperties en BaselineSourceProperty werken enkel samen met BaselineKeyProperty.')
    }

    $scriptPad = Join-Path -Path $Path -ChildPath 'Collect.ps1'
    if (-not (Test-Path -LiteralPath $scriptPad -PathType Leaf)) {
        $fouten.Add('Collect.ps1 ontbreekt.')
    } else {
        $syntaxFouten = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput((Get-Content -LiteralPath $scriptPad -Raw), [ref]$null, [ref]$syntaxFouten)
        if ($syntaxFouten) {
            $fouten.Add("Collect.ps1 bevat een syntaxfout op regel $($syntaxFouten[0].Extent.StartLineNumber): $($syntaxFouten[0].Message)")
        } elseif ($null -eq $ast.ParamBlock -or 'Options' -notin @($ast.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })) {
            $fouten.Add('Collect.ps1 heeft geen param-blok met $Options.')
        }
    }

    return [PSCustomObject]@{
        IsValid = ($fouten.Count -eq 0)
        Errors  = $fouten.ToArray()
    }
}
