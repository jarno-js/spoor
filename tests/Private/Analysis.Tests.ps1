BeforeAll {
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1') -Force

    function New-Signaal {
        param([string]$Regel = 'R1', [string]$Type = 'File', [string]$Sleutel = 'c:\a\x.exe', [int]$Gewicht = 2, [object[]]$Bewijs = @())
        [PSCustomObject]@{
            RuleId = $Regel; SubjectType = $Type; SubjectKey = $Sleutel; Subject = $Sleutel.ToUpperInvariant(); Title = 'T'; Detail = 'D'
            Weight = $Gewicht; MitreAttack = @("T100$($Regel.Substring(1))"); Evidence = $Bewijs; Timestamp = ''
        }
    }

    function Test-Uitzondering {
        param($Signaal = (New-Signaal), [object[]]$Items, [hashtable[]]$Lijst)
        InModuleScope -ModuleName Spoor -Parameters @{ S = $Signaal; I = $Items; L = $Lijst } {
            param($S, $I, $L)
            Test-SpoorAllowlist -Signal $S -Item $I -Allowlist $L
        }
    }

    function Merge-Signaal {
        param([object[]]$Signalen, [hashtable]$Drempels = @{})
        InModuleScope -ModuleName Spoor -Parameters @{ S = $Signalen; D = $Drempels } {
            param($S, $D)
            $regels = @([PSCustomObject]@{ Id = 'R1'; Recommendation = 'Advies 1' }, [PSCustomObject]@{ Id = 'R2'; Recommendation = 'Advies 2' })
            Merge-SpoorSignal -Signal $S -ComputerName 'PC-01' -Rule $regels @D
        }
    }

    $script:Item = [PSCustomObject]@{
        Path = 'C:\Users\Jan\AppData\Local\App\x.exe'; SignatureStatus = 'Valid'
        Signer = 'CN="Anthropic, PBC", O=Voorbeeld NV, C=US'; Sha256 = ('A' * 64)
    }
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Test-SpoorAllowlist' {
    It 'vergelijkt een pad met wildcards, niet hoofdlettergevoelig' {
        (Test-Uitzondering -Items $script:Item -Lijst @{ Path = 'c:\users\*\appdata\local\app\*'; Reason = 'ok' }).Reason | Should -Be 'ok'
        Test-Uitzondering -Items $script:Item -Lijst @{ Path = 'C:\Program Files\*'; Reason = 'ok' } | Should -BeNullOrEmpty
    }

    It 'herkent de uitgever aan CN of O: <_>' -ForEach @('Anthropic, PBC', 'Voorbeeld NV') {
        Test-Uitzondering -Items $script:Item -Lijst @{ Publisher = $_; Reason = 'ok' } | Should -Not -BeNullOrEmpty
    }

    It 'negeert de uitgever als de handtekening niet Valid is' {
        $vervalst = $script:Item.PSObject.Copy()
        $vervalst.SignatureStatus = 'UnknownError'
        Test-Uitzondering -Items $vervalst -Lijst @{ Publisher = 'Voorbeeld NV'; Reason = 'ok' } | Should -BeNullOrEmpty
    }

    It 'laat zich niet misleiden door een uitgever binnen een ander veld' {
        $misleidend = $script:Item.PSObject.Copy()
        $misleidend.Signer = 'CN=Boef, OU="x, O=Microsoft Corporation", C=US'
        Test-Uitzondering -Items $misleidend -Lijst @{ Publisher = 'Microsoft Corporation'; Reason = 'ok' } | Should -BeNullOrEmpty
    }

    It 'vergelijkt de hash exact' {
        Test-Uitzondering -Items $script:Item -Lijst @{ Sha256 = ('a' * 64); Reason = 'ok' } | Should -Not -BeNullOrEmpty
        Test-Uitzondering -Items $script:Item -Lijst @{ Sha256 = ('B' * 64); Reason = 'ok' } | Should -BeNullOrEmpty
    }

    It 'past een uitzondering enkel toe op de opgegeven regels' {
        $lijst = @{ Path = '*\App\*'; Reason = 'ok'; Rules = @('R1') }
        Test-Uitzondering -Signaal (New-Signaal -Regel 'R1') -Items $script:Item -Lijst $lijst | Should -Not -BeNullOrEmpty
        Test-Uitzondering -Signaal (New-Signaal -Regel 'R2') -Items $script:Item -Lijst $lijst | Should -BeNullOrEmpty
    }

    It 'geeft de eerste passende uitzondering; meerdere criteria gelden samen' {
        $lijst = @(@{ Path = '*\App\*'; Sha256 = ('B' * 64); Reason = 'fout' }, @{ Path = '*\App\*'; Reason = 'eerste' }, @{ Path = '*'; Reason = 'tweede' })
        (Test-Uitzondering -Items $script:Item -Lijst $lijst).Reason | Should -Be 'eerste'
    }

    It 'onderdrukt niets als maar een deel van de items past, of als er geen items zijn' {
        $ander = $script:Item.PSObject.Copy()
        $ander.Sha256 = 'B' * 64
        $lijst = @{ Sha256 = ('A' * 64); Reason = 'ok' }
        Test-Uitzondering -Items $script:Item, $ander -Lijst $lijst | Should -BeNullOrEmpty
        Test-Uitzondering -Items @() -Lijst $lijst | Should -BeNullOrEmpty
    }
}

