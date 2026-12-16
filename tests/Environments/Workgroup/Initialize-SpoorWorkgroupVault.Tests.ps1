BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '..\..\Helpers\SpoorTestHelpers.ps1')
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\..\src\Spoor\Spoor.psm1') -Force

    function Invoke-Vault {
        param([hashtable]$Config = @{}, [switch]$WhatIf)
        InModuleScope -ModuleName Spoor -Parameters @{ Config = $Config; DoWhatIf = $WhatIf } {
            param($Config, $DoWhatIf)
            Initialize-SpoorWorkgroupVault -Config $Config -WhatIf:$DoWhatIf -Confirm:$false
        }
    }
}

AfterAll {
    Remove-SpoorTestStub
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Initialize-SpoorWorkgroupVault' {
    BeforeEach {
        Mock -ModuleName Spoor -CommandName Write-SpoorLog
        Mock -ModuleName Spoor -CommandName Get-Module -MockWith { 'aanwezig' } -ParameterFilter { $ListAvailable }
        Mock -ModuleName Spoor -CommandName Get-SecretVault
        Mock -ModuleName Spoor -CommandName Register-SecretVault
        Mock -ModuleName Spoor -CommandName Get-SecretStoreConfiguration -MockWith { [PSCustomObject]@{ Authentication = 'Password'; Interaction = 'Prompt' } }
        Mock -ModuleName Spoor -CommandName Set-SecretStoreConfiguration
    }

    It 'geeft een duidelijke fout met het Install-Module-commando als SecretManagement ontbreekt' {
        Mock -ModuleName Spoor -CommandName Get-Module -ParameterFilter { $ListAvailable -and "$Name" -eq 'Microsoft.PowerShell.SecretManagement' }
        { Invoke-Vault } | Should -Throw -ExpectedMessage '*Install-Module Microsoft.PowerShell.SecretManagement -Scope CurrentUser*'
        Should -Invoke -ModuleName Spoor -CommandName Register-SecretVault -Times 0
    }

    It 'geeft een duidelijke fout met het Install-Module-commando als SecretStore ontbreekt' {
        Mock -ModuleName Spoor -CommandName Get-Module -ParameterFilter { $ListAvailable -and "$Name" -eq 'Microsoft.PowerShell.SecretStore' }
        { Invoke-Vault } | Should -Throw -ExpectedMessage '*Install-Module Microsoft.PowerShell.SecretStore -Scope CurrentUser*'
        Should -Invoke -ModuleName Spoor -CommandName Register-SecretVault -Times 0
    }

    It 'registreert een nieuwe kluis met de standaardnaam en geeft enkel die naam terug' {
        Invoke-Vault | Should -Be 'Spoor'
        Should -Invoke -ModuleName Spoor -CommandName Register-SecretVault -Times 1 -Exactly -ParameterFilter {
            $Name -eq 'Spoor' -and $ModuleName -eq 'Microsoft.PowerShell.SecretStore'
        }
    }

    It 'gebruikt de kluisnaam uit de configuratie' {
        Invoke-Vault -Config @{ Secrets = @{ VaultName = 'Testkluis' } } | Should -Be 'Testkluis'
        Should -Invoke -ModuleName Spoor -CommandName Register-SecretVault -Times 1 -Exactly -ParameterFilter { $Name -eq 'Testkluis' }
    }

    It 'registreert een bestaande kluis niet opnieuw en laat een goede instelling ongemoeid' {
        Mock -ModuleName Spoor -CommandName Get-SecretVault -MockWith { [PSCustomObject]@{ Name = 'Spoor'; ModuleName = 'Microsoft.PowerShell.SecretStore' } }
        Invoke-Vault | Should -Be 'Spoor'
        Should -Invoke -ModuleName Spoor -CommandName Register-SecretVault -Times 0
        Should -Invoke -ModuleName Spoor -CommandName Set-SecretStoreConfiguration -Times 0
    }

    It 'weigert een bestaande kluis van een ander type' {
        Mock -ModuleName Spoor -CommandName Get-SecretVault -MockWith { [PSCustomObject]@{ Name = 'Spoor'; ModuleName = 'AndereKluis' } }
        { Invoke-Vault } | Should -Throw -ExpectedMessage "*gebruikt 'AndereKluis'*"
    }

    It 'zet het wachtwoord op de kluis aan als dat uit stond' {
        Mock -ModuleName Spoor -CommandName Get-SecretStoreConfiguration -MockWith { [PSCustomObject]@{ Authentication = 'None'; Interaction = 'None' } }
        Invoke-Vault
        Should -Invoke -ModuleName Spoor -CommandName Set-SecretStoreConfiguration -Times 1 -Exactly -ParameterFilter {
            $Authentication -eq 'Password' -and $Interaction -eq 'Prompt'
        }
    }

    It 'wijzigt niets met -WhatIf' {
        Mock -ModuleName Spoor -CommandName Get-SecretStoreConfiguration -MockWith { [PSCustomObject]@{ Authentication = 'None'; Interaction = 'None' } }
        Invoke-Vault -WhatIf
        Should -Invoke -ModuleName Spoor -CommandName Register-SecretVault -Times 0
        Should -Invoke -ModuleName Spoor -CommandName Set-SecretStoreConfiguration -Times 0
    }
}

Describe 'Test-SpoorWorkgroupSecret' {
    It 'geeft <Verwacht> als de kluis <Kluis> en het secret <Secret>' -ForEach @(
        @{ Kluis = 'bestaat'; Secret = 'bestaat'; Verwacht = $true }
        @{ Kluis = 'bestaat'; Secret = 'ontbreekt'; Verwacht = $false }
        @{ Kluis = 'ontbreekt'; Secret = 'ontbreekt'; Verwacht = $false }
    ) {
        Mock -ModuleName Spoor -CommandName Get-SecretVault
        Mock -ModuleName Spoor -CommandName Get-SecretInfo
        if ($Kluis -eq 'bestaat') { Mock -ModuleName Spoor -CommandName Get-SecretVault -MockWith { [PSCustomObject]@{ Name = 'Spoor' } } }
        if ($Secret -eq 'bestaat') { Mock -ModuleName Spoor -CommandName Get-SecretInfo -MockWith { [PSCustomObject]@{ Name = 'Spoor-PC-01' } } }

        InModuleScope -ModuleName Spoor { Test-SpoorWorkgroupSecret -VaultName 'Spoor' -ComputerName 'PC-01' } | Should -Be $Verwacht
    }
}
