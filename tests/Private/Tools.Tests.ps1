BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '..\Helpers\SpoorTestHelpers.ps1')
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1') -Force
    $script:NepSessie = [System.Runtime.CompilerServices.RuntimeHelpers]::GetUninitializedObject([System.Management.Automation.Runspaces.PSSession])

    function New-NepCollector {
        param([string]$Script = '[PSCustomObject]@{ Pad = $Options.ToolPaths["tool.exe"] }', [string[]]$Nodig = @(), [string[]]$Optioneel = @(), [hashtable]$Overslaan = @{})
        [PSCustomObject]@{
            Id = 'C99'; Name = 'Nep'; RequiresAdmin = $false; RequiredTools = $Nodig; OptionalTools = $Optioneel; SkipToolsWhen = $Overslaan
            ScriptBlock = [scriptblock]::Create("[CmdletBinding()] param([hashtable]`$Options) $Script")
        }
    }
    function Invoke-Run {
        param([hashtable]$Parameters)
        InModuleScope -ModuleName Spoor -Parameters @{ P = $Parameters } { param($P) Invoke-SpoorCollectorRun -ComputerName 'PC-01' -ToolPath 'C:\Tools' -RunId 'run1' @P }
    }
}

AfterAll {
    Remove-SpoorTestStub
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Invoke-SpoorCollectorRun met tools' {
    BeforeEach {
        Mock -ModuleName Spoor -CommandName Write-SpoorLog
        Mock -ModuleName Spoor -CommandName Get-SpoorTool -MockWith {
            [PSCustomObject]@{ Name = $Name; Path = "$Path\$Name"; Sha256 = 'ABC'; Version = '1.2'; IsUsable = $true; Message = '' }
        }
        Mock -ModuleName Spoor -CommandName Send-SpoorTool -MockWith { 'D:\Temp\Spoor-run1' }
        Mock -ModuleName Spoor -CommandName Remove-SpoorRemoteTool
        # -AsJob (Fix 4): Receive-Job/Stop-Job/Remove-Job werken enkel op een ECHTE job
        Mock -ModuleName Spoor -CommandName Invoke-Command -MockWith { Start-ThreadJob -ScriptBlock $ScriptBlock -ArgumentList $ArgumentList }
    }

    It 'geeft lokaal het pad in de map met tools door en kopieert niets' {
        $opties = @{ A = 1 }
        $envelop = Invoke-Run @{ Collector = (New-NepCollector -Nodig 'tool.exe'); Options = $opties; Local = $true }
        $envelop.Data[0].Pad | Should -Be 'C:\Tools\tool.exe'
        $envelop.ToolsUsed[0].Name | Should -Be 'tool.exe'
        $envelop.ToolsUsed[0].Sha256 | Should -Be 'ABC'
        $envelop.ToolsUsed[0].Version | Should -Be '1.2'
        $opties.Keys | Should -Be 'A'
        Should -Invoke -ModuleName Spoor -CommandName Send-SpoorTool -Times 0
    }

    It 'kopieert remote de tool, geeft het pad op de doel-pc door en ruimt op' {
        $envelop = Invoke-Run @{ Collector = (New-NepCollector -Optioneel 'tool.exe'); Session = $script:NepSessie }
        $envelop.Status | Should -Be 'OK'
        $envelop.Data[0].Pad | Should -Be 'D:\Temp\Spoor-run1\tool.exe'
        Should -Invoke -ModuleName Spoor -CommandName Send-SpoorTool -Times 1 -Exactly -ParameterFilter { $RunId -eq 'run1' }
        Should -Invoke -ModuleName Spoor -CommandName Remove-SpoorRemoteTool -Times 1 -Exactly -ParameterFilter { $Path -eq 'D:\Temp\Spoor-run1' }
    }

    It 'ruimt ook op als de collector crasht' {
        $envelop = Invoke-Run @{ Collector = (New-NepCollector -Script 'throw "boem"' -Nodig 'tool.exe'); Session = $script:NepSessie }
        $envelop.Status | Should -Be 'Fout'
        Should -Invoke -ModuleName Spoor -CommandName Remove-SpoorRemoteTool -Times 1 -Exactly
    }

    It 'slaat de collector over als een verplichte tool ontbreekt' {
        Mock -ModuleName Spoor -CommandName Get-SpoorTool -MockWith { [PSCustomObject]@{ Name = $Name; IsUsable = $false; Message = 'Gebruik Install-SpoorTool.' } }
        $envelop = Invoke-Run @{ Collector = (New-NepCollector -Script 'throw "mag niet draaien"' -Nodig 'tool.exe'); Local = $true }
        $envelop.Status | Should -Be 'Overgeslagen'
        $envelop.Message | Should -Match 'Install-SpoorTool'
        $envelop.ToolsUsed.Count | Should -Be 0
    }

    It 'gaat door zonder optionele tool, met een waarschuwing' {
        Mock -ModuleName Spoor -CommandName Get-SpoorTool -MockWith { [PSCustomObject]@{ Name = $Name; IsUsable = $false; Message = 'ontbreekt' } }
        $envelop = Invoke-Run @{ Collector = (New-NepCollector -Optioneel 'tool.exe'); Session = $script:NepSessie }
        $envelop.Status | Should -Be 'OK'
        $envelop.Data[0].Pad | Should -BeNullOrEmpty
        Should -Invoke -ModuleName Spoor -CommandName Write-SpoorLog -Times 1 -Exactly -ParameterFilter { $Level -eq 'Warning' }
        Should -Invoke -ModuleName Spoor -CommandName Send-SpoorTool -Times 0
    }

    It 'mislukt het kopieren, dan is dat een fout voor een verplichte tool en niet voor een optionele' {
        Mock -ModuleName Spoor -CommandName Send-SpoorTool -MockWith { throw 'schijf vol' }
        (Invoke-Run @{ Collector = (New-NepCollector -Nodig 'tool.exe'); Session = $script:NepSessie }).Message | Should -Match 'schijf vol'
        $envelop = Invoke-Run @{ Collector = (New-NepCollector -Optioneel 'tool.exe'); Session = $script:NepSessie }
        $envelop.Status | Should -Be 'OK'
        $envelop.ToolsUsed.Count | Should -Be 0
    }

    It 'kopieert niets als een optie de tool overbodig maakt (SkipToolsWhen)' {
        $envelop = Invoke-Run @{ Collector = (New-NepCollector -Optioneel 'tool.exe' -Overslaan @{ Mode = 'Builtin' }); Options = @{ Mode = 'Builtin' }; Session = $script:NepSessie }
        $envelop.Status | Should -Be 'OK'
        Should -Invoke -ModuleName Spoor -CommandName Send-SpoorTool -Times 0
    }
}

