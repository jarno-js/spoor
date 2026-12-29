function Get-SpoorCollector {
    <#
    .SYNOPSIS
        Ontdekt en laadt de beschikbare collectors.

    .DESCRIPTION
        Elke submap van Collectors/ is een collector (zie Collectors/README.md). Deze functie is
        de enige plaats waar de kern collectors ophaalt. Daardoor kent de kern geen enkele
        collector bij naam, en is een map toevoegen genoeg om Spoor uit te breiden.

        Een ongeldige collector wordt met een waarschuwing overgeslagen: een fout in één
        bouwsteen mag niet verhinderen dat de andere sporen verzameld worden.

    .PARAMETER Name
        Enkel de collectors met deze namen. Standaard alle.

    .PARAMETER Path
        De map met collectors. Enkel te overschrijven voor tests.

    .EXAMPLE
        Get-SpoorCollector

        Geeft alle geldige collectors terug, gesorteerd op Order (meest vluchtig eerst).

    .EXAMPLE
        Get-SpoorCollector -Name 'Processes'

        Geeft enkel de collector Processes terug.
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
        $Path = (Join-Path -Path $PSScriptRoot -ChildPath '..\Collectors')
    )

    $collectors = [System.Collections.Generic.List[PSCustomObject]]::new()

    # Altijd ALLE mappen valideren en pas daarna filteren op naam: anders zou een dubbele Id
    # enkel opvallen als beide collectors toevallig samen gevraagd worden.
    foreach ($map in (Get-ChildItem -Path $Path -Directory | Sort-Object -Property Name)) {
        try {
            $metadata = Import-PowerShellDataFile -LiteralPath (Join-Path -Path $map.FullName -ChildPath 'Collector.psd1') -ErrorAction Stop

            $validatie = Test-SpoorCollectorDefinition -Definition $metadata -Path $map.FullName -ExistingId @($collectors | ForEach-Object { $_.Id })
            if (-not $validatie.IsValid) {
                throw ($validatie.Errors -join ' ')
            }

            $standaardOpties = @{}
            if ($metadata.Contains('DefaultOptions')) {
                $standaardOpties = $metadata.DefaultOptions
            }

            # Een lege lijst betekent: het rapport kiest zelf de kolommen
            $rapportKolommen = @()
            if ($metadata.Contains('ReportProperties')) {
                $rapportKolommen = @($metadata.ReportProperties)
            }
            $rapportRijen = 50
            if ($metadata.Contains('ReportMaxRows')) {
                $rapportRijen = $metadata.ReportMaxRows
            }

            # Optionele velden met hun standaardwaarde. Zonder BaselineKeyProperty wordt een
            # collector nooit met een baseline vergeleken.
            $optioneel = @{
                RequiredTools             = @()
                OptionalTools             = @()
                SkipToolsWhen             = @{}
                BaselineKeyProperty       = $null
                BaselineCompareProperties = @()
                BaselineSourceProperty    = $null
                # $null = geen eigen maximale duur; dan geldt Connection.OperationTimeoutSeconds
                # uit de configuratie (zie Invoke-SpoorComputerCollection).
                TimeoutSeconds            = $null
                # Leeg = deze collector levert geen tijdlijnregels (zie Get-SpoorTimeline, deel 12)
                TimelineProperties        = @()
            }
            foreach ($veld in @($optioneel.Keys)) {
                if ($metadata.Contains($veld)) {
                    $optioneel[$veld] = $metadata[$veld]
                }
            }

            $collectors.Add([PSCustomObject]@{
                    Id                        = $metadata.Id
                    Name                      = $metadata.Name
                    DisplayName               = $metadata.DisplayName
                    Description               = $metadata.Description
                    Order                     = $metadata.Order
                    RequiresAdmin             = $metadata.RequiresAdmin
                    Version                   = $metadata.Version
                    DefaultOptions            = $standaardOpties
                    ReportProperties          = $rapportKolommen
                    ReportMaxRows             = $rapportRijen
                    RequiredTools             = @($optioneel.RequiredTools)
                    OptionalTools             = @($optioneel.OptionalTools)
                    SkipToolsWhen             = $optioneel.SkipToolsWhen
                    BaselineKeyProperty       = $optioneel.BaselineKeyProperty
                    BaselineCompareProperties = @($optioneel.BaselineCompareProperties)
                    BaselineSourceProperty    = $optioneel.BaselineSourceProperty
                    TimeoutSeconds            = $optioneel.TimeoutSeconds
                    TimelineProperties        = @($optioneel.TimelineProperties)
                    # Van tekst naar scriptblock, en niet dot-sourcen: het script mag hier nog
                    # niet uitgevoerd worden. Invoke-Command stuurt later de tekst van dit
                    # scriptblock naar de doel-pc, waar het bestand zelf niet bestaat.
                    ScriptBlock               = [scriptblock]::Create((Get-Content -LiteralPath (Join-Path -Path $map.FullName -ChildPath 'Collect.ps1') -Raw))
                    Path                      = $map.FullName
                })
        } catch {
            Write-SpoorLog -Message "Collector '$($map.Name)' wordt overgeslagen: $($_.Exception.Message)" -Level Warning -Component "Collector:$($map.Name)"
        }
    }

    $collectors |
        Where-Object { -not $Name -or $_.Name -in $Name } |
        Sort-Object -Property Order, Id
}
