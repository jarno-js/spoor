BeforeAll {
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\..\src\Spoor\Spoor.psm1') -Force

    function Invoke-SpoorTestStatusDisplay {
        param([string]$Status)
        InModuleScope -ModuleName Spoor -Parameters @{ S = $Status } {
            param($S)
            ConvertTo-SpoorGuiStatusDisplay -Status $S
        }
    }
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'ConvertTo-SpoorGuiStatusDisplay' {
    It 'geeft <Status> een <Verwacht>-kleur' -ForEach @(
        @{ Status = 'OK'; Verwacht = 'groen' }
        @{ Status = 'Klaar'; Verwacht = 'groen' }
        @{ Status = 'Waarschuwing'; Verwacht = 'oranje' }
        @{ Status = 'Onvolledig'; Verwacht = 'oranje' }
        @{ Status = 'Fout'; Verwacht = 'rood' }
        @{ Status = 'Kritiek'; Verwacht = 'rood' }
        @{ Status = 'Overgeslagen'; Verwacht = 'grijs' }
        @{ Status = 'Info'; Verwacht = 'grijs' }
    ) {
        $resultaat = Invoke-SpoorTestStatusDisplay -Status $Status
        $resultaat.Label | Should -Be $Status

        $alleKleuren = @{
            groen  = '#2E7D32'
            oranje = '#B26A00'
            rood   = '#C62828'
            grijs  = '#616161'
        }
        $resultaat.Color | Should -Be $alleKleuren[$Verwacht]
    }

    It 'geeft een onbekend statuswoord de neutrale grijze kleur, zonder te crashen' {
        { Invoke-SpoorTestStatusDisplay -Status 'IetsWatNogNooitBestond' } | Should -Not -Throw
        (Invoke-SpoorTestStatusDisplay -Status 'IetsWatNogNooitBestond').Color | Should -Be '#616161'
    }

    It 'gebruikt dezelfde kleur voor Fout en Kritiek als Waarschuwing en Onvolledig, telkens consistent' {
        (Invoke-SpoorTestStatusDisplay -Status 'Fout').Color | Should -Be (Invoke-SpoorTestStatusDisplay -Status 'Kritiek').Color
        (Invoke-SpoorTestStatusDisplay -Status 'Waarschuwing').Color | Should -Be (Invoke-SpoorTestStatusDisplay -Status 'Onvolledig').Color
    }
}
