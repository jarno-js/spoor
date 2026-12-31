BeforeAll {
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\..\src\Spoor\Spoor.psm1') -Force
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'ConvertTo-SpoorGuiPrerequisiteRow' {
    It 'voegt een kleur toe, zonder de oorspronkelijke velden te verliezen' {
        $resultaat = @(
            [PSCustomObject]@{ Name = 'PowerShell'; Status = 'OK'; Detail = 'Versie 7.4'; Fix = '' }
            [PSCustomObject]@{ Name = 'VirusTotal'; Status = 'Waarschuwing'; Detail = 'Geen sleutel'; Fix = 'Zet SPOOR_VT_APIKEY' }
        )
        $rijen = InModuleScope -ModuleName Spoor -Parameters @{ R = $resultaat } { param($R) $R | ConvertTo-SpoorGuiPrerequisiteRow }

        $rijen.Count | Should -Be 2
        $rijen[0].Name | Should -Be 'PowerShell'
        $rijen[0].Status | Should -Be 'OK'
        $rijen[0].Detail | Should -Be 'Versie 7.4'
        $rijen[0].Color | Should -Be '#2E7D32'
        $rijen[1].Color | Should -Be '#B26A00'
        $rijen[1].Fix | Should -Be 'Zet SPOOR_VT_APIKEY'
    }
}

Describe 'ConvertTo-SpoorGuiConnectionRow' {
    It 'voegt een kleur toe op basis van Status' {
        $resultaat = @(
            [PSCustomObject]@{ ComputerName = 'PC-01'; Status = 'OK'; PortOpen = $true; SessionOk = $true; IsAdmin = $true; Message = '' }
            [PSCustomObject]@{ ComputerName = 'PC-02'; Status = 'Fout'; PortOpen = $false; SessionOk = $false; IsAdmin = $false; Message = 'niet bereikbaar' }
        )
        $rijen = InModuleScope -ModuleName Spoor -Parameters @{ R = $resultaat } { param($R) $R | ConvertTo-SpoorGuiConnectionRow }

        $rijen[0].ComputerName | Should -Be 'PC-01'
        $rijen[0].Color | Should -Be '#2E7D32'
        $rijen[0].IsAdmin | Should -Be $true
        $rijen[1].Color | Should -Be '#C62828'
        $rijen[1].Message | Should -Be 'niet bereikbaar'
    }
}

Describe 'ConvertTo-SpoorGuiFindingRow' {
    It 'voegt een kleur toe op basis van Severity, en zet Rules/MitreAttack om naar tekst' {
        $bevindingen = @(
            [PSCustomObject]@{
                FindingId = 'F1'; ComputerName = 'PC-01'; Severity = 'Kritiek'; Score = 5
                Subject = 'C:\Kwaad\virus.exe'; Rules = @('R1', 'R4'); MitreAttack = @('T1055', 'T1571')
                Recommendations = @('Isoleer de pc')
            }
        )
        $rijen = InModuleScope -ModuleName Spoor -Parameters @{ B = $bevindingen } { param($B) $B | ConvertTo-SpoorGuiFindingRow }

        $rijen[0].Color | Should -Be '#C62828'
        $rijen[0].Rules | Should -Be 'R1, R4'
        $rijen[0].MitreAttack | Should -Be 'T1055, T1571'
        $rijen[0].Recommendations | Should -Be @('Isoleer de pc')
    }
}