Describe 'Send-SpoorTool en Remove-SpoorRemoteTool' {
    BeforeEach {
        Mock -ModuleName Spoor -CommandName Write-SpoorLog
        Mock -ModuleName Spoor -CommandName Copy-Item
        Mock -ModuleName Spoor -CommandName Invoke-Command -MockWith { 'D:\Temp\Spoor-run1' }
        $script:Verstuur = {
            InModuleScope -ModuleName Spoor -Parameters @{ S = $script:NepSessie } {
                param($S)
                Send-SpoorTool -Session $S -Tool ([PSCustomObject]@{ Name = 'tool.exe'; Path = 'C:\Tools\tool.exe'; Sha256 = 'ABC'; Version = '1' }) -RunId 'run1' -ComputerName 'PC-01'
            }
        }
    }

    It 'maakt een eigen map, kopieert en logt de hash' {
        & $script:Verstuur | Should -Be 'D:\Temp\Spoor-run1'
        Should -Invoke -ModuleName Spoor -CommandName Invoke-Command -Times 1 -Exactly -ParameterFilter { "$ArgumentList" -eq 'Spoor-run1' }
        Should -Invoke -ModuleName Spoor -CommandName Copy-Item -Times 1 -Exactly -ParameterFilter { $Destination -eq 'D:\Temp\Spoor-run1' -and $null -ne $ToSession }
        Should -Invoke -ModuleName Spoor -CommandName Write-SpoorLog -Times 1 -Exactly -ParameterFilter { $Message -match 'ABC' }
    }

    It 'verwijdert de map als het kopieren mislukt' {
        Mock -ModuleName Spoor -CommandName Copy-Item -MockWith { throw 'schijf vol' }
        Mock -ModuleName Spoor -CommandName Remove-SpoorRemoteTool
        { & $script:Verstuur } | Should -Throw -ExpectedMessage '*schijf vol*'
        Should -Invoke -ModuleName Spoor -CommandName Remove-SpoorRemoteTool -Times 1 -Exactly
    }

    It 'geeft enkel een waarschuwing als opruimen niet lukt' {
        Mock -ModuleName Spoor -CommandName Invoke-Command -MockWith { throw 'verbinding weg' }
        { InModuleScope -ModuleName Spoor -Parameters @{ S = $script:NepSessie } { param($S) Remove-SpoorRemoteTool -Session $S -Path 'D:\Temp\Spoor-run1' -ComputerName 'PC-01' } } | Should -Not -Throw
        Should -Invoke -ModuleName Spoor -CommandName Write-SpoorLog -Times 1 -Exactly -ParameterFilter { $Level -eq 'Warning' -and $Message -match 'Spoor-run1' }
    }

    It 'weigert een map die niet van Spoor is te verwijderen' {
        { InModuleScope -ModuleName Spoor -Parameters @{ S = $script:NepSessie } { param($S) Remove-SpoorRemoteTool -Session $S -Path 'C:\Windows' -ComputerName 'PC-01' } } | Should -Throw
        Should -Invoke -ModuleName Spoor -CommandName Invoke-Command -Times 0
    }
}

