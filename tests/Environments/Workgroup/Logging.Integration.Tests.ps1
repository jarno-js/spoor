<#
    Integratietest: Get-SpoorLoggingStatus -Local echt uitvoeren op DEZE pc. Dat is veilig,
    want het leest enkel (auditpol /get, het register, wevtutil gl) en wijzigt niets.

    Enable-/Disable-SpoorLogging worden HIER bewust NIET getest: die wijzigen echt
    auditpol/het register/de loggrootte van deze laptop. Zie Deel 8, Part F (en README.md)
    voor de echte test daarvan, met een expliciete voor/na-vergelijking, en later op een VM.

    Draait enkel met: scripts/Invoke-SpoorTests.ps1 -IncludeIntegration
#>

BeforeDiscovery {
    $script:IsAdmin = $IsWindows -and ([System.Security.Principal.WindowsPrincipal][System.Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)
}

BeforeAll {
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\..\src\Spoor\Spoor.psm1') -Force
    . (Join-Path -Path $PSScriptRoot -ChildPath '..\..\Helpers\SpoorTestHelpers.ps1')
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SpoorWorkgroupLoggingStatus -Local, echt op deze pc (enkel lezen)' -Tag 'Integration' -Skip:(-not $script:IsAdmin) {
    It 'leest de echte audit-/registerinstellingen, zonder iets te wijzigen' {
        $config = New-SpoorTestConfig -OutputPath (Join-Path -Path $TestDrive -ChildPath 'Output')
        $voor = auditpol /get /category:* /r

        $resultaat = InModuleScope -ModuleName Spoor -Parameters @{ Config = $config } {
            param($Config)
            Get-SpoorWorkgroupLoggingStatus -Config $Config -Local
        }

        $resultaat.ComputerName | Should -Be $env:COMPUTERNAME
        $resultaat.Items.Count | Should -BeGreaterThan 0
        ($resultaat.Items | Where-Object Key -Like 'Audit:*').Count | Should -BeGreaterThan 0

        # Het enige bewijs dat echt telt: de audit-policy van deze pc is exact hetzelfde
        # gebleven (zie Deel 8, Part F - dit is de enige echte systeemaanroep in deze test).
        (auditpol /get /category:* /r) | Should -Be $voor
    }
}
