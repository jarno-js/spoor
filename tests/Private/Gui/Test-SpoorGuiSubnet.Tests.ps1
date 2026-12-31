BeforeAll {
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\..\src\Spoor\Spoor.psm1') -Force

    function Invoke-SpoorTestSubnetCheck {
        param([string]$Subnet)
        InModuleScope -ModuleName Spoor -Parameters @{ S = $Subnet } {
            param($S)
            Test-SpoorGuiSubnet -Subnet $S
        }
    }
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Test-SpoorGuiSubnet' {
    It 'aanvaardt <Subnet>' -ForEach @(
        @{ Subnet = '192.168.56.0/24' }
        @{ Subnet = '10.0.0.0/8' }
        @{ Subnet = '0.0.0.0/0' }
        @{ Subnet = '255.255.255.255/32' }
    ) {
        Invoke-SpoorTestSubnetCheck -Subnet $Subnet | Should -Be $true
    }

    It 'weigert <Subnet>: <Reden>' -ForEach @(
        @{ Subnet = ''; Reden = 'leeg' }
        @{ Subnet = '192.168.56.0'; Reden = 'geen prefix' }
        @{ Subnet = '192.168.56.0/33'; Reden = 'prefix te groot' }
        @{ Subnet = '256.168.56.0/24'; Reden = 'ongeldig octet' }
        @{ Subnet = 'niet-een-subnet'; Reden = 'geen IP-vorm' }
        @{ Subnet = '192.168.56.0/-1'; Reden = 'negatieve prefix' }
    ) {
        Invoke-SpoorTestSubnetCheck -Subnet $Subnet | Should -Be $false
    }
}
