BeforeAll {
    $script:ModulePath = Join-Path -Path $PSScriptRoot -ChildPath '..\..\..\src\Spoor\Spoor.psm1'
    Import-Module -Name $script:ModulePath -Force

    function New-GeldigeTestConfig {
        @{
            Environment    = 'Workgroup'
            ManagementHost = @{ IPAddress = '192.168.1.10' }
        }
    }
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'New-SpoorWorkgroupClientPackage' {
    BeforeEach {
        $script:Destination = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString())
        New-Item -ItemType Directory -Path $script:Destination -Force | Out-Null
    }

    It 'maakt de verwachte bestanden en mappen aan, en versleutelt niets zelf (dat doet Export-Certificate)' {
        InModuleScope -ModuleName Spoor -Parameters @{ Destination = $script:Destination; Config = (New-GeldigeTestConfig) } {
            param($Destination, $Config)

            Mock -CommandName Get-SpoorWorkgroupManagementCertificate -MockWith { [System.Security.Cryptography.X509Certificates.X509Certificate2]::new() }
            Mock -CommandName Export-Certificate
            Mock -CommandName Write-SpoorLog

            New-SpoorWorkgroupClientPackage -Config $Config -Destination $Destination -Confirm:$false

            $pakketPad = Join-Path -Path $Destination -ChildPath 'SpoorClient'
            Test-Path -Path (Join-Path -Path $pakketPad -ChildPath 'Registrations') -PathType Container | Should -Be $true
            Test-Path -Path (Join-Path -Path $pakketPad -ChildPath 'client-settings.psd1') -PathType Leaf | Should -Be $true
            Test-Path -Path (Join-Path -Path $pakketPad -ChildPath 'LEESMIJ.txt') -PathType Leaf | Should -Be $true
            Test-Path -Path (Join-Path -Path $pakketPad -ChildPath 'SpoorClient.Functions.ps1') -PathType Leaf | Should -Be $true
            Test-Path -Path (Join-Path -Path $pakketPad -ChildPath 'Initialize-SpoorClient.ps1') -PathType Leaf | Should -Be $true
            Test-Path -Path (Join-Path -Path $pakketPad -ChildPath 'Uninstall-SpoorClient.ps1') -PathType Leaf | Should -Be $true

            Should -Invoke -CommandName Export-Certificate -Times 1 -Exactly -ParameterFilter {
                $FilePath -like '*management.cer'
            }

            $settings = Import-PowerShellDataFile -Path (Join-Path -Path $pakketPad -ChildPath 'client-settings.psd1')
            $settings.ManagementHostIP | Should -Be '192.168.1.10'
            $settings.AccountName | Should -Be 'spoor-admin'
            $settings.Port | Should -Be 5986
        }
    }

    It 'weigert te overschrijven als het pakket al bestaat, zonder -Force' {
        InModuleScope -ModuleName Spoor -Parameters @{ Destination = $script:Destination; Config = (New-GeldigeTestConfig) } {
            param($Destination, $Config)

            Mock -CommandName Get-SpoorWorkgroupManagementCertificate -MockWith { [System.Security.Cryptography.X509Certificates.X509Certificate2]::new() }
            Mock -CommandName Export-Certificate
            Mock -CommandName Write-SpoorLog

            New-SpoorWorkgroupClientPackage -Config $Config -Destination $Destination -Confirm:$false

            { New-SpoorWorkgroupClientPackage -Config $Config -Destination $Destination -Confirm:$false -ErrorAction Stop } |
                Should -Throw -ExpectedMessage '*-Force*'
        }
    }

    It 'overschrijft met -Force, maar wist Registrations nooit' {
        InModuleScope -ModuleName Spoor -Parameters @{ Destination = $script:Destination; Config = (New-GeldigeTestConfig) } {
            param($Destination, $Config)

            Mock -CommandName Get-SpoorWorkgroupManagementCertificate -MockWith { [System.Security.Cryptography.X509Certificates.X509Certificate2]::new() }
            Mock -CommandName Export-Certificate
            Mock -CommandName Write-SpoorLog

            New-SpoorWorkgroupClientPackage -Config $Config -Destination $Destination -Confirm:$false

            $pakketPad = Join-Path -Path $Destination -ChildPath 'SpoorClient'
            $registratiesPad = Join-Path -Path $pakketPad -ChildPath 'Registrations'
            $bewaardBestand = Join-Path -Path $registratiesPad -ChildPath 'bewaard-resultaat.txt'
            'eerdere onboarding' | Set-Content -Path $bewaardBestand

            New-SpoorWorkgroupClientPackage -Config $Config -Destination $Destination -Force -Confirm:$false

            Test-Path -Path $bewaardBestand | Should -Be $true
        }
    }

    It 'wijzigt niets bij gebruik van -WhatIf' {
        InModuleScope -ModuleName Spoor -Parameters @{ Destination = $script:Destination; Config = (New-GeldigeTestConfig) } {
            param($Destination, $Config)

            Mock -CommandName Get-SpoorWorkgroupManagementCertificate -MockWith { [System.Security.Cryptography.X509Certificates.X509Certificate2]::new() }
            Mock -CommandName Export-Certificate
            Mock -CommandName Write-SpoorLog

            New-SpoorWorkgroupClientPackage -Config $Config -Destination $Destination -WhatIf

            Test-Path -Path (Join-Path -Path $Destination -ChildPath 'SpoorClient') | Should -Be $false
            Should -Invoke -CommandName Export-Certificate -Times 0
        }
    }
}
