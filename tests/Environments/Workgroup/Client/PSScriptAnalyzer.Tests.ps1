BeforeAll {
    $script:ClientPad = Join-Path -Path $PSScriptRoot -ChildPath '..\..\..\..\src\Spoor\Environments\Workgroup\Client'
    $script:InstellingenPad = Join-Path -Path $PSScriptRoot -ChildPath '..\..\..\..\PSScriptAnalyzerSettings.Client.psd1'
}

Describe 'PSScriptAnalyzer - Client-scripts (Windows PowerShell 5.1 Desktop)' {
    It 'bevat geen syntax of cmdlets die niet beschikbaar zijn in Windows PowerShell 5.1 Desktop' {
        # PSUseCompatibleSyntax (target 5.1) en PSUseCompatibleCmdlets (target Desktop 5.1):
        # de scripts in Client/ draaien standalone op de doel-pc, altijd in Windows
        # PowerShell 5.1, dus de ruimere PowerShellVersion/CompatiblePSEditions van de
        # module zelf (7.2/Core) gelden daar niet.
        $resultaten = Invoke-ScriptAnalyzer -Path $script:ClientPad -Settings $script:InstellingenPad -Recurse
        $resultaten | Should -BeNullOrEmpty
    }
}
