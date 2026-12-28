Describe 'PSScriptAnalyzer - Remote-scripts (Windows PowerShell 5.1 Desktop)' {
    It 'bevat geen syntax of cmdlets die niet beschikbaar zijn in Windows PowerShell 5.1 Desktop' {
        # Remote/ draait op de doel-pc (of lokaal), net als Client/ en Collectors/: dezelfde
        # strenge 5.1-regels, want de ruimere PowerShellVersion/CompatiblePSEditions van de
        # module zelf (7.2/Core) gelden daar niet (zie Remote/SpoorWorkgroupLoggingAction.ps1).
        $remotePad = Join-Path -Path $PSScriptRoot -ChildPath '..\..\..\..\src\Spoor\Environments\Workgroup\Remote'
        $instellingenPad = Join-Path -Path $PSScriptRoot -ChildPath '..\..\..\..\PSScriptAnalyzerSettings.Client.psd1'
        Invoke-ScriptAnalyzer -Path $remotePad -Settings $instellingenPad -Recurse | Should -BeNullOrEmpty
    }
}
