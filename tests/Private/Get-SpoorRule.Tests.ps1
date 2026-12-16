BeforeAll {
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1') -Force

    # Maakt een nep-regel op schijf. $Wijziging overschrijft velden; $null verwijdert een veld.
    function New-TestRegel {
        param(
            [string]$Naam,
            [hashtable]$Wijziging = @{},
            [string]$Script = '[CmdletBinding()] param([hashtable]$Context) $Context.ComputerName'
        )
        $velden = [ordered]@{
            Id = "'R1'"; Name = "'$Naam'"; DisplayName = "'Test'"; Description = "'Test'"; RequiredCollectors = "@('A')"
            MitreAttack = "@('T1036')"; Recommendation = "'Kijk na'"; DefaultWeight = '2'; Version = "'1.0.0'"
        }
        foreach ($sleutel in $Wijziging.Keys) {
            if ($null -eq $Wijziging[$sleutel]) { $velden.Remove($sleutel) } else { $velden[$sleutel] = $Wijziging[$sleutel] }
        }
        $pad = Join-Path -Path $script:Map -ChildPath $Naam
        New-Item -ItemType Directory -Path $pad -Force | Out-Null
        $regels = foreach ($sleutel in $velden.Keys) { "    $sleutel = $($velden[$sleutel])" }
        "@{`n$($regels -join "`n")`n}" | Set-Content -Path (Join-Path -Path $pad -ChildPath 'Rule.psd1')
        if ($Script) { $Script | Set-Content -Path (Join-Path -Path $pad -ChildPath 'Evaluate.ps1') }
    }

    function Invoke-Loader {
        param([string[]]$Name)
        InModuleScope -ModuleName Spoor -Parameters @{ Pad = $script:Map; Naam = $Name } {
            param($Pad, $Naam)
            Get-SpoorRule -Path $Pad -Name $Naam
        }
    }
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SpoorRule' {
    BeforeEach {
        $script:Map = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString())
        New-Item -ItemType Directory -Path $script:Map | Out-Null
        Mock -ModuleName Spoor -CommandName Write-SpoorLog
    }

    It 'laadt een geldige regel, met standaardwaarden en een uitvoerbaar scriptblock' {
        New-TestRegel -Naam 'Alfa'
        $regel = Invoke-Loader
        $regel.Id | Should -Be 'R1'
        $regel.RequiredCollectorsMode | Should -Be 'All'
        $regel.UsesBaseline | Should -Be $false
        $regel.DefaultOptions.Count | Should -Be 0
        & $regel.ScriptBlock -Context @{ ComputerName = 'PC-01' } | Should -Be 'PC-01'
    }

    It 'sorteert op nummer en filtert op naam' {
        New-TestRegel -Naam 'Alfa' -Wijziging @{ Id = "'R10'" }
        New-TestRegel -Naam 'Beta' -Wijziging @{ Id = "'R2'" }
        (Invoke-Loader).Name -join ',' | Should -Be 'Beta,Alfa'
        (Invoke-Loader -Name 'Alfa').Name | Should -Be 'Alfa'
    }

    It 'slaat een ongeldige regel over met een waarschuwing: <Fout>' -ForEach @(
        @{ Wijziging = @{ Recommendation = $null }; Fout = "'Recommendation' ontbreekt" }
        @{ Wijziging = @{ Id = "'X1'" }; Fout = "Id 'X1' is ongeldig" }
        @{ Wijziging = @{ Name = "'Anders'" }; Fout = 'komt niet overeen met de mapnaam' }
        @{ Wijziging = @{ RequiredCollectorsMode = "'Soms'" }; Fout = "'Any' of 'All'" }
        @{ Wijziging = @{ UsesBaseline = "'ja'" }; Fout = 'UsesBaseline' }
        @{ Wijziging = @{ MitreAttack = "@('1036')" }; Fout = "MitreAttack '1036'" }
        @{ Wijziging = @{ DefaultWeight = '0' }; Fout = 'DefaultWeight' }
        @{ Wijziging = @{ DefaultOptions = "'x'" }; Fout = 'DefaultOptions' }
        @{ Script = ''; Fout = 'Evaluate.ps1 ontbreekt' }
        @{ Script = 'param([hashtable]$Context) if ('; Fout = 'syntaxfout' }
        @{ Script = 'param([hashtable]$Options) 1'; Fout = 'geen param-blok met \$Context' }
        @{ Script = 'param([hashtable]$Context) Get-SpoorConfig'; Fout = 'gebruikt Get-SpoorConfig' }
        @{ Script = 'param([hashtable]$Context) Invoke-WebRequest x'; Fout = 'gebruikt Invoke-WebRequest' }
    ) {
        New-TestRegel -Naam 'Goed' -Wijziging @{ Id = "'R9'" }
        $extra = @{}
        if ($null -ne $_['Wijziging']) { $extra.Wijziging = $_['Wijziging'] }
        if ($null -ne $_['Script']) { $extra.Script = $_['Script'] }
        New-TestRegel -Naam 'Kapot' @extra
        $global:SpoorTestFout = $Fout
        (Invoke-Loader).Name | Should -Be 'Goed'
        Should -Invoke -ModuleName Spoor -CommandName Write-SpoorLog -Times 1 -Exactly -ParameterFilter { $Level -eq 'Warning' -and $Message -match "'Kapot'.*$global:SpoorTestFout" }
        Remove-Variable -Name SpoorTestFout -Scope Global
    }

    It 'weigert een tweede regel met dezelfde Id' {
        New-TestRegel -Naam 'Alfa'
        New-TestRegel -Naam 'Beta'
        (Invoke-Loader).Name | Should -Be 'Alfa'
    }

    It 'laadt alle echte regels zonder waarschuwing' {
        $script:Map = Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Rules'
        @(Invoke-Loader).Count | Should -Be @(Get-ChildItem -Path $script:Map -Directory).Count
        Should -Invoke -ModuleName Spoor -CommandName Write-SpoorLog -Times 0
    }
}
