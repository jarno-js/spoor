BeforeAll {
    $script:ManifestPath = Join-Path -Path $PSScriptRoot -ChildPath '..\src\Spoor\Spoor.psd1'
    $script:ModulePath = Join-Path -Path $PSScriptRoot -ChildPath '..\src\Spoor\Spoor.psm1'
    $script:SrcPath = Join-Path -Path $PSScriptRoot -ChildPath '..\src'
    $script:VerwachteFuncties = @('Compare-SpoorBaseline', 'Install-SpoorTool', 'New-SpoorBaseline', 'Set-SpoorBaseline', 'New-SpoorEvidencePackage', 'New-SpoorReport', 'Test-SpoorEvidencePackage', 'Get-SpoorConfig', 'Invoke-SpoorAnalysis', 'Invoke-SpoorCollection', 'New-SpoorClientPackage', 'New-SpoorSession', 'Register-SpoorClient', 'Test-SpoorConfig', 'Test-SpoorConnection', 'Unregister-SpoorClient')

    Import-Module -Name $script:ModulePath -Force
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Spoor-modulemanifest' {
    It 'is een geldig manifest' {
        { Test-ModuleManifest -Path $script:ManifestPath -ErrorAction Stop } | Should -Not -Throw
    }

    It 'importeert zonder fouten' {
        { Import-Module -Name $script:ModulePath -Force -ErrorAction Stop } | Should -Not -Throw
    }

    It 'somt dezelfde functies op in het manifest (FunctionsToExport)' {
        # De tests laden Spoor.psm1 rechtstreeks, maar gebruikers importeren het manifest
        $manifest = Import-PowerShellDataFile -Path $script:ManifestPath
        @(Compare-Object -ReferenceObject $script:VerwachteFuncties -DifferenceObject $manifest.FunctionsToExport) | Should -BeNullOrEmpty
    }

    It 'exporteert enkel de verwachte functies' {
        $module = Get-Module -Name Spoor
        $geexporteerd = $module.ExportedFunctions.Keys | Sort-Object
        $verwacht = $script:VerwachteFuncties | Sort-Object
        @(Compare-Object -ReferenceObject $verwacht -DifferenceObject $geexporteerd) | Should -BeNullOrEmpty
    }
}

Describe 'Comment-based help' {
    It 'heeft volledige help voor <_>' -ForEach @('Compare-SpoorBaseline', 'Install-SpoorTool', 'New-SpoorBaseline', 'Set-SpoorBaseline', 'New-SpoorEvidencePackage', 'New-SpoorReport', 'Test-SpoorEvidencePackage', 'Get-SpoorConfig', 'Invoke-SpoorAnalysis', 'Invoke-SpoorCollection', 'New-SpoorClientPackage', 'New-SpoorSession', 'Register-SpoorClient', 'Test-SpoorConfig', 'Test-SpoorConnection', 'Unregister-SpoorClient') {
        $help = Get-Help -Name $_ -ErrorAction Stop
        $help.Synopsis | Should -Not -BeNullOrEmpty
        $help.Description | Should -Not -BeNullOrEmpty
        @($help.Examples.Example).Count | Should -BeGreaterThan 0
    }
}

Describe 'PSScriptAnalyzer' {
    It 'vindt geen fouten of waarschuwingen in src/' {
        $instellingenPad = Join-Path -Path $PSScriptRoot -ChildPath '..\PSScriptAnalyzerSettings.psd1'
        $resultaten = Invoke-ScriptAnalyzer -Path $script:SrcPath -Settings $instellingenPad -Recurse
        $resultaten | Should -BeNullOrEmpty
    }
}
