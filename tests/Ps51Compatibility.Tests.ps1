<#
    Statische (AST-)controles voor code die op de doel-pc draait, in Windows PowerShell 5.1:
    Client/ (standalone, powershell.exe -File) en Collectors/ (via Invoke-Command naar de
    doel-pc, zie Invoke-SpoorCollectorRun). Deze patronen gaven op de echte VM's fouten die de
    gemockte Pester-tests niet konden vinden, omdat Pester hier in PowerShell 7 draait: daar
    werken ze wél.
#>

BeforeDiscovery {
    $script:TeControlerenMappen = @(
        (Join-Path -Path $PSScriptRoot -ChildPath '..\src\Spoor\Environments\Workgroup\Client')
        (Join-Path -Path $PSScriptRoot -ChildPath '..\src\Spoor\Collectors')
    )
    $script:TeControlerenBestanden = @(
        Get-ChildItem -Path $script:TeControlerenMappen -Filter '*.ps1' -Recurse |
            Sort-Object -Property FullName
    )
}

BeforeAll {
    # Geeft, voor één bestand, de namen van de param()-parameters terug wiens standaardwaarde
    # $PSScriptRoot gebruikt. In Windows PowerShell 5.1 is $PSScriptRoot op het moment dat
    # param()-standaardwaarden bepaald worden nog leeg bij "powershell.exe -File" vanuit een
    # andere werkmap: Join-Path krijgt dan een lege Path en gooit een fout (zie Fix 1).
    function Get-PSScriptRootInParamDefault {
        param([string]$Path)

        $fouten = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$fouten)
        if ($fouten) {
            throw "Syntaxfout in '$Path': $($fouten[0].Message)"
        }

        $paramBlokken = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.ParamBlockAst] }, $true)
        foreach ($blok in $paramBlokken) {
            foreach ($parameter in $blok.Parameters) {
                if ($null -eq $parameter.DefaultValue) {
                    continue
                }
                $gebruiktPSScriptRoot = $parameter.DefaultValue.FindAll({
                        param($node)
                        $node -is [System.Management.Automation.Language.VariableExpressionAst] -and
                        $node.VariablePath.UserPath -eq 'PSScriptRoot'
                    }, $true)
                if (@($gebruiktPSScriptRoot).Count -gt 0) {
                    $parameter.Name.VariablePath.UserPath
                }
            }
        }
    }
}

Describe 'PowerShell 5.1-compatibiliteit van Client- en Collectors-scripts' {
    It 'gebruikt in <_.Name> geen $PSScriptRoot in een param()-standaardwaarde' -ForEach $script:TeControlerenBestanden {
        $gevonden = @(Get-PSScriptRootInParamDefault -Path $_.FullName)
        $gevonden | Should -BeNullOrEmpty -Because "`$PSScriptRoot is leeg in Windows PowerShell 5.1 als param()-standaardwaarden bepaald worden bij 'powershell.exe -File' vanuit een andere werkmap; bepaal de standaard in de body van het script (parameter(s): $($gevonden -join ', '))"
    }
}
