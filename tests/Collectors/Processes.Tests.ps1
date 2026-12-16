BeforeAll {
    $script:Collect = Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Collectors\Processes\Collect.ps1'
    $script:AlleOpties = @{ IncludeHashes = $true; IncludeSignatures = $true; IncludeOwner = $true }

    function New-NepProces {
        param([int]$Id, [int]$Ouder, [string]$Naam, $Pad, $Gestart = [datetime]'2026-12-16T09:00:00')
        [PSCustomObject]@{
            ProcessId = [uint32]$Id; ParentProcessId = [uint32]$Ouder; Name = $Naam; ExecutablePath = $Pad
            CommandLine = "`"$Pad`" -x"; CreationDate = $Gestart; SessionId = [uint32]1
        }
    }
}

Describe 'Collector C1 - Processes' {
    BeforeEach {
        Mock -CommandName Get-CimInstance -ParameterFilter { $ClassName -eq 'Win32_Process' } -MockWith {
            New-NepProces 0 0 'System Idle Process' $null $null
            New-NepProces 4 0 'System' $null
            New-NepProces 100 4 'services.exe' 'C:\Windows\services.exe'
            New-NepProces 200 100 'svchost.exe' 'C:\Windows\svchost.exe' ([datetime]'2026-12-16T09:01:00')
            New-NepProces 201 100 'svchost.exe' 'c:\windows\SVCHOST.EXE' ([datetime]'2026-12-16T09:01:00')
            New-NepProces 300 9999 'wees.exe' 'C:\Temp\wees.exe'
            # Ouder 200 is pas om 09:01 gestart, dit proces al om 09:00: het id is hergebruikt
            New-NepProces 400 200 'kind.exe' 'C:\Temp\geheim.exe'
        }
        Mock -CommandName Invoke-CimMethod -RemoveParameterType 'InputObject' -MockWith {
            if ($InputObject.ProcessId -eq 300) { throw 'Not found' }
            if ($InputObject.ProcessId -le 4) { return [PSCustomObject]@{ ReturnValue = 2; Domain = $null; User = $null } }
            [PSCustomObject]@{ ReturnValue = 0; Domain = 'PC-01'; User = 'jan' }
        }
        Mock -CommandName Get-FileHash -MockWith {
            if ("$LiteralPath" -like '*geheim*') { throw 'Access to the path is denied.' }
            [PSCustomObject]@{ Hash = 'ABC123' }
        }
        Mock -CommandName Get-AuthenticodeSignature -MockWith {
            [PSCustomObject]@{ Status = 'Valid'; SignerCertificate = [PSCustomObject]@{ Subject = 'CN=Microsoft Windows' } }
        }
        $script:Resultaat = @(& $script:Collect -Options $script:AlleOpties)
    }

    It 'geeft per proces een object met alle velden' {
        $script:Resultaat.Count | Should -Be 7
        $script:Resultaat[0].PSObject.Properties.Name -join ',' |
            Should -Be 'ProcessId,ParentProcessId,ParentName,Name,ExecutablePath,CommandLine,CreationDate,SessionId,Owner,Sha256,SignatureStatus,Signer,Error'
        $proces = $script:Resultaat | Where-Object ProcessId -EQ 200
        $proces.ParentName | Should -Be 'services.exe'
        $proces.Owner | Should -Be 'PC-01\jan'
        $proces.Sha256 | Should -Be 'ABC123'
        $proces.SignatureStatus | Should -Be 'Valid'
        $proces.Signer | Should -Be 'CN=Microsoft Windows'
        $proces.CreationDate | Should -Match '^2026-12-16T\d{2}:01:00\.0000000Z$'
        $proces.Error | Should -BeNullOrEmpty
    }

    It 'berekent hash en handtekening maar een keer per uniek pad, ongeacht hoofdletters' {
        Should -Invoke -CommandName Get-FileHash -Times 1 -Exactly -ParameterFilter { "$LiteralPath" -like '*svchost.exe' }
        Should -Invoke -CommandName Get-AuthenticodeSignature -Times 1 -Exactly -ParameterFilter { "$LiteralPath" -like '*svchost.exe' }
        ($script:Resultaat | Where-Object ProcessId -EQ 201).Sha256 | Should -Be 'ABC123'
    }

    It 'laat de velden leeg bij een proces zonder pad, zonder fout' {
        $proces = $script:Resultaat | Where-Object ProcessId -EQ 4
        $proces.Sha256 | Should -BeNullOrEmpty
        $proces.SignatureStatus | Should -BeNullOrEmpty
        $proces.Owner | Should -BeNullOrEmpty
        $proces.Error | Should -BeNullOrEmpty
    }

    It 'vult Error in bij toegang geweigerd en gaat verder met de andere velden' {
        $proces = $script:Resultaat | Where-Object ProcessId -EQ 400
        $proces.Sha256 | Should -BeNullOrEmpty
        $proces.SignatureStatus | Should -Be 'Valid'
        $proces.Error | Should -Match 'Hash: .*denied'
    }

    It 'gaat verder als een proces intussen gestopt is' {
        $proces = $script:Resultaat | Where-Object ProcessId -EQ 300
        $proces.Error | Should -Match 'Eigenaar: Not found'
        $proces.Sha256 | Should -Be 'ABC123'
    }

    It 'laat ParentName leeg als de ouder niet bestaat of het id hergebruikt is' {
        ($script:Resultaat | Where-Object ProcessId -EQ 300).ParentName | Should -BeNullOrEmpty
        ($script:Resultaat | Where-Object ProcessId -EQ 400).ParentName | Should -BeNullOrEmpty
    }

    It 'vraagt niets extra op als de opties uit staan' {
        $zonder = @(& $script:Collect -Options @{ IncludeHashes = $false; IncludeSignatures = $false; IncludeOwner = $false })
        $zonder.Count | Should -Be 7
        ($zonder | Where-Object ProcessId -EQ 200).Sha256 | Should -BeNullOrEmpty
        # Enkel de 4 unieke paden uit BeforeEach, er kwam niets bij
        Should -Invoke -CommandName Get-FileHash -Times 4 -Exactly
        Should -Invoke -CommandName Invoke-CimMethod -Times 7 -Exactly
    }
}
