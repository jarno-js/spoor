Describe 'PSScriptAnalyzer - Collectors (Windows PowerShell 5.1 Desktop)' {
    It 'bevat geen syntax of cmdlets die niet beschikbaar zijn in Windows PowerShell 5.1 Desktop' {
        # Collectors draaien op de doel-pc, dus met dezelfde strenge regels als de Client-scripts
        $collectorsPad = Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Collectors'
        $instellingenPad = Join-Path -Path $PSScriptRoot -ChildPath '..\..\PSScriptAnalyzerSettings.Client.psd1'
        Invoke-ScriptAnalyzer -Path $collectorsPad -Settings $instellingenPad -Recurse | Should -BeNullOrEmpty
    }
}
