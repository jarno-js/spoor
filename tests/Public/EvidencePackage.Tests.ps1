BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '..\Helpers\SpoorRunHelpers.ps1')
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1') -Force

    function Read-Custody {
        param([string]$Run)
        @(Get-Content -LiteralPath (Join-Path -Path $Run -ChildPath 'custody.jsonl') | ForEach-Object { $_ | ConvertFrom-Json })
    }

    # Wijzigt precies een byte, zoals een heel voorzichtige vervalser zou doen
    function Edit-EenByte {
        param([string]$Pad)
        Set-ItemProperty -LiteralPath $Pad -Name IsReadOnly -Value $false
        $bytes = [System.IO.File]::ReadAllBytes($Pad)
        $bytes[-5] = $bytes[-5] -bxor 1
        [System.IO.File]::WriteAllBytes($Pad, $bytes)
    }
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'New-SpoorEvidencePackage' {
    BeforeEach {
        Mock -ModuleName Spoor -CommandName Write-Information
        $script:Run = New-SpoorTestRun -Basis $TestDrive
    }

    It 'schrijft een manifest met elk bestand en de juiste hash' {
        $pakket = New-SpoorEvidencePackage -Path $script:Run -ConfigSha256 'ABC'
        $manifest = Get-Content -LiteralPath (Join-Path -Path $script:Run -ChildPath 'manifest.json') -Raw | ConvertFrom-Json

        $manifest.RunId | Should -Be '11111111-2222-3333-4444-555555555555'
        $manifest.Examiner | Should -Be ([System.Security.Principal.WindowsIdentity]::GetCurrent().Name)
        $manifest.ManagementHost | Should -Be $env:COMPUTERNAME
        $manifest.SpoorVersion | Should -Not -BeNullOrEmpty
        $manifest.ConfigSha256 | Should -Be 'ABC'
        $manifest.Files.RelativePath -join ',' | Should -Be 'PC-01/C1-Alfa.json,PC-01/C6-Beta.json,PC-01/collection.json'
        foreach ($bestand in $manifest.Files) {
            $echt = Get-Item -LiteralPath (Join-Path -Path $script:Run -ChildPath $bestand.RelativePath)
            $bestand.Sha256 | Should -Be (Get-FileHash -LiteralPath $echt.FullName -Algorithm SHA256).Hash
            $bestand.SizeBytes | Should -Be $echt.Length
            $bestand.ComputerName | Should -Be 'PC-01'
        }
        $manifest.Files[0].CollectorId | Should -Be 'C1'
        $manifest.Files[2].CollectorId | Should -BeNullOrEmpty
        $pakket.FileCount | Should -Be 3
    }

    It 'schrijft manifest.sha256 en de zip-hash in het formaat van sha256sum' {
        $pakket = New-SpoorEvidencePackage -Path $script:Run
        $hash = (Get-FileHash -LiteralPath (Join-Path -Path $script:Run -ChildPath 'manifest.json') -Algorithm SHA256).Hash
        $pakket.ManifestSha256 | Should -Be $hash
        [System.IO.File]::ReadAllText((Join-Path -Path $script:Run -ChildPath 'manifest.sha256')) | Should -Be "$hash  manifest.json`n"

        $pakket.ZipPath | Should -Be "$script:Run.zip"
        $zipHash = (Get-FileHash -LiteralPath $pakket.ZipPath -Algorithm SHA256).Hash
        $pakket.ZipSha256 | Should -Be $zipHash
        [System.IO.File]::ReadAllText("$($pakket.ZipPath).sha256") | Should -Be "$zipHash  20261216-100000_11111111.zip`n"
    }

    It 'noteert het verzegelen in custody.jsonl, dat zelf niet in het manifest staat' {
        $pakket = New-SpoorEvidencePackage -Path $script:Run
        $regels = @(Read-Custody -Run $script:Run)
        $regels.Count | Should -Be 1
        $regels[0].Action | Should -Be 'Verzegeld'
        $regels[0].ManifestSha256 | Should -Be $pakket.ManifestSha256
        $regels[0].Examiner | Should -Not -BeNullOrEmpty
        Get-Content -LiteralPath (Join-Path -Path $script:Run -ChildPath 'manifest.json') -Raw | Should -Not -Match 'custody'
    }

    It 'zet alles op alleen-lezen, behalve custody.jsonl' {
        New-SpoorEvidencePackage -Path $script:Run | Out-Null
        $schrijfbaar = @(Get-ChildItem -LiteralPath $script:Run -Recurse -File | Where-Object { -not $_.IsReadOnly })
        $schrijfbaar.Name | Should -Be 'custody.jsonl'
    }

    It 'schrijft niets met -WhatIf' {
        New-SpoorEvidencePackage -Path $script:Run -WhatIf | Should -BeNullOrEmpty
        @(Get-ChildItem -LiteralPath $script:Run -Recurse -File).Count | Should -Be 3
        @(Get-ChildItem -LiteralPath $script:Run -Recurse -File | Where-Object { $_.IsReadOnly }).Count | Should -Be 0
        Test-Path -LiteralPath "$script:Run.zip" | Should -Be $false
    }

    It 'weigert een tweede keer te verzegelen: dat zou gewijzigd bewijs een kloppend manifest geven' {
        New-SpoorEvidencePackage -Path $script:Run | Out-Null
        { New-SpoorEvidencePackage -Path $script:Run } | Should -Throw -ExpectedMessage '*al verzegeld*'
    }

    It 'weigert een map die geen verzamelrun is, en maakt daar niets alleen-lezen' {
        $map = Join-Path -Path $TestDrive -ChildPath 'gewone-map'
        New-Item -ItemType Directory -Path $map -Force | Out-Null
        'x' | Set-Content -LiteralPath (Join-Path -Path $map -ChildPath 'bestand.txt')
        { New-SpoorEvidencePackage -Path $map } | Should -Throw -ExpectedMessage '*geen verzamelrun*'
        (Get-Item -LiteralPath (Join-Path -Path $map -ChildPath 'bestand.txt')).IsReadOnly | Should -Be $false
    }
}

