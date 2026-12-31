BeforeAll {
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\..\src\Spoor\Spoor.psm1') -Force

    function Invoke-SpoorTestRequiredText {
        param([string]$Value)
        InModuleScope -ModuleName Spoor -Parameters @{ V = $Value } {
            param($V)
            Test-SpoorGuiRequiredText -Value $V
        }
    }
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Test-SpoorGuiRequiredText' {
    It 'aanvaardt echte tekst' {
        Invoke-SpoorTestRequiredText -Value 'Verdachte C2-verbinding' | Should -Be $true
    }

    It 'weigert een lege tekst' {
        Invoke-SpoorTestRequiredText -Value '' | Should -Be $false
    }

    It 'weigert tekst die enkel uit witruimte bestaat' {
        Invoke-SpoorTestRequiredText -Value '   ' | Should -Be $false
    }

    It 'weigert $null' {
        InModuleScope -ModuleName Spoor { Test-SpoorGuiRequiredText -Value $null } | Should -Be $false
    }
}
