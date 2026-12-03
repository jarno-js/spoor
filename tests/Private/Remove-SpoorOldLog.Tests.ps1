BeforeAll {
    $script:ModulePath = Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1'
    Import-Module -Name $script:ModulePath -Force
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Remove-SpoorOldLog' {
    BeforeEach {
        $script:LogMap = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString())
        New-Item -ItemType Directory -Path $script:LogMap -Force | Out-Null

        $script:OudBestand = Join-Path -Path $script:LogMap -ChildPath 'Spoor_20200101_000000.log'
        $script:NieuwBestand = Join-Path -Path $script:LogMap -ChildPath 'Spoor_20991231_000000.log'

        'oud' | Set-Content -Path $script:OudBestand
        'nieuw' | Set-Content -Path $script:NieuwBestand

        (Get-Item -Path $script:OudBestand).LastWriteTime = (Get-Date).AddDays(-100)
        (Get-Item -Path $script:NieuwBestand).LastWriteTime = (Get-Date)
    }

    It 'verwijdert enkel bestanden die ouder zijn dan de bewaarperiode' {
        InModuleScope -ModuleName Spoor -Parameters @{ LogMap = $script:LogMap } {
            param($LogMap)
            Remove-SpoorOldLog -Path $LogMap -RetentionDays 30
        }

        Test-Path -Path $script:OudBestand | Should -Be $false
        Test-Path -Path $script:NieuwBestand | Should -Be $true
    }

    It 'verwijdert niets bij gebruik van -WhatIf' {
        InModuleScope -ModuleName Spoor -Parameters @{ LogMap = $script:LogMap } {
            param($LogMap)
            Remove-SpoorOldLog -Path $LogMap -RetentionDays 30 -WhatIf
        }

        Test-Path -Path $script:OudBestand | Should -Be $true
        Test-Path -Path $script:NieuwBestand | Should -Be $true
    }
}
