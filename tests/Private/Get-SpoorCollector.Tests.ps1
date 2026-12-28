BeforeAll {
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1') -Force

    # Maakt een nep-collector op schijf. $Wijziging overschrijft velden; $null verwijdert een veld.
    function New-TestCollector {
        param(
            [string]$Map,
            [string]$Naam,
            [hashtable]$Wijziging = @{},
            [string]$Script = '[CmdletBinding()] param([hashtable]$Options) [PSCustomObject]@{ Waarde = 1 }'
        )
        $velden = [ordered]@{
            Id = "'C1'"; Name = "'$Naam'"; DisplayName = "'Test'"; Description = "'Test'"; Order = '10'
            RequiresAdmin = '$false'; Version = "'1.0.0'"; DefaultOptions = '@{ A = 1; B = 2 }'
        }
        foreach ($sleutel in $Wijziging.Keys) {
            if ($null -eq $Wijziging[$sleutel]) { $velden.Remove($sleutel) } else { $velden[$sleutel] = $Wijziging[$sleutel] }
        }
        $pad = Join-Path -Path $Map -ChildPath $Naam
        New-Item -ItemType Directory -Path $pad -Force | Out-Null
        $regels = foreach ($sleutel in $velden.Keys) { "    $sleutel = $($velden[$sleutel])" }
        "@{`n$($regels -join "`n")`n}" | Set-Content -Path (Join-Path -Path $pad -ChildPath 'Collector.psd1')
        if ($Script) { $Script | Set-Content -Path (Join-Path -Path $pad -ChildPath 'Collect.ps1') }
    }

    function Invoke-Loader {
        param([string[]]$Name)
        InModuleScope -ModuleName Spoor -Parameters @{ Pad = $script:Map; Naam = $Name } {
            param($Pad, $Naam)
            Get-SpoorCollector -Path $Pad -Name $Naam
        }
    }
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SpoorCollector' {
    BeforeEach {
        $script:Map = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString())
        New-Item -ItemType Directory -Path $script:Map | Out-Null
        Mock -ModuleName Spoor -CommandName Write-SpoorLog
    }

    It 'laadt een geldige collector met alle velden en een uitvoerbaar scriptblock' {
        New-TestCollector -Map $script:Map -Naam 'Alfa'
        $collector = Invoke-Loader
        $collector.Id | Should -Be 'C1'
        $collector.Name | Should -Be 'Alfa'
        $collector.Order | Should -Be 10
        $collector.RequiresAdmin | Should -Be $false
        $collector.DefaultOptions.A | Should -Be 1
        $collector.ScriptBlock | Should -BeOfType ([scriptblock])
        (& $collector.ScriptBlock -Options @{}).Waarde | Should -Be 1
        $collector.Path | Should -BeLike '*Alfa'
    }

    It 'sorteert numeriek op Order, niet op mapnaam' {
        New-TestCollector -Map $script:Map -Naam 'Alfa' -Wijziging @{ Order = '100' }
        New-TestCollector -Map $script:Map -Naam 'Beta' -Wijziging @{ Id = "'C2'"; Order = '9' }
        New-TestCollector -Map $script:Map -Naam 'Gamma' -Wijziging @{ Id = "'C3'"; Order = '20' }
        (Invoke-Loader).Name -join ',' | Should -Be 'Beta,Gamma,Alfa'
    }

    It 'filtert op naam' {
        New-TestCollector -Map $script:Map -Naam 'Alfa'
        New-TestCollector -Map $script:Map -Naam 'Beta' -Wijziging @{ Id = "'C2'" }
        (Invoke-Loader -Name 'Beta').Name | Should -Be 'Beta'
    }

    It 'geeft DefaultOptions een lege hashtable als het veld ontbreekt' {
        New-TestCollector -Map $script:Map -Naam 'Alfa' -Wijziging @{ DefaultOptions = $null }
        $collector = Invoke-Loader
        $collector.DefaultOptions | Should -BeOfType ([hashtable])
        $collector.DefaultOptions.Count | Should -Be 0
    }

    It 'slaat een ongeldige collector over met een waarschuwing en laadt de rest: <Reden>' -ForEach @(
        @{ Reden = 'ontbrekend veld'; Wijziging = @{ Version = $null }; Melding = "'Version' ontbreekt" }
        @{ Reden = 'dubbele Id'; Wijziging = @{ Id = "'C1'" }; Melding = 'al door een andere collector' }
        @{ Reden = 'ongeldige Id'; Wijziging = @{ Id = "'X9'" }; Melding = "'X9' is ongeldig" }
        @{ Reden = 'Name anders dan de map'; Wijziging = @{ Name = "'Anders'" }; Melding = 'mapnaam' }
        @{ Reden = 'Order geen getal'; Wijziging = @{ Order = "'tien'" }; Melding = 'geheel getal' }
        @{ Reden = 'RequiresAdmin geen bool'; Wijziging = @{ RequiresAdmin = "'nee'" }; Melding = 'RequiresAdmin' }
        @{ Reden = 'lege ReportProperties'; Wijziging = @{ ReportProperties = '@()' }; Melding = 'ReportProperties' }
        @{ Reden = 'ReportMaxRows nul'; Wijziging = @{ ReportMaxRows = '0' }; Melding = 'ReportMaxRows' }
        @{ Reden = 'TimeoutSeconds nul'; Wijziging = @{ TimeoutSeconds = '0' }; Melding = 'TimeoutSeconds' }
        @{ Reden = 'TimeoutSeconds geen getal'; Wijziging = @{ TimeoutSeconds = "'lang'" }; Melding = 'TimeoutSeconds' }
        @{ Reden = 'tool met een pad'; Wijziging = @{ RequiredTools = "@('..\kwaad.exe')" }; Melding = 'RequiredTools' }
        @{ Reden = 'SkipToolsWhen geen hashtable'; Wijziging = @{ SkipToolsWhen = "'x'" }; Melding = 'SkipToolsWhen' }
        @{ Reden = 'lege BaselineKeyProperty'; Wijziging = @{ BaselineKeyProperty = "''" }; Melding = 'BaselineKeyProperty' }
        @{ Reden = 'vergelijken zonder sleutel'; Wijziging = @{ BaselineCompareProperties = "@('A')" }; Melding = 'enkel samen met BaselineKeyProperty' }
        @{ Reden = 'ontbrekende Collect.ps1'; Script = ''; Melding = 'Collect.ps1 ontbreekt' }
        @{ Reden = 'geen param met Options'; Script = 'param($Iets) 1'; Melding = 'param-blok' }
        @{ Reden = 'syntaxfout'; Script = 'param($Options) if ('; Melding = 'syntaxfout' }
    ) {
        New-TestCollector -Map $script:Map -Naam 'Alfa'
        $parameters = @{ Wijziging = @{ Id = "'C2'" } }
        if ($_.ContainsKey('Wijziging')) { foreach ($sleutel in $_.Wijziging.Keys) { $parameters.Wijziging[$sleutel] = $_.Wijziging[$sleutel] } }
        if ($_.ContainsKey('Script')) { $parameters.Script = $_.Script }
        New-TestCollector -Map $script:Map -Naam 'Kapot' @parameters

        (Invoke-Loader).Name | Should -Be 'Alfa'
        Should -Invoke -ModuleName Spoor -CommandName Write-SpoorLog -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'Warning' -and $Message -like "*Kapot*$Melding*"
        }
    }

    It 'neemt de rapportvelden over, met standaardwaarden als ze ontbreken' {
        New-TestCollector -Map $script:Map -Naam 'Alfa' -Wijziging @{ ReportProperties = "@('B', 'A')"; ReportMaxRows = '5' }
        New-TestCollector -Map $script:Map -Naam 'Beta' -Wijziging @{ Id = "'C2'" }
        $alfa, $beta = Invoke-Loader
        $alfa.ReportProperties -join ',' | Should -Be 'B,A'
        $alfa.ReportMaxRows | Should -Be 5
        $beta.ReportProperties.Count | Should -Be 0
        $beta.ReportMaxRows | Should -Be 50
    }

    It 'neemt tools en baselinevelden over, met lege standaardwaarden' {
        New-TestCollector -Map $script:Map -Naam 'Alfa' -Wijziging @{ OptionalTools = "@('tool.exe')"; BaselineKeyProperty = "'Key'"; BaselineCompareProperties = "@('A', 'B')" }
        New-TestCollector -Map $script:Map -Naam 'Beta' -Wijziging @{ Id = "'C2'" }
        $alfa, $beta = Invoke-Loader
        $alfa.OptionalTools | Should -Be 'tool.exe'
        $alfa.BaselineKeyProperty | Should -Be 'Key'
        $alfa.BaselineCompareProperties -join ',' | Should -Be 'A,B'
        $beta.RequiredTools.Count | Should -Be 0
        $beta.BaselineKeyProperty | Should -BeNullOrEmpty
    }

    It 'neemt TimeoutSeconds over als die er is, en geeft anders $null (Connection.OperationTimeoutSeconds geldt dan)' {
        New-TestCollector -Map $script:Map -Naam 'Alfa' -Wijziging @{ TimeoutSeconds = '900' }
        New-TestCollector -Map $script:Map -Naam 'Beta' -Wijziging @{ Id = "'C2'" }
        $alfa, $beta = Invoke-Loader
        $alfa.TimeoutSeconds | Should -Be 900
        $beta.TimeoutSeconds | Should -BeNullOrEmpty
    }

    It 'geeft enkel de autostarts en accounts een baseline, en vergelijkt geen vanzelf wijzigende tijdstippen' {
        $metBaseline = @(InModuleScope -ModuleName Spoor { Get-SpoorCollector } | Where-Object BaselineKeyProperty)
        $metBaseline.Name -join ',' | Should -Be 'Autostarts,Accounts'
        $metBaseline.BaselineCompareProperties | Should -Not -Contain 'LastLogon'
        $metBaseline.BaselineCompareProperties | Should -Not -Contain 'LastModified'
    }

    It 'slaat een map zonder Collector.psd1 over' {
        New-TestCollector -Map $script:Map -Naam 'Alfa'
        New-Item -ItemType Directory -Path (Join-Path -Path $script:Map -ChildPath 'Leeg') | Out-Null
        (Invoke-Loader).Name | Should -Be 'Alfa'
    }

    It 'vindt de meegeleverde collectors, allemaal geldig en met de meest vluchtige eerst' {
        $collectors = InModuleScope -ModuleName Spoor { Get-SpoorCollector }
        $aantalMappen = @(Get-ChildItem -Path (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Collectors') -Directory).Count
        $collectors.Count | Should -Be $aantalMappen
        $collectors.Name.IndexOf('Processes') | Should -BeLessThan $collectors.Name.IndexOf('System')
        Should -Invoke -ModuleName Spoor -CommandName Write-SpoorLog -Times 0
    }
}

Describe 'Test-SpoorCollectorDefinition' {
    It 'meldt alle fouten tegelijk' {
        $resultaat = InModuleScope -ModuleName Spoor -Parameters @{ Pad = $TestDrive } {
            param($Pad)
            Test-SpoorCollectorDefinition -Definition @{ Id = 'fout'; Order = 'x' } -Path $Pad
        }
        $resultaat.IsValid | Should -Be $false
        $resultaat.Errors.Count | Should -BeGreaterThan 5
    }
}

Describe 'Get-SpoorCollectorOption' {
    It 'overschrijft enkel de opgegeven sleutels en wijzigt de standaardwaarden zelf niet' {
        InModuleScope -ModuleName Spoor {
            $collector = [PSCustomObject]@{ Name = 'Alfa'; DefaultOptions = @{ A = 1; B = 2 } }
            $opties = Get-SpoorCollectorOption -Collector $collector -Config @{ Collectors = @{ Enabled = @('Alfa'); Options = @{ Alfa = @{ B = 99 } } } }
            $opties.A | Should -Be 1
            $opties.B | Should -Be 99
            $collector.DefaultOptions.B | Should -Be 2
        }
    }

    It 'geeft de standaardwaarden terug zonder Collectors.Options' {
        InModuleScope -ModuleName Spoor {
            $collector = [PSCustomObject]@{ Name = 'Alfa'; DefaultOptions = @{ A = 1 } }
            (Get-SpoorCollectorOption -Collector $collector -Config @{ Collectors = @{ Enabled = @('Alfa') } }).A | Should -Be 1
        }
    }
}
