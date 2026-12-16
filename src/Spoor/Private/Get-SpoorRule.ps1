function Get-SpoorRule {
    <#
    .SYNOPSIS
        Ontdekt en laadt de beschikbare detectieregels.

    .DESCRIPTION
        Elke submap van Rules/ is een regel (zie Rules/README.md). Deze functie is de enige plaats
        waar de kern regels ophaalt, net zoals Get-SpoorCollector voor collectors. Een ongeldige
        regel wordt met een waarschuwing overgeslagen.

    .PARAMETER Name
        Enkel de regels met deze namen. Standaard alle.

    .PARAMETER Path
        De map met regels. Enkel te overschrijven voor tests.

    .EXAMPLE
        Get-SpoorRule

        Geeft alle geldige regels terug, gesorteerd op hun nummer.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter()]
        [string[]]
        $Name,

        [Parameter()]
        [ValidateNotNullOrEmpty()]
        [string]
        $Path = (Join-Path -Path $PSScriptRoot -ChildPath '..\Rules')
    )

    $regels = [System.Collections.Generic.List[PSCustomObject]]::new()
    foreach ($map in (Get-ChildItem -Path $Path -Directory | Sort-Object -Property Name)) {
        try {
            $metadata = Import-PowerShellDataFile -LiteralPath (Join-Path -Path $map.FullName -ChildPath 'Rule.psd1') -ErrorAction Stop

            $validatie = Test-SpoorRuleDefinition -Definition $metadata -Path $map.FullName -ExistingId @($regels | ForEach-Object { $_.Id })
            if (-not $validatie.IsValid) {
                throw ($validatie.Errors -join ' ')
            }

            $optioneel = @{ RequiredCollectorsMode = 'All'; UsesBaseline = $false; DefaultOptions = @{} }
            foreach ($veld in @($optioneel.Keys)) {
                if ($metadata.Contains($veld)) {
                    $optioneel[$veld] = $metadata[$veld]
                }
            }

            $regels.Add([PSCustomObject]@{
                    Id                     = $metadata.Id
                    Name                   = $metadata.Name
                    DisplayName            = $metadata.DisplayName
                    Description            = $metadata.Description
                    RequiredCollectors     = @($metadata.RequiredCollectors)
                    RequiredCollectorsMode = $optioneel.RequiredCollectorsMode
                    UsesBaseline           = $optioneel.UsesBaseline
                    MitreAttack            = @($metadata.MitreAttack)
                    Recommendation         = $metadata.Recommendation
                    DefaultWeight          = $metadata.DefaultWeight
                    Version                = $metadata.Version
                    DefaultOptions         = $optioneel.DefaultOptions
                    ScriptBlock            = [scriptblock]::Create((Get-Content -LiteralPath (Join-Path -Path $map.FullName -ChildPath 'Evaluate.ps1') -Raw))
                    Path                   = $map.FullName
                })
        } catch {
            Write-SpoorLog -Message "Regel '$($map.Name)' wordt overgeslagen: $($_.Exception.Message)" -Level Warning -Component "Rule:$($map.Name)"
        }
    }

    $regels |
        Where-Object { -not $Name -or $_.Name -in $Name } |
        Sort-Object -Property { [int]$_.Id.Substring(1) }
}
