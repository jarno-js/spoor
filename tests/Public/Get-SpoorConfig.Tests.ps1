BeforeAll {
    $script:ModulePath = Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1'
    Import-Module -Name $script:ModulePath -Force

    function Write-TestConfig {
        param(
            [string] $Pad,
            [string] $Omgeving = 'Workgroup',
            [string] $LogPad = '.\Output\Logs',
            [string] $OutputPad = '.\Output'
        )
        @"
@{
    Environment    = '$Omgeving'
    ManagementHost = @{ IPAddress = '192.168.1.10' }
    Computers      = @(@{ Name = 'PC-01'; Role = 'Bureau' })
    Collectors     = @{ Enabled = @() }
    Rules          = @{ Enabled = @() }
    Logging        = @{ Level = 'Info'; Path = '$LogPad'; RetentionDays = 30 }
    Output         = @{ Path = '$OutputPad' }
}
"@ | Set-Content -Path $Pad -Encoding utf8
    }
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SpoorConfig - zoekvolgorde' {
    BeforeEach {
        $script:OudeSpoorConfigEnv = $env:SPOOR_CONFIG
        $env:SPOOR_CONFIG = $null
    }

    AfterEach {
        $env:SPOOR_CONFIG = $script:OudeSpoorConfigEnv
    }

    It 'gebruikt de -Path parameter wanneer die opgegeven is, zelfs als SPOOR_CONFIG ook gezet is' {
        $padViaParameter = Join-Path -Path $TestDrive -ChildPath 'via-parameter.psd1'
        $padViaOmgeving = Join-Path -Path $TestDrive -ChildPath 'via-omgeving.psd1'
        Write-TestConfig -Pad $padViaParameter
        Write-TestConfig -Pad $padViaOmgeving

        $env:SPOOR_CONFIG = $padViaOmgeving

        $config = Get-SpoorConfig -Path $padViaParameter
        $config.Logging.Path | Should -Match ([regex]::Escape((Split-Path -Path $padViaParameter -Parent)))
    }

    It 'geeft Tools.Path een absoluut pad naast het configbestand, ook als de sleutel ontbreekt' {
        $pad = Join-Path -Path $TestDrive -ChildPath 'tools.psd1'
        Write-TestConfig -Pad $pad
        (Get-SpoorConfig -Path $pad).Tools.Path | Should -Be (Join-Path -Path (Split-Path -Path (Resolve-Path -Path $pad).Path -Parent) -ChildPath 'Tools')
    }

    It 'gebruikt de omgevingsvariabele SPOOR_CONFIG wanneer er geen -Path opgegeven is' {
        $padViaOmgeving = Join-Path -Path $TestDrive -ChildPath 'via-omgeving2.psd1'
        Write-TestConfig -Pad $padViaOmgeving
        $env:SPOOR_CONFIG = $padViaOmgeving

        { Get-SpoorConfig } | Should -Not -Throw
    }

    It 'gebruikt Spoor.config.psd1 in de huidige map als laatste optie' {
        $map = Join-Path -Path $TestDrive -ChildPath 'huidige-map'
        New-Item -ItemType Directory -Path $map -Force | Out-Null
        $padInHuidigeMap = Join-Path -Path $map -ChildPath 'Spoor.config.psd1'
        Write-TestConfig -Pad $padInHuidigeMap

        Push-Location -Path $map
        try {
            { Get-SpoorConfig } | Should -Not -Throw
        } finally {
            Pop-Location
        }
    }
}

Describe 'Get-SpoorConfig - padomzetting' {
    It 'zet relatieve Logging.Path en Output.Path om naar absolute paden' {
        $pad = Join-Path -Path $TestDrive -ChildPath 'relatief.psd1'
        Write-TestConfig -Pad $pad -LogPad '.\Output\Logs' -OutputPad '.\Output'

        $config = Get-SpoorConfig -Path $pad

        [System.IO.Path]::IsPathRooted($config.Logging.Path) | Should -Be $true
        [System.IO.Path]::IsPathRooted($config.Output.Path) | Should -Be $true
        $config.Logging.Path | Should -Match ([regex]::Escape($TestDrive))
    }
}

Describe 'Get-SpoorConfig - foutafhandeling' {
    It 'gooit één terminating error met alle fouten bij een ongeldige configuratie' {
        $pad = Join-Path -Path $TestDrive -ChildPath 'ongeldig.psd1'
        Write-TestConfig -Pad $pad -Omgeving 'NietBestaand'

        { Get-SpoorConfig -Path $pad } | Should -Throw -ExpectedMessage '*NietBestaand*'
    }

    It 'gooit een fout wanneer er geen configuratiebestand gevonden wordt' {
        $pad = Join-Path -Path $TestDrive -ChildPath 'onbestaand.psd1'
        { Get-SpoorConfig -Path $pad } | Should -Throw
    }
}
