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

    It 'koppelt de operatie <Operatie> aan <Functie>' -ForEach @(
        @{ Operatie = 'InitializeVault'; Functie = 'Initialize-SpoorWorkgroupVault' }
        @{ Operatie = 'Register'; Functie = 'Register-SpoorWorkgroupClient' }
        @{ Operatie = 'Unregister'; Functie = 'Unregister-SpoorWorkgroupClient' }
        @{ Operatie = 'NewSession'; Functie = 'New-SpoorWorkgroupSession' }
        @{ Operatie = 'TestConnection'; Functie = 'Test-SpoorWorkgroupConnection' }
        @{ Operatie = 'EnableLogging'; Functie = 'Enable-SpoorWorkgroupLogging' }
        @{ Operatie = 'DisableLogging'; Functie = 'Disable-SpoorWorkgroupLogging' }
        @{ Operatie = 'GetLoggingStatus'; Functie = 'Get-SpoorWorkgroupLoggingStatus' }
        @{ Operatie = 'GetClientRegistration'; Functie = 'Get-SpoorWorkgroupClientRegistration' }
    ) {
        $naam = InModuleScope -ModuleName Spoor -Parameters @{ Operatie = $Operatie } {
            param($Operatie)
            (Get-SpoorEnvironmentCommand -Environment 'Workgroup' -Operation $Operatie).Name
        }
        $naam | Should -Be $Functie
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
