<#
    Statische controle (AST, geen WPF nodig): geen enkele aanroep van Write-SpoorGuiLog of
    Write-SpoorLog in Show-SpoorConsole.ps1 mag een variabele gebruiken die het kluiswachtwoord
    of de VirusTotal-sleutel (ook niet tijdelijk als platte tekst) kan bevatten. Dit controleert
    de BRON, niet de uitvoer: een geheim dat nooit in de code bij een logaanroep komt, kan ook
    nooit gelogd worden, wat dan ook de inhoud van het logvenster is op een bepaald moment.
#>

BeforeAll {
    $script:GuiScriptPath = Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Public\Show-SpoorConsole.ps1'
    $tokens = $null
    $errors = $null
    $script:GuiAst = [System.Management.Automation.Language.Parser]::ParseFile($script:GuiScriptPath, [ref]$tokens, [ref]$errors)
    $script:GuiAst | Should -Not -BeNullOrEmpty
}

Describe 'Show-SpoorConsole logt nooit een geheim' {
    It 'bestaat' {
        Test-Path -LiteralPath $script:GuiScriptPath -PathType Leaf | Should -Be $true
    }

    It 'geen enkele Write-SpoorGuiLog/Write-SpoorLog-aanroep verwijst naar een wachtwoord- of sleutelvariabele' -ForEach @('wachtwoord', 'bstr', 'SecurePassword', 'PtrToStringBSTR', 'wachtwoordVeld') {
        $verbodenNaam = $_
        $logAanroepen = $script:GuiAst.FindAll({
                param($Node)
                $Node -is [System.Management.Automation.Language.CommandAst] -and
                $Node.GetCommandName() -in @('Write-SpoorGuiLog', 'Write-SpoorLog')
            }, $true)

        $logAanroepen.Count | Should -BeGreaterThan 0

        foreach ($aanroep in $logAanroepen) {
            $aanroep.Extent.Text | Should -Not -Match ([regex]::Escape($verbodenNaam)) -Because "regel $($aanroep.Extent.StartLineNumber): '$($aanroep.Extent.Text)'"
        }
    }

    It 'zet de VirusTotal-sleutel enkel in een PROCES-omgevingsvariabele, nooit op schijf' {
        $tekst = $script:GuiAst.Extent.Text
        $tekst | Should -Match '\[System\.EnvironmentVariableTarget\]::Process'
        $tekst | Should -Not -Match '\[System\.EnvironmentVariableTarget\]::(Machine|User)'
    }
}
