<#
    Integratietest: voert Get-MemberViaAdsi (de ADSI-terugval van Collector C3 - Accounts, zie
    Collect.ps1) ECHT uit tegen de groep Administrators van DEZE pc. Dat is veilig: ADSI leest
    hier enkel, er wijzigt niets. Bewijst dat de .psbase-fix (zie BUG uit de VM-eindtest, deel
    12) ook tegen de ECHTE WinNT-provider van Windows werkt, niet enkel tegen een gesimuleerde
    adapterfout (zie de unit-tests in Accounts.Tests.ps1, die dat met Set-StrictMode al wel
    aantonen zonder hier adminrechten voor te vereisen).

    Draait enkel met: scripts/Invoke-SpoorTests.ps1 -IncludeIntegration, en enkel als
    administrator (Get-LocalGroup/ADSI-groepslidmaatschap lezen kan dat eisen, zie
    Test-SpoorClientPrerequisite-stijl controles elders).
#>

BeforeDiscovery {
    $script:IsAdmin = $IsWindows -and ([System.Security.Principal.WindowsPrincipal][System.Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)
}

BeforeAll {
    $collectPad = Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Collectors\Accounts\Collect.ps1'
    $tokens = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($collectPad, [ref]$tokens, [ref]$null)
    $functieAst = $ast.Find({ param($Node) $Node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $Node.Name -eq 'Get-MemberViaAdsi' }, $true)
    if ($null -eq $functieAst) {
        throw "Get-MemberViaAdsi niet gevonden in '$collectPad'; is de functie hernoemd of verplaatst?"
    }
    # ENKEL deze ene functie dot-sourcen, niet het hele Collect.ps1 (dat zou meteen ook de rest
    # van de collector uitvoeren): zo test dit bestand altijd de ECHTE, actuele broncode, zonder
    # ze hier te moeten dupliceren (en dus nooit per ongeluk uit de pas te laten lopen).
    . ([scriptblock]::Create($functieAst.Extent.Text))
}

Describe 'Get-MemberViaAdsi: echt uitgevoerd op de groep Administrators van deze pc' -Tag 'Integration' -Skip:(-not $script:IsAdmin) {
    It 'leest de leden van Administrators via ADSI onder Set-StrictMode, zonder iets te wijzigen' {
        Set-StrictMode -Version Latest
        # Zoeken op SID, nooit op naam: 'Administrators' heet in een andere taal bv.
        # 'Administratoren' (zie dezelfde WHY in Collect.ps1 zelf).
        $groepNaam = (Get-LocalGroup -SID 'S-1-5-32-544').Name

        # De "crasht niet"-controle BUITEN een eigen toekenning houden: Should -Not -Throw
        # evalueert zijn scriptblock in een EIGEN scope, dus een toekenning daarbinnen zou de
        # $leden hieronder nooit bereiken.
        { Get-MemberViaAdsi -GroupName $groepNaam } | Should -Not -Throw
        $leden = @(Get-MemberViaAdsi -GroupName $groepNaam)

        $leden.Count | Should -BeGreaterThan 0
        foreach ($lid in $leden) {
            $lid.Name | Should -Not -BeNullOrEmpty
        }
        # Het ingebouwde admin-account (RID 500) bestaat altijd en zit altijd in deze groep,
        # ook als het uitgeschakeld is (zie dezelfde aanname in Collectors.Integration.Tests.ps1).
        @($leden | Where-Object { "$($_.Sid)" -like '*-500' }).Count | Should -Be 1
    }
}
