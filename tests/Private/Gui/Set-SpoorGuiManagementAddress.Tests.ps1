BeforeAll {
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\..\src\Spoor\Spoor.psm1') -Force

    function Invoke-SpoorTestSetManagementAddress {
        param([string]$ConfigPath, [string]$IPAddress)
        InModuleScope -ModuleName Spoor -Parameters @{ C = $ConfigPath; A = $IPAddress } {
            param($C, $A)
            Set-SpoorGuiManagementAddress -ConfigPath $C -IPAddress $A -Confirm:$false
        }
    }

    # Een realistische .psd1: commentaar, insprong en andere sleutels moeten na de wijziging
    # LETTERLIJK ongewijzigd blijven.
    $script:VoorbeeldPsd1 = @'
@{
    # Lokale demo-/testconfiguratie. Zie Spoor.config.example.psd1 voor uitleg bij elke sleutel.
    Environment    = 'Workgroup'

    ManagementHost = @{
        IPAddress = '127.0.0.1'
    }

    # Enkel nodig voor remote-verzameling.
    Computers      = @(
        @{ Name = 'PC-01'; Role = 'Demo' }
    )

    Output         = @{
        Path = '.\Output'
    }
}
'@
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Set-SpoorGuiManagementAddress' {
    BeforeEach {
        $script:TestPad = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString() + '.psd1')
        Set-Content -LiteralPath $script:TestPad -Value $script:VoorbeeldPsd1 -Encoding utf8NoBOM -NoNewline
    }

    It 'wijzigt enkel ManagementHost.IPAddress, en laat de rest LETTERLIJK ongewijzigd' {
        $voor = Get-Content -LiteralPath $script:TestPad -Raw

        Invoke-SpoorTestSetManagementAddress -ConfigPath $script:TestPad -IPAddress '192.168.56.1' | Out-Null

        $na = Get-Content -LiteralPath $script:TestPad -Raw
        $na | Should -Match "IPAddress = '192\.168\.56\.1'"
        $na | Should -Not -Match '127\.0\.0\.1'

        # Enkel de ene regel hoort te verschillen: de rest (commentaar, Computers, Output, ...)
        # moet LETTERLIJK hetzelfde blijven.
        $voorRegels = @($voor -split "`r?`n")
        $naRegels = @($na -split "`r?`n")
        $naRegels.Count | Should -Be $voorRegels.Count
        for ($i = 0; $i -lt $voorRegels.Count; $i++) {
            if ($voorRegels[$i] -match "IPAddress = '127\.0\.0\.1'") {
                continue
            }
            $naRegels[$i] | Should -Be $voorRegels[$i]
        }
    }

    It 'blijft geldig als .psd1 na de wijziging (Import-PowerShellDataFile)' {
        Invoke-SpoorTestSetManagementAddress -ConfigPath $script:TestPad -IPAddress '192.168.56.1' | Out-Null
        $data = Import-PowerShellDataFile -Path $script:TestPad
        $data.ManagementHost.IPAddress | Should -Be '192.168.56.1'
        $data.Computers[0].Name | Should -Be 'PC-01'
        $data.Output.Path | Should -Be '.\Output'
    }

    It 'maakt een back-up met de oorspronkelijke inhoud VOOR de wijziging' {
        $voor = Get-Content -LiteralPath $script:TestPad -Raw
        $resultaat = Invoke-SpoorTestSetManagementAddress -ConfigPath $script:TestPad -IPAddress '192.168.56.1'

        Test-Path -LiteralPath $resultaat.BackupPath | Should -Be $true
        (Get-Content -LiteralPath $resultaat.BackupPath -Raw) | Should -Be $voor
    }

    It 'behoudt de oorspronkelijke codering (geen BOM blijft geen BOM)' {
        Invoke-SpoorTestSetManagementAddress -ConfigPath $script:TestPad -IPAddress '192.168.56.1' | Out-Null
        $bytes = [System.IO.File]::ReadAllBytes($script:TestPad)
        ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should -Be $false
    }

    It 'weigert een ongeldig IPv4-adres zonder het bestand aan te raken' {
        $voor = Get-Content -LiteralPath $script:TestPad -Raw
        { Invoke-SpoorTestSetManagementAddress -ConfigPath $script:TestPad -IPAddress 'niet-een-ip' } | Should -Throw -ExpectedMessage '*geldig IPv4-adres*'
        (Get-Content -LiteralPath $script:TestPad -Raw) | Should -Be $voor
    }

    It 'wijzigt niets bij gebruik van -WhatIf' {
        $voor = Get-Content -LiteralPath $script:TestPad -Raw
        InModuleScope -ModuleName Spoor -Parameters @{ C = $script:TestPad } {
            param($C)
            Set-SpoorGuiManagementAddress -ConfigPath $C -IPAddress '192.168.56.1' -WhatIf
        } | Out-Null
        (Get-Content -LiteralPath $script:TestPad -Raw) | Should -Be $voor
    }
}
