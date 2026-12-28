<#
    Integratietest: start Initialize-SpoorClient.ps1 en Uninstall-SpoorClient.ps1 ECHT met
    powershell.exe (Windows PowerShell 5.1 Desktop), vanuit een ANDERE werkmap dan het
    script zelf. Dat is precies wat op een echte doel-pc gebeurt (de helpdesk start het
    script vanaf een USB-stick, niet noodzakelijk vanuit zijn eigen map) en wat een gemockte
    Pester-test in PowerShell 7 niet kan ontdekken: $PSScriptRoot in een param()-standaard-
    waarde (Fix 1) faalt enkel zo. -WhatIf zorgt dat er niets op deze pc wijzigt.
#>

BeforeDiscovery {
    $script:Heeft51 = $IsWindows -and $null -ne (Get-Command -Name 'powershell.exe' -ErrorAction SilentlyContinue)
}

BeforeAll {
    $script:ClientMap = Join-Path -Path $PSScriptRoot -ChildPath '..\..\..\..\src\Spoor\Environments\Workgroup\Client'
    # Een andere werkmap dan het script: zo was $PSScriptRoot op de VM's leeg op het moment
    # dat param()-standaardwaarden bepaald worden.
    $script:AndereWerkmap = [System.IO.Path]::GetTempPath()

    function Invoke-ClientScript {
        param([string]$Naam, [string[]]$ExtraArgumenten = @())

        $scriptPad = Join-Path -Path $script:ClientMap -ChildPath $Naam
        $argumenten = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $scriptPad) + $ExtraArgumenten

        Push-Location -Path $script:AndereWerkmap
        try {
            $uitvoer = & powershell.exe @argumenten 2>&1 | Out-String
            return [PSCustomObject]@{ ExitCode = $LASTEXITCODE; Output = $uitvoer }
        } finally {
            Pop-Location
        }
    }
}

Describe 'Client-scripts echt starten vanuit een andere werkmap (Windows PowerShell 5.1)' -Tag 'Integration' -Skip:(-not $script:Heeft51) {
    It 'Initialize-SpoorClient.ps1 -WhatIf start zonder Join-Path-fout en sluit af met exitcode 0' {
        $resultaat = Invoke-ClientScript -Naam 'Initialize-SpoorClient.ps1' -ExtraArgumenten @('-WhatIf')
        $resultaat.Output | Should -Not -Match 'Join-Path'
        $resultaat.Output | Should -Not -Match 'Cannot bind argument to parameter'
        $resultaat.ExitCode | Should -Be 0
    }

    It 'Uninstall-SpoorClient.ps1 -WhatIf start zonder Join-Path-fout en sluit af met exitcode 0' {
        $resultaat = Invoke-ClientScript -Naam 'Uninstall-SpoorClient.ps1' -ExtraArgumenten @('-WhatIf')
        $resultaat.Output | Should -Not -Match 'Join-Path'
        $resultaat.Output | Should -Not -Match 'Cannot bind argument to parameter'
        $resultaat.ExitCode | Should -Be 0
    }
}