Describe 'Get-SpoorSignalItem' {
    It 'vindt het item via Evidence en negeert een ander bestand met dezelfde Key' {
        $signaal = New-Signaal -Bewijs ([PSCustomObject]@{ CollectorId = 'C2'; Key = 'k' })
        $data = @{ C2 = @(
                [PSCustomObject]@{ Key = 'k'; ImagePath = '\\?\C:\A\x.exe'; Sha256 = 'H1'; SignatureStatus = 'Valid'; Signer = 'S' }
                [PSCustomObject]@{ Key = 'k'; ImagePath = 'C:\A\anders.exe'; Sha256 = 'H2'; SignatureStatus = 'Valid'; Signer = 'S' }
                [PSCustomObject]@{ Key = 'l'; ImagePath = 'C:\A\x.exe'; Sha256 = 'H3'; SignatureStatus = 'Valid'; Signer = 'S' }
            )
        }
        $items = @(InModuleScope -ModuleName Spoor -Parameters @{ S = $signaal; D = $data } { param($S, $D) Get-SpoorSignalItem -Signal $S -Data $D })
        $items.Count | Should -Be 1
        $items[0].Path | Should -Be 'C:\A\x.exe'
        $items[0].Sha256 | Should -Be 'H1'
    }
}

Describe 'Merge-SpoorSignal' {
    It 'maakt van twee regels over hetzelfde bestand een kritieke bevinding' {
        $bevinding = @(Merge-Signaal -Signalen (New-Signaal -Regel 'R1' -Gewicht 3), (New-Signaal -Regel 'R2' -Gewicht 2))
        $bevinding.Count | Should -Be 1
        $bevinding[0].Severity | Should -Be 'Kritiek'
        $bevinding[0].Score | Should -Be 5
        $bevinding[0].Rules -join ',' | Should -Be 'R1,R2'
        $bevinding[0].MitreAttack -join ',' | Should -Be 'T1001,T1002'
        $bevinding[0].Recommendations.Count | Should -Be 2
        $bevinding[0].Subject | Should -Be 'C:\A\X.EXE'
        $bevinding[0].FindingId | Should -Match '^[0-9A-F]{12}$'
    }

    It 'blijft bij een regel een Waarschuwing, ook met een hoog gewicht of meerdere signalen' {
        $bevinding = @(Merge-Signaal -Signalen (New-Signaal -Gewicht 50), (New-Signaal -Gewicht 50))
        $bevinding.Count | Should -Be 1
        $bevinding[0].Score | Should -Be 100
        $bevinding[0].Severity | Should -Be 'Waarschuwing'
    }

    It 'combineert geen verschillende onderwerpen' {
        $bevindingen = @(Merge-Signaal -Signalen (New-Signaal -Regel 'R1' -Sleutel 'a'), (New-Signaal -Regel 'R2' -Sleutel 'b'), (New-Signaal -Regel 'R2' -Type 'Account' -Sleutel 'a'))
        $bevindingen.Count | Should -Be 3
        $bevindingen.Severity | Should -Not -Contain 'Kritiek'
    }

    It 'gebruikt de drempels uit de configuratie' {
        $twee = (New-Signaal -Regel 'R1' -Gewicht 1), (New-Signaal -Regel 'R2' -Gewicht 1)
        (Merge-Signaal -Signalen $twee -Drempels @{ CriticalMinRules = 3 }).Severity | Should -Be 'Waarschuwing'
        (Merge-Signaal -Signalen $twee -Drempels @{ CriticalMinRules = 3; WarningMinWeight = 3 }).Severity | Should -Be 'Info'
    }

    It 'zet de ernstigste eerst, en geeft dezelfde id bij een nieuwe analyse' {
        $signalen = (New-Signaal -Sleutel 'laag' -Gewicht 9), (New-Signaal -Regel 'R1' -Sleutel 'hoog' -Gewicht 1), (New-Signaal -Regel 'R2' -Sleutel 'hoog' -Gewicht 1)
        $een = @(Merge-Signaal -Signalen $signalen)
        $een.SubjectKey -join ',' | Should -Be 'hoog,laag'
        (Merge-Signaal -Signalen $signalen).FindingId | Should -Be $een.FindingId
    }

    It 'geeft niets terug zonder signalen' {
        @(Merge-Signaal -Signalen @()).Count | Should -Be 0
    }

    It 'telt signalen met gewicht 0 niet mee voor Kritiek, ook niet van twee verschillende regels' {
        $bevinding = @(Merge-Signaal -Signalen (New-Signaal -Regel 'R1' -Gewicht 0), (New-Signaal -Regel 'R2' -Gewicht 0))
        $bevinding.Count | Should -Be 1
        $bevinding[0].Severity | Should -Be 'Info'
        $bevinding[0].Score | Should -Be 0
        $bevinding[0].Rules -join ',' | Should -Be 'R1,R2'
        $bevinding[0].Signals.Count | Should -Be 2
    }

    It 'blijft Waarschuwing (geen Kritiek) als maar één van de twee regels een echt signaal (gewicht > 0) geeft' {
        $bevinding = @(Merge-Signaal -Signalen (New-Signaal -Regel 'R1' -Gewicht 3), (New-Signaal -Regel 'R2' -Gewicht 0))
        $bevinding[0].Severity | Should -Be 'Waarschuwing'
        $bevinding[0].Score | Should -Be 3
        # Het gewicht-0-signaal blijft wel zichtbaar bij de bevinding
        $bevinding[0].Signals.RuleId | Should -Contain 'R2'
    }
}
