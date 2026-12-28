BeforeAll {
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1') -Force
    $script:TestConfig = @{ Output = @{ Path = Join-Path -Path $TestDrive -ChildPath 'Output' }; VirusTotal = @{ Enabled = $true; ApiKeyEnvVar = 'SPOOR_VT_APIKEY_PUBTEST' } }
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Get-SpoorVirusTotalReport' {
    BeforeEach {
        Mock -ModuleName Spoor -CommandName Get-SpoorConfig -MockWith { $script:TestConfig }
        Mock -ModuleName Spoor -CommandName Write-Information
    }

    It 'vraagt de opgegeven hash op (handmatige controle)' {
        Mock -ModuleName Spoor -CommandName Request-SpoorVirusTotalReport -MockWith {
            @([PSCustomObject]@{ Sha256 = $Sha256[0]; Status = 'Gevonden'; Malicious = 0; Suspicious = 0; Harmless = 1; Undetected = 1; MeaningfulName = $null; FirstSeen = $null; Link = 'link'; FromCache = $false; CheckedAtUtc = (Get-Date).ToString('o') })
        }
        $hash = 'a' * 64
        $resultaat = Get-SpoorVirusTotalReport -Sha256 $hash
        $resultaat.Sha256 | Should -Be $hash
        $resultaat.PSObject.TypeNames | Should -Contain 'Spoor.VirusTotalReport'
    }

    It 'accepteert meerdere hashes via de pipeline' {
        Mock -ModuleName Spoor -CommandName Request-SpoorVirusTotalReport -MockWith {
            foreach ($h in $Sha256) { [PSCustomObject]@{ Sha256 = $h; Status = 'Onbekend'; Malicious = $null; Suspicious = $null; Harmless = $null; Undetected = $null; MeaningfulName = $null; FirstSeen = $null; Link = 'link'; FromCache = $false; CheckedAtUtc = (Get-Date).ToString('o') } }
        }
        $hashes = @(('a' * 64), ('b' * 64))
        $resultaten = @($hashes | Get-SpoorVirusTotalReport)
        $resultaten.Count | Should -Be 2
        $resultaten.Sha256 | Should -Be $hashes
    }

    It 'berekent met -Path de hash lokaal en uploadt enkel die hash, nooit het bestand' {
        $bestand = Join-Path -Path $TestDrive -ChildPath 'verdacht.exe'
        'inhoud van het testbestand' | Set-Content -LiteralPath $bestand
        $verwachteHash = (Get-FileHash -LiteralPath $bestand -Algorithm SHA256).Hash

        Mock -ModuleName Spoor -CommandName Request-SpoorVirusTotalReport -MockWith {
            @([PSCustomObject]@{ Sha256 = $Sha256[0]; Status = 'Onbekend'; Malicious = $null; Suspicious = $null; Harmless = $null; Undetected = $null; MeaningfulName = $null; FirstSeen = $null; Link = 'link'; FromCache = $false; CheckedAtUtc = (Get-Date).ToString('o') })
        }
        Get-SpoorVirusTotalReport -Path $bestand | Out-Null
        Should -Invoke -ModuleName Spoor -CommandName Request-SpoorVirusTotalReport -ParameterFilter { $Sha256[0] -eq $verwachteHash } -Times 1 -Exactly
    }

    It 'weigert een ongeldige hash (geen 64 hex-tekens)' {
        { Get-SpoorVirusTotalReport -Sha256 'niet-een-hash' } | Should -Throw
    }
}

Describe 'Get-SpoorVirusTotalReport - EICAR-testhash' -Tag 'Integration', 'Internet' -Skip:(-not $env:SPOOR_VT_APIKEY) {
    BeforeAll {
        $script:EicarHash = '275a021bbfb6489e54d471899f7db9d1663fc695ec2fe2a2c4538aabf651fd0f'
    }

    It 'vindt veel detecties voor de publieke EICAR-testhash, en haalt de tweede keer uit de cache' {
        $config = @{ Output = @{ Path = Join-Path -Path $TestDrive -ChildPath 'VT-EICAR' }; VirusTotal = @{ Enabled = $true; ApiKeyEnvVar = 'SPOOR_VT_APIKEY' } }
        Mock -ModuleName Spoor -CommandName Get-SpoorConfig -MockWith { $config }
        Mock -ModuleName Spoor -CommandName Write-Information

        $eerste = Get-SpoorVirusTotalReport -Sha256 $script:EicarHash
        $eerste.Status | Should -Be 'Gevonden'
        $eerste.Malicious | Should -BeGreaterThan 10
        $eerste.FromCache | Should -Be $false

        $tweede = Get-SpoorVirusTotalReport -Sha256 $script:EicarHash
        $tweede.FromCache | Should -Be $true
    }
}
