function Test-SpoorRuleDefinition {
    <#
    .SYNOPSIS
        Controleert of een detectieregel voldoet aan het regelcontract.

    .DESCRIPTION
        Controleert de metadata uit Rule.psd1 en het script Evaluate.ps1 (zie Rules/README.md) en
        verzamelt alle fouten. Het script wordt enkel ontleed en nooit uitgevoerd.

    .PARAMETER Definition
        De inhoud van Rule.psd1 als hashtable.

    .PARAMETER Path
        De map van de regel.

    .PARAMETER ExistingId
        De Id's van de regels die al geladen zijn, om dubbele te ontdekken.

    .EXAMPLE
        Test-SpoorRuleDefinition -Definition $metadata -Path '.\Rules\MijnRegel'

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

    foreach ($veld in @('Id', 'Name', 'DisplayName', 'Description', 'RequiredCollectors', 'MitreAttack', 'Recommendation', 'DefaultWeight', 'Version')) {
        if (-not $Definition.Contains($veld) -or [string]::IsNullOrWhiteSpace("$($Definition[$veld])")) {
            $fouten.Add("Het verplichte veld '$veld' ontbreekt of is leeg.")
        }
    }

    if ($Definition.Contains('Id')) {
        if ("$($Definition.Id)" -cnotmatch '^R\d+$') {
            $fouten.Add("Id '$($Definition.Id)' is ongeldig: verwacht wordt een hoofdletter R gevolgd door een getal, bv. 'R1'.")
        } elseif ($Definition.Id -in $ExistingId) {
            $fouten.Add("Id '$($Definition.Id)' wordt al door een andere regel gebruikt.")
        }
    }
    $mapNaam = Split-Path -Path $Path -Leaf
    if ($Definition.Contains('Name') -and $Definition.Name -ne $mapNaam) {
        $fouten.Add("Name '$($Definition.Name)' komt niet overeen met de mapnaam '$mapNaam'.")
    }
    if ($Definition.Contains('RequiredCollectorsMode') -and $Definition.RequiredCollectorsMode -notin @('Any', 'All')) {
        $fouten.Add("RequiredCollectorsMode moet 'Any' of 'All' zijn.")
    }
    if ($Definition.Contains('UsesBaseline') -and $Definition.UsesBaseline -isnot [bool]) {
        $fouten.Add('UsesBaseline moet $true of $false zijn.')
    }
    if ($Definition.Contains('DefaultWeight') -and ($Definition.DefaultWeight -isnot [int] -or $Definition.DefaultWeight -lt 1)) {
        $fouten.Add('DefaultWeight moet een geheel getal van minstens 1 zijn.')
    }
    if ($Definition.Contains('DefaultOptions') -and $Definition.DefaultOptions -isnot [hashtable]) {
        $fouten.Add('DefaultOptions moet een hashtable zijn (@{ ... }).')
    }
    if ($Definition.Contains('MitreAttack')) {
        foreach ($techniek in @($Definition.MitreAttack)) {
            if ("$techniek" -cnotmatch '^T\d{4}(\.\d{3})?$') {
                $fouten.Add("MitreAttack '$techniek' is ongeldig: verwacht wordt bv. 'T1036' of 'T1053.005'.")
            }
        }
    }

    $scriptPad = Join-Path -Path $Path -ChildPath 'Evaluate.ps1'
    if (-not (Test-Path -LiteralPath $scriptPad -PathType Leaf)) {
        $fouten.Add('Evaluate.ps1 ontbreekt.')
    } else {
        $syntaxFouten = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput((Get-Content -LiteralPath $scriptPad -Raw), [ref]$null, [ref]$syntaxFouten)
        if ($syntaxFouten) {
            $fouten.Add("Evaluate.ps1 bevat een syntaxfout op regel $($syntaxFouten[0].Extent.StartLineNumber): $($syntaxFouten[0].Message)")
        } elseif ($null -eq $ast.ParamBlock -or 'Context' -notin @($ast.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })) {
            $fouten.Add('Evaluate.ps1 heeft geen param-blok met $Context.')
        } else {
            # Een regel beoordeelt enkel wat hij krijgt. Zo geeft dezelfde run altijd hetzelfde
            # resultaat en lekken er geen gegevens van een onderzoek naar buiten. Dit vangt
            # vergissingen op; het is geen beveiliging tegen een kwaadwillige regel.
            $opdrachten = $ast.FindAll({ param($Knoop) $Knoop -is [System.Management.Automation.Language.CommandAst] }, $true)
            foreach ($opdracht in $opdrachten) {
                $naam = $opdracht.GetCommandName()
                if ($naam -match '-Spoor' -or $naam -in @('Invoke-WebRequest', 'Invoke-RestMethod', 'Invoke-Command', 'Test-NetConnection', 'Resolve-DnsName')) {
                    $fouten.Add("Evaluate.ps1 gebruikt $naam. Een regel mag geen functies van Spoor en geen netwerk gebruiken.")
                }
            }
        }
    }

    return [PSCustomObject]@{
        IsValid = ($fouten.Count -eq 0)
        Errors  = $fouten.ToArray()
    }
}
