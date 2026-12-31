BeforeAll {
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\..\src\Spoor\Spoor.psm1') -Force

    function Invoke-SpoorTestManagementLocal {
        param([string]$ManagementIPAddress, [string[]]$LocalAddress)
        InModuleScope -ModuleName Spoor -Parameters @{ M = $ManagementIPAddress; L = $LocalAddress } {
            param($M, $L)
            Test-SpoorGuiManagementAddressLocal -ManagementIPAddress $M -LocalAddress $L
        }
    }
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Test-SpoorGuiManagementAddressLocal' {
    It 'geeft $true als het beheer-IP op een lokale kaart staat' {
        Invoke-SpoorTestManagementLocal -ManagementIPAddress '192.168.56.1' -LocalAddress @('192.168.56.1', '10.0.2.15') | Should -Be $true
    }

    It 'geeft $false als het beheer-IP op GEEN ENKELE lokale kaart staat' {
        Invoke-SpoorTestManagementLocal -ManagementIPAddress '192.168.56.1' -LocalAddress @('10.0.2.15') | Should -Be $false
    }

    It 'geeft $false zonder lokale adressen' {
        Invoke-SpoorTestManagementLocal -ManagementIPAddress '192.168.56.1' -LocalAddress @() | Should -Be $false
    }

    It 'geeft $false bij een leeg beheer-IP' {
        Invoke-SpoorTestManagementLocal -ManagementIPAddress '' -LocalAddress @('192.168.56.1') | Should -Be $false
    }
}
