BeforeAll {
    $script:ModulePath = Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1'
    Import-Module -Name $script:ModulePath -Force
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SpoorEnvironmentCommand' {
    It 'vindt een bestaande operatie in een bestaande omgeving' {
        InModuleScope -ModuleName Spoor {
            $command = Get-SpoorEnvironmentCommand -Environment 'Workgroup' -Operation 'NewClientPackage'
            $command.Name | Should -Be 'New-SpoorWorkgroupClientPackage'
        }
    }

    It 'gooit een duidelijke fout wanneer de omgeving de operatie niet ondersteunt' {
        InModuleScope -ModuleName Spoor {
            { Get-SpoorEnvironmentCommand -Environment 'NietBestaandeOmgeving' -Operation 'NewClientPackage' } |
                Should -Throw -ExpectedMessage "*ondersteunt de operatie 'NewClientPackage' niet*"
        }
    }

    It 'gooit een duidelijke fout bij een onbekende operatie' {
        InModuleScope -ModuleName Spoor {
            { Get-SpoorEnvironmentCommand -Environment 'Workgroup' -Operation 'OnbekendeOperatie' } |
                Should -Throw -ExpectedMessage "*operatie 'OnbekendeOperatie' is onbekend*"
        }
    }
}
