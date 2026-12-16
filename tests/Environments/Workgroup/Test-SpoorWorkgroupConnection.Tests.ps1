BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '..\..\Helpers\SpoorTestHelpers.ps1')
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\..\src\Spoor\Spoor.psm1') -Force

    function Invoke-Verbindingstest {
        param([hashtable]$Extra = @{})
        $parameters = @{ Config = $script:Config } + $Extra
        InModuleScope -ModuleName Spoor -Parameters @{ P = $parameters } { param($P) Test-SpoorWorkgroupConnection @P }
    }
}

AfterAll {
    Remove-SpoorTestStub
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Test-SpoorWorkgroupConnection' {
    BeforeEach {
        $script:Uitvoer = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString())
        $script:Config = New-SpoorTestConfig -OutputPath $script:Uitvoer
        New-SpoorTestClientFile -OutputPath $script:Uitvoer -ComputerName 'PC-01' | Out-Null
        New-SpoorTestClientFile -OutputPath $script:Uitvoer -ComputerName 'PC-02' | Out-Null
        Mock -ModuleName Spoor -CommandName Write-SpoorLog
        Mock -ModuleName Spoor -CommandName Get-SpoorHostAddress -MockWith { '192.168.1.21' }
        Mock -ModuleName Spoor -CommandName Test-SpoorTcpPort -MockWith { $true }
        Mock -ModuleName Spoor -CommandName New-SpoorWorkgroupSession -MockWith { [PSCustomObject]@{ Doel = "$ComputerName" } }
        # Een echt PSSession-object kan niet zonder verbinding bestaan; daarom het type van
        # de parameter weglaten, zodat de mock ons nagemaakte object aanvaardt.
        Mock -ModuleName Spoor -CommandName Invoke-Command -RemoveParameterType 'Session' -MockWith {
            [PSCustomObject]@{ ComputerName = $Session.Doel; Edition = 'Microsoft Windows 11 Pro (build 26100)'; PSVersion = '5.1.26100.1'; IsAdmin = $true }
        }
        Mock -ModuleName Spoor -CommandName Remove-PSSession -RemoveParameterType 'Session'
    }

    It 'vult alle velden in als de verbinding werkt, en sluit de sessie' {
        $resultaat = Invoke-Verbindingstest -Extra @{ ComputerName = 'PC-01' }
        $resultaat.PortOpen | Should -Be $true
        $resultaat.SessionOk | Should -Be $true
        $resultaat.RemoteComputerName | Should -Be 'PC-01'
        $resultaat.Edition | Should -Match 'Windows 11 Pro'
        $resultaat.PSVersion | Should -Be '5.1.26100.1'
        $resultaat.IsAdmin | Should -Be $true
        $resultaat.Status | Should -Be 'OK'
        # De test blijft kort, ook als verzamelen lang mag duren
        Should -Invoke -ModuleName Spoor -CommandName New-SpoorWorkgroupSession -Times 1 -Exactly -ParameterFilter { $OperationTimeoutSeconds -eq 15 }
        Should -Invoke -ModuleName Spoor -CommandName Test-SpoorTcpPort -Times 1 -Exactly -ParameterFilter { $Port -eq 5986 -and $TimeoutMilliseconds -eq 3000 }
        Should -Invoke -ModuleName Spoor -CommandName Remove-PSSession -Times 1 -Exactly
    }

    It 'test standaard alle pc''s uit de configuratie' {
        (Invoke-Verbindingstest).ComputerName -join ',' | Should -Be 'PC-01,PC-02'
    }

    It 'probeert geen sessie als de poort dicht is' {
        Mock -ModuleName Spoor -CommandName Test-SpoorTcpPort -MockWith { $false }
        $resultaat = Invoke-Verbindingstest -Extra @{ ComputerName = 'PC-01' }
        $resultaat.PortOpen | Should -Be $false
        $resultaat.SessionOk | Should -Be $false
        $resultaat.Status | Should -Be 'Fout'
        $resultaat.Message | Should -Match 'Poort 5986'
        Should -Invoke -ModuleName Spoor -CommandName New-SpoorWorkgroupSession -Times 0
    }

    It 'meldt een pc die niet geregistreerd is' {
        $script:Config.Output.Path = Join-Path -Path $TestDrive -ChildPath 'lege-map'
        $resultaat = Invoke-Verbindingstest -Extra @{ ComputerName = 'PC-01' }
        $resultaat.Status | Should -Be 'Fout'
        $resultaat.Message | Should -Match 'niet geregistreerd'
    }

    It 'sluit de sessie ook als de controle erin faalt' {
        Mock -ModuleName Spoor -CommandName Invoke-Command -RemoveParameterType 'Session' -MockWith { throw 'verbinding verbroken' }
        $resultaat = Invoke-Verbindingstest -Extra @{ ComputerName = 'PC-01' }
        $resultaat.Status | Should -Be 'Fout'
        $resultaat.Message | Should -Match 'verbinding verbroken'
        Should -Invoke -ModuleName Spoor -CommandName Remove-PSSession -Times 1 -Exactly
    }

    It 'geeft Fout als het account geen adminrechten heeft' {
        Mock -ModuleName Spoor -CommandName Invoke-Command -RemoveParameterType 'Session' -MockWith {
            [PSCustomObject]@{ ComputerName = 'PC-01'; Edition = 'x'; PSVersion = '5.1'; IsAdmin = $false }
        }
        $resultaat = Invoke-Verbindingstest -Extra @{ ComputerName = 'PC-01' }
        $resultaat.SessionOk | Should -Be $true
        $resultaat.IsAdmin | Should -Be $false
        $resultaat.Status | Should -Be 'Fout'
        $resultaat.Message | Should -Match 'LocalAccountTokenFilterPolicy'
    }

    It 'test de volgende pc ook als de eerste geen sessie krijgt, en neemt die melding over' {
        # Hier draait de echte New-SpoorWorkgroupSession: zo is ook bewezen dat haar
        # niet-stoppende fout door de verbindingstest opgevangen wordt.
        Mock -ModuleName Spoor -CommandName Test-SpoorWorkgroupSecret -MockWith { $ComputerName -ne 'PC-01' }
        Mock -ModuleName Spoor -CommandName Get-Secret -MockWith { [pscredential]::new('x\spoor-admin', [securestring]::new()) }
        Mock -ModuleName Spoor -CommandName New-PSSession -MockWith { [PSCustomObject]@{ Doel = "$ComputerName" } }
        $echteFunctie = InModuleScope -ModuleName Spoor { (Get-Command -Name 'New-SpoorWorkgroupSession' -CommandType Function).ScriptBlock }
        Mock -ModuleName Spoor -CommandName New-SpoorWorkgroupSession -MockWith $echteFunctie

        $resultaten = @(Invoke-Verbindingstest)
        $resultaten.Count | Should -Be 2
        $resultaten[0].Status | Should -Be 'Fout'
        $resultaten[0].Message | Should -Be 'PC-01 is niet geregistreerd, voer Register-SpoorClient uit.'
        $resultaten[1].Status | Should -Be 'OK'
    }
}
