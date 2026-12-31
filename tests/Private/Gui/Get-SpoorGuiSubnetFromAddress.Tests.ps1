BeforeAll {
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\..\src\Spoor\Spoor.psm1') -Force

    function Invoke-SpoorTestSubnet {
        param([string]$IPAddress, [int]$PrefixLength)
        InModuleScope -ModuleName Spoor -Parameters @{ A = $IPAddress; P = $PrefixLength } {
            param($A, $P)
            Get-SpoorGuiSubnetFromAddress -IPAddress $A -PrefixLength $P
        }
    }
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SpoorGuiSubnetFromAddress' {
    It 'leidt het /24-subnet af uit een adres en prefixlengte 24' {
        Invoke-SpoorTestSubnet -IPAddress '192.168.56.21' -PrefixLength 24 | Should -Be '192.168.56.0/24'
    }

    It 'leidt het /28-subnet af (geen vaste /24-aanname)' {
        Invoke-SpoorTestSubnet -IPAddress '192.168.56.21' -PrefixLength 28 | Should -Be '192.168.56.16/28'
    }

    It 'geeft het hele adres terug als netwerkadres bij /32' {
        Invoke-SpoorTestSubnet -IPAddress '192.168.56.21' -PrefixLength 32 | Should -Be '192.168.56.21/32'
    }

    It 'geeft 0.0.0.0 terug bij /0' {
        Invoke-SpoorTestSubnet -IPAddress '192.168.56.21' -PrefixLength 0 | Should -Be '0.0.0.0/0'
    }

    It 'weigert een ongeldig IPv4-adres' {
        { Invoke-SpoorTestSubnet -IPAddress 'niet-een-ip' -PrefixLength 24 } | Should -Throw -ExpectedMessage '*geldig IPv4-adres*'
    }
}