Describe 'Test-SpoorMicrosoftSignature' {
    It 'geeft <Verwacht> voor <Naam> met status <Status>' -ForEach @(
        @{ Naam = 'CN=Microsoft Corporation, O=Microsoft Corporation, C=US'; Status = 'Valid'; Verwacht = $true }
        @{ Naam = 'CN=Microsoft Corporation, O=Microsoft Corporation, C=US'; Status = 'HashMismatch'; Verwacht = $false }
        @{ Naam = 'CN=Not Microsoft Corporation'; Status = 'Valid'; Verwacht = $false }
        @{ Naam = 'CN=Iemand, O=Microsoft Corporation'; Status = 'Valid'; Verwacht = $false }
    ) {
        $global:SpoorTestHandtekening = [PSCustomObject]@{ Status = $Status; SignerCertificate = (New-SpoorTestCertificate -Subject $Naam) }
        Mock -ModuleName Spoor -CommandName Get-AuthenticodeSignature -MockWith { $global:SpoorTestHandtekening }
        InModuleScope -ModuleName Spoor { Test-SpoorMicrosoftSignature -Path 'x.exe' } | Should -Be $Verwacht
        Remove-Variable -Name SpoorTestHandtekening -Scope Global
    }
}

Describe 'Install-SpoorTool' {
    BeforeEach {
        $global:SpoorTestConfig = New-SpoorTestConfig -OutputPath (Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString()))
        $global:SpoorTestConfig.Tools = @{ Path = (Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString())) }
        $global:SpoorTestZip = Join-Path -Path $TestDrive -ChildPath "$([guid]::NewGuid()).zip"
        $exe = Join-Path -Path $TestDrive -ChildPath 'autorunsc64.exe'
        'nep' | Set-Content -LiteralPath $exe
        Compress-Archive -LiteralPath $exe -DestinationPath $global:SpoorTestZip

        Mock -ModuleName Spoor -CommandName Get-SpoorConfig -MockWith { $global:SpoorTestConfig }
        Mock -ModuleName Spoor -CommandName Write-SpoorLog
        Mock -ModuleName Spoor -CommandName Invoke-WebRequest -MockWith { Copy-Item -LiteralPath $global:SpoorTestZip -Destination $OutFile }
        Mock -ModuleName Spoor -CommandName Test-SpoorMicrosoftSignature -MockWith { $true }
        $script:Doel = Join-Path -Path $global:SpoorTestConfig.Tools.Path -ChildPath 'autorunsc64.exe'
    }

    AfterAll {
        Remove-Variable -Name SpoorTestConfig, SpoorTestZip -Scope Global -ErrorAction SilentlyContinue
    }

    It 'downloadt bij Microsoft en zet de tool in Tools.Path' {
        $resultaat = Install-SpoorTool -Name 'Autoruns'
        $resultaat.Path | Should -Be $script:Doel
        $resultaat.Sha256 | Should -Be (Get-FileHash -LiteralPath $script:Doel).Hash
        Should -Invoke -ModuleName Spoor -CommandName Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { $Uri -eq 'https://download.sysinternals.com/files/Autoruns.zip' }
    }

    It 'verwijdert een bestand zonder geldige handtekening en geeft een fout' {
        Mock -ModuleName Spoor -CommandName Test-SpoorMicrosoftSignature -MockWith { $global:SpoorTestGezien = $Path; $false }
        { Install-SpoorTool -Name 'Autoruns' } | Should -Throw -ExpectedMessage '*geen geldige handtekening*'
        Test-Path -LiteralPath $script:Doel | Should -Be $false
        Test-Path -LiteralPath $global:SpoorTestGezien | Should -Be $false
        Remove-Variable -Name SpoorTestGezien -Scope Global
    }

    It 'downloadt niets met -WhatIf, en geeft een fout bij een onbekende naam' {
        Install-SpoorTool -Name 'Autoruns' -WhatIf
        Should -Invoke -ModuleName Spoor -CommandName Invoke-WebRequest -Times 0
        { Install-SpoorTool -Name 'Iets' } | Should -Throw -ExpectedMessage '*Beschikbaar: Autoruns*'
    }
}
