BeforeAll {
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1') -Force

    function Invoke-GetAccountName {
        param([hashtable]$Config)
        InModuleScope -ModuleName Spoor -Parameters @{ C = $Config } { param($C) Get-SpoorAccountName -Config $C }
    }
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SpoorAccountName' {
    BeforeEach {
        Remove-Item -Path Env:\SPOOR_ACCOUNT_NAME -ErrorAction SilentlyContinue
    }

    AfterAll {
        Remove-Item -Path Env:\SPOOR_ACCOUNT_NAME -ErrorAction SilentlyContinue
    }

    It "geeft 'spoor-admin' terug zonder configuratie en zonder omgevingsvariabele" {
        Invoke-GetAccountName -Config @{} | Should -Be 'spoor-admin'
    }

    It 'geeft SpoorAccount.Name uit de configuratie terug' {
        Invoke-GetAccountName -Config @{ SpoorAccount = @{ Name = 'beheer' } } | Should -Be 'beheer'
    }

    It 'laat de omgevingsvariabele SPOOR_ACCOUNT_NAME voorgaan op de configuratie' {
        $env:SPOOR_ACCOUNT_NAME = 'uit-omgeving'
        Invoke-GetAccountName -Config @{ SpoorAccount = @{ Name = 'beheer' } } | Should -Be 'uit-omgeving'
    }
}
