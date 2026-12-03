BeforeAll {
    $script:ModulePath = Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1'
    $script:ExampleConfigPath = Join-Path -Path $PSScriptRoot -ChildPath '..\..\config\Spoor.config.example.psd1'
    Import-Module -Name $script:ModulePath -Force

    function New-GeldigeTestConfig {
        @{
            Environment    = 'Workgroup'
            ManagementHost = @{ IPAddress = '192.168.1.10' }
            Computers      = @(
                @{ Name = 'PC-01'; Role = 'Bureau' }
                @{ Name = 'PC-02'; Role = 'Kassa' }
            )
            Collectors     = @{ Enabled = @('System') }
            Rules          = @{ Enabled = @() }
            Logging        = @{ Level = 'Info'; Path = '.\Output\Logs'; RetentionDays = 30 }
            Output         = @{ Path = '.\Output' }
            AllowedPorts   = @{ Global = @(53, 80, 443); PerProcess = @{ 'Teams.exe' = @(3478, 3479) } }
        }
    }
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Test-SpoorConfig' {
    It 'keurt de voorbeeldconfiguratie goed' {
        $resultaat = Test-SpoorConfig -Path $script:ExampleConfigPath
        $resultaat.IsValid | Should -Be $true
        $resultaat.Errors | Should -BeNullOrEmpty
    }

    It 'keurt een geldige configuratie goed' {
        $resultaat = Test-SpoorConfig -Config (New-GeldigeTestConfig)
        $resultaat.IsValid | Should -Be $true
    }

    It 'meldt een ontbrekende verplichte sleutel' {
        $config = New-GeldigeTestConfig
        $config.Remove('Logging')
        $resultaat = Test-SpoorConfig -Config $config
        $resultaat.IsValid | Should -Be $false
        $resultaat.Errors | Should -Contain "De verplichte sleutel 'Logging' ontbreekt in de configuratie."
    }

    It 'meldt een ongeldig IP-adres' {
        $config = New-GeldigeTestConfig
        $config.ManagementHost.IPAddress = '999.999.999.999'
        $resultaat = Test-SpoorConfig -Config $config
        $resultaat.IsValid | Should -Be $false
        ($resultaat.Errors -join ' ') | Should -Match 'IPv4-adres'
    }

    It 'meldt een te lange computernaam' {
        $config = New-GeldigeTestConfig
        $config.Computers = @(@{ Name = 'DIT-IS-EEN-VEEL-TE-LANGE-NAAM'; Role = 'Bureau' })
        $resultaat = Test-SpoorConfig -Config $config
        $resultaat.IsValid | Should -Be $false
        ($resultaat.Errors -join ' ') | Should -Match 'NetBIOS-naam'
    }

    It 'meldt een dubbele computernaam' {
        $config = New-GeldigeTestConfig
        $config.Computers = @(
            @{ Name = 'PC-01'; Role = 'Bureau' }
            @{ Name = 'PC-01'; Role = 'Kassa' }
        )
        $resultaat = Test-SpoorConfig -Config $config
        $resultaat.IsValid | Should -Be $false
        ($resultaat.Errors -join ' ') | Should -Match 'meermaals'
    }

    It 'meldt een ongeldige poort' {
        $config = New-GeldigeTestConfig
        $config.AllowedPorts.Global = @(70000)
        $resultaat = Test-SpoorConfig -Config $config
        $resultaat.IsValid | Should -Be $false
        ($resultaat.Errors -join ' ') | Should -Match 'poortnummer'
    }

    It 'meldt een onbekend log-niveau' {
        $config = New-GeldigeTestConfig
        $config.Logging.Level = 'Kritiek'
        $resultaat = Test-SpoorConfig -Config $config
        $resultaat.IsValid | Should -Be $false
        ($resultaat.Errors -join ' ') | Should -Match 'Logging.Level'
    }

    It 'meldt een onbestaande omgeving' {
        $config = New-GeldigeTestConfig
        $config.Environment = 'NietBestaandeOmgeving'
        $resultaat = Test-SpoorConfig -Config $config
        $resultaat.IsValid | Should -Be $false
        ($resultaat.Errors -join ' ') | Should -Match 'omgeving'
    }

    It 'meldt alle fouten tegelijk bij meerdere problemen' {
        $config = New-GeldigeTestConfig
        $config.ManagementHost.IPAddress = 'ongeldig'
        $config.Logging.Level = 'Kritiek'
        $config.Environment = 'NietBestaandeOmgeving'
        $resultaat = Test-SpoorConfig -Config $config
        $resultaat.IsValid | Should -Be $false
        $resultaat.Errors.Count | Should -BeGreaterOrEqual 3
    }
}
