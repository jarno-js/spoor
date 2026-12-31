<#
    Statische controle (AST, geen WPF nodig): geen enkele aanroep van Write-SpoorGuiLog of
    Write-SpoorLog in de GUI-broncode mag een variabele gebruiken die het kluiswachtwoord of de
    VirusTotal-sleutel (ook niet tijdelijk als platte tekst) kan bevatten. Dit controleert de
    BRON, niet de uitvoer: een geheim dat nooit in de code bij een logaanroep komt, kan ook nooit
    gelogd worden, wat dan ook de inhoud van het logvenster is op een bepaald moment.

    Dekt ALLE GUI-bestanden (Show-SpoorConsole.ps1 EN Private/Gui/Gui.*.ps1): sinds de
    hulpfuncties van de GUI echte, private modulefuncties zijn (zie Gui.Log.ps1 voor de WAAROM-
    uitleg), staan de Write-SpoorGuiLog-aanroepen verspreid over meerdere bestanden, niet langer
    enkel in Show-SpoorConsole.ps1.
#>

BeforeAll {
    $script:GuiScriptPaths = @(
        (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Public\Show-SpoorConsole.ps1')
    ) + @(Get-ChildItem -Path (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Private\Gui') -Filter 'Gui.*.ps1' -File).FullName

    $script:GuiAsts = foreach ($pad in $script:GuiScriptPaths) {
        $tokens = $null
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($pad, [ref]$tokens, [ref]$errors)
        $ast | Should -Not -BeNullOrEmpty -Because "parsen van $pad mag niet mislukken"
        [PSCustomObject]@{ Path = $pad; Ast = $ast }
    }
}

Describe 'De GUI logt nooit een geheim' {
    It 'alle verwachte GUI-bestanden bestaan' {
        $script:GuiScriptPaths.Count | Should -BeGreaterThan 1
        foreach ($pad in $script:GuiScriptPaths) {
            Test-Path -LiteralPath $pad -PathType Leaf | Should -Be $true -Because $pad
        }
    }

    It 'geen enkele Write-SpoorGuiLog/Write-SpoorLog-aanroep verwijst naar een wachtwoord- of sleutelvariabele' -ForEach @('wachtwoord', 'bstr', 'SecurePassword', 'PtrToStringBSTR', 'wachtwoordVeld', 'VaultPassword', 'kluisWachtwoord') {
        $verbodenNaam = $_
        $gevonden = 0
        foreach ($item in $script:GuiAsts) {
            $logAanroepen = $item.Ast.FindAll({
                    param($Node)
                    $Node -is [System.Management.Automation.Language.CommandAst] -and
                    $Node.GetCommandName() -in @('Write-SpoorGuiLog', 'Write-SpoorLog')
                }, $true)
            $gevonden += $logAanroepen.Count

            foreach ($aanroep in $logAanroepen) {
                $aanroep.Extent.Text | Should -Not -Match ([regex]::Escape($verbodenNaam)) -Because "$($item.Path), regel $($aanroep.Extent.StartLineNumber): '$($aanroep.Extent.Text)'"
            }
        }
        $gevonden | Should -BeGreaterThan 0
    }

    It 'zet de VirusTotal-sleutel enkel in een PROCES-omgevingsvariabele, nooit op schijf' {
        $alleTekst = ($script:GuiAsts.Ast.Extent.Text -join "`n")
        $alleTekst | Should -Match '\[System\.EnvironmentVariableTarget\]::Process'
        $alleTekst | Should -Not -Match '\[System\.EnvironmentVariableTarget\]::(Machine|User)'
    }

    It 'geeft de kluiswachtwoord-SecureString enkel door aan Unlock-SecretStore, nooit naar platte tekst om te zetten buiten de erkende Marshal-omzetting voor de VirusTotal-sleutel' {
        foreach ($item in $script:GuiAsts) {
            $plainTextOmzettingen = $item.Ast.FindAll({
                    param($Node)
                    $Node -is [System.Management.Automation.Language.CommandAst] -and
                    $Node.GetCommandName() -eq 'ConvertFrom-SecureString'
                }, $true)
            $plainTextOmzettingen.Count | Should -Be 0 -Because "$($item.Path) mag een SecureString nooit via ConvertFrom-SecureString -AsPlainText omzetten"
        }
    }
}