Describe 'Test-SpoorEvidencePackage' {
    BeforeEach {
        Mock -ModuleName Spoor -CommandName Write-Information
        Mock -ModuleName Spoor -CommandName Write-Warning
        $script:Run = New-SpoorTestRun -Basis $TestDrive
        $script:Pakket = New-SpoorEvidencePackage -Path $script:Run
        $script:Manifest = Join-Path -Path $script:Run -ChildPath 'manifest.json'
    }

    It 'keurt een ongewijzigd pakket goed, ook een tweede keer (custody.jsonl is dan gegroeid)' {
        (Test-SpoorEvidencePackage -Path $script:Run).IsIntact | Should -Be $true
        $resultaat = Test-SpoorEvidencePackage -Path $script:Run -ExpectedManifestSha256 $script:Pakket.ManifestSha256
        $resultaat.IsIntact | Should -Be $true
        $resultaat.ManifestOk | Should -Be $true
        $resultaat.ZipOk | Should -BeNullOrEmpty
        $resultaat.Summary | Should -Match '^INTACT'

        $regels = @(Read-Custody -Run $script:Run)
        $regels.Action -join ',' | Should -Be 'Verzegeld,Gecontroleerd,Gecontroleerd'
        $regels[2].Comment | Should -Match '^INTACT'
    }

    It 'ontdekt een bestand waarvan een byte gewijzigd is' {
        Edit-EenByte -Pad (Join-Path -Path $script:Run -ChildPath 'PC-01\C6-Beta.json')
        $resultaat = Test-SpoorEvidencePackage -Path $script:Run
        $resultaat.IsIntact | Should -Be $false
        $resultaat.ManifestOk | Should -Be $true
        $resultaat.Modified | Should -Be 'PC-01/C6-Beta.json'
        $resultaat.Missing.Count | Should -Be 0
        $resultaat.Summary | Should -Match 'NIET INTACT.*gewijzigd: PC-01/C6-Beta.json'
        (Read-Custody -Run $script:Run)[-1].Comment | Should -Match 'NIET INTACT'
    }

    It 'ontdekt een verwijderd bestand' {
        Remove-Item -LiteralPath (Join-Path -Path $script:Run -ChildPath 'PC-01\C1-Alfa.json') -Force
        $resultaat = Test-SpoorEvidencePackage -Path $script:Run
        $resultaat.IsIntact | Should -Be $false
        $resultaat.Missing | Should -Be 'PC-01/C1-Alfa.json'
    }

    It 'ontdekt een toegevoegd bestand, ook verborgen of met de naam van een pakketbestand in een submap' {
        $verborgen = Join-Path -Path $script:Run -ChildPath 'PC-01\nieuw.json'
        'x' | Set-Content -LiteralPath $verborgen
        (Get-Item -LiteralPath $verborgen).Attributes = 'Hidden'
        'x' | Set-Content -LiteralPath (Join-Path -Path $script:Run -ChildPath 'PC-01\custody.jsonl')
        $resultaat = Test-SpoorEvidencePackage -Path $script:Run
        $resultaat.IsIntact | Should -Be $false
        $resultaat.Unexpected -join ',' | Should -Be 'PC-01/custody.jsonl,PC-01/nieuw.json'
    }

    It 'ontdekt een gewijzigd manifest' {
        Edit-EenByte -Pad $script:Manifest
        $resultaat = Test-SpoorEvidencePackage -Path $script:Run
        $resultaat.ManifestOk | Should -Be $false
        $resultaat.IsIntact | Should -Be $false
    }

    It 'ontdekt een VOLLEDIG vervalst pakket enkel met de apart genoteerde hash' {
        # De vervalser past het bewijs aan en maakt manifest en manifest.sha256 netjes opnieuw
        $bewijs = Join-Path -Path $script:Run -ChildPath 'PC-01\C6-Beta.json'
        Edit-EenByte -Pad $bewijs
        Get-ChildItem -LiteralPath $script:Run -File | Remove-Item -Force
        Remove-Item -LiteralPath "$script:Run.zip" -Force
        New-SpoorEvidencePackage -Path $script:Run | Out-Null

        (Test-SpoorEvidencePackage -Path $script:Run).IsIntact | Should -Be $true
        $resultaat = Test-SpoorEvidencePackage -Path $script:Run -ExpectedManifestSha256 $script:Pakket.ManifestSha256
        $resultaat.IsIntact | Should -Be $false
        $resultaat.ManifestOk | Should -Be $false
        $resultaat.Summary | Should -Match 'apart genoteerde hash'
    }

    It 'controleert een zip en laat geen tijdelijke bestanden achter' {
        $voor = @(Get-ChildItem -Path ([System.IO.Path]::GetTempPath()) -Directory -Filter 'Spoor-*').Count
        $resultaat = Test-SpoorEvidencePackage -Path $script:Pakket.ZipPath -ExpectedManifestSha256 $script:Pakket.ManifestSha256
        $resultaat.IsIntact | Should -Be $true
        $resultaat.ZipOk | Should -Be $true
        @(Get-ChildItem -Path ([System.IO.Path]::GetTempPath()) -Directory -Filter 'Spoor-*').Count | Should -Be $voor
    }

    It 'ontdekt een gewijzigd bestand in een zip, en een zip die niet bij zijn hash past' {
        $zip = [System.IO.Compression.ZipFile]::Open($script:Pakket.ZipPath, 'Update')
        try {
            $item = $zip.Entries | Where-Object { $_.FullName -match 'C6-Beta\.json$' }
            $naam = $item.FullName
            $item.Delete()
            $schrijver = [System.IO.StreamWriter]::new($zip.CreateEntry($naam).Open())
            $schrijver.Write('vervalst')
            $schrijver.Dispose()
        } finally {
            $zip.Dispose()
        }
        $resultaat = Test-SpoorEvidencePackage -Path $script:Pakket.ZipPath
        $resultaat.IsIntact | Should -Be $false
        $resultaat.ZipOk | Should -Be $false
        $resultaat.Modified | Should -Be 'PC-01/C6-Beta.json'
    }

    It 'geeft ZipOk $null als er geen hashbestand naast de zip staat' {
        Remove-Item -LiteralPath "$($script:Pakket.ZipPath).sha256"
        $resultaat = Test-SpoorEvidencePackage -Path $script:Pakket.ZipPath
        $resultaat.ZipOk | Should -BeNullOrEmpty
        $resultaat.IsIntact | Should -Be $true
        $resultaat.Summary | Should -Match 'geen .sha256-bestand'
    }

    It 'geeft een duidelijke fout als de map nooit verzegeld is' {
        { Test-SpoorEvidencePackage -Path (New-SpoorTestRun -Basis $TestDrive) } | Should -Throw -ExpectedMessage '*geen manifest.json*'
    }
}
