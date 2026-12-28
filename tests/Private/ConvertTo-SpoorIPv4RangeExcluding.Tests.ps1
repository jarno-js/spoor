BeforeAll {
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1') -Force

    function Get-SpoorIPv4Range {
        param([string]$ExcludedAddress)
        InModuleScope -ModuleName Spoor -Parameters @{ A = $ExcludedAddress } {
            param($A)
            ConvertTo-SpoorIPv4RangeExcluding -ExcludedAddress $A
        }
    }
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'ConvertTo-SpoorIPv4RangeExcluding' {
    It 'splitst het bereik in twee stukken rond een gewoon adres' {
        $bereiken = @(Get-SpoorIPv4Range -ExcludedAddress '192.168.0.210')
        $bereiken.Count | Should -Be 2
        $bereiken[0] | Should -Be '0.0.0.0-192.168.0.209'
        $bereiken[1] | Should -Be '192.168.0.211-255.255.255.255'
    }

    It 'geeft maar één bereik als het uitgesloten adres het EERSTE adres is (0.0.0.0)' {
        $bereiken = @(Get-SpoorIPv4Range -ExcludedAddress '0.0.0.0')
        $bereiken.Count | Should -Be 1
        $bereiken[0] | Should -Be '0.0.0.1-255.255.255.255'
    }

    It 'geeft maar één bereik als het uitgesloten adres het LAATSTE adres is (255.255.255.255)' {
        $bereiken = @(Get-SpoorIPv4Range -ExcludedAddress '255.255.255.255')
        $bereiken.Count | Should -Be 1
        $bereiken[0] | Should -Be '0.0.0.0-255.255.255.254'
    }

    It 'werkt correct als het laatste octet .0 is' {
        $bereiken = @(Get-SpoorIPv4Range -ExcludedAddress '192.168.1.0')
        $bereiken[0] | Should -Be '0.0.0.0-192.168.0.255'
        $bereiken[1] | Should -Be '192.168.1.1-255.255.255.255'
    }

    It 'werkt correct als het laatste octet .255 is' {
        $bereiken = @(Get-SpoorIPv4Range -ExcludedAddress '192.168.1.255')
        $bereiken[0] | Should -Be '0.0.0.0-192.168.1.254'
        $bereiken[1] | Should -Be '192.168.2.0-255.255.255.255'
    }

    It 'dekt samen met het uitgesloten adres opnieuw exact het volledige bereik' {
        $bereiken = @(Get-SpoorIPv4Range -ExcludedAddress '10.20.30.40')
        $bereiken[0] | Should -Match '^0\.0\.0\.0-'
        $bereiken[1] | Should -Match '-255\.255\.255\.255$'
        $bereiken[0] | Should -Be '0.0.0.0-10.20.30.39'
        $bereiken[1] | Should -Be '10.20.30.41-255.255.255.255'
    }

    It 'weigert een ongeldig IPv4-adres' {
        { Get-SpoorIPv4Range -ExcludedAddress 'niet-een-ip' } | Should -Throw -ExpectedMessage '*geldig IPv4-adres*'
    }
}
