BeforeAll {
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\..\src\Spoor\Spoor.psm1') -Force

    function Invoke-Resolve {
        param([hashtable]$Parameters)
        InModuleScope -ModuleName Spoor -Parameters @{ P = $Parameters } { param($P) Resolve-SpoorWorkgroupAddress @P }
    }
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Resolve-SpoorWorkgroupAddress' {
    BeforeEach {
        Mock -ModuleName Spoor -CommandName Write-SpoorLog
        # Geen lokale interfaces (dus niets "lokaal"): Group-SpoorAddressByLocalSubnet laat de
        # volgorde dan ongemoeid, zodat de bestaande "in volgorde"-tests hieronder niet
        # toevallig afhangen van het ECHTE netwerk van de pc waarop de tests draaien. De
        # eigen tests van Group-SpoorAddressByLocalSubnet (tests/Private) dekken het
        # herschikken zelf al grondig.
        Mock -ModuleName Spoor -CommandName Get-NetIPAddress -MockWith { @() }
    }

    It 'geeft het geregistreerde IPv4-adres terug waarnaar de naam resolvet (nooit de naam zelf)' {
        Mock -ModuleName Spoor -CommandName Get-SpoorHostAddress -MockWith { '192.168.1.21' }
        Mock -ModuleName Spoor -CommandName Test-SpoorTcpPort

        $resultaat = Invoke-Resolve -Parameters @{ ComputerName = 'PC-01'; IPv4Address = @('192.168.1.21', '10.0.0.5'); Port = 5986 }

        $resultaat | Should -Be '192.168.1.21'
        Should -Invoke -ModuleName Spoor -CommandName Test-SpoorTcpPort -Times 0
    }

    It 'negeert een adres waarnaar de naam resolvet dat NIET geregistreerd staat (bv. IPv6, of een ander IPv4-adres)' {
        # Get-SpoorHostAddress geeft zelf enkel IPv4 terug, maar hier gaat het om een IPv4-adres
        # dat niet in de registratie staat: dat staat niet in de SAN van het certificaat.
        Mock -ModuleName Spoor -CommandName Get-SpoorHostAddress -MockWith { '192.168.99.99' }
        Mock -ModuleName Spoor -CommandName Test-SpoorTcpPort -MockWith { $ComputerName -eq '10.0.0.5' }

        $resultaat = Invoke-Resolve -Parameters @{ ComputerName = 'PC-01'; IPv4Address = @('192.168.1.21', '10.0.0.5'); Port = 5986 }

        $resultaat | Should -Be '10.0.0.5'
    }

    It 'valt terug op het eerste geregistreerde adres dat op de poort antwoordt als de naam niet resolvet' {
        Mock -ModuleName Spoor -CommandName Get-SpoorHostAddress
        Mock -ModuleName Spoor -CommandName Test-SpoorTcpPort -MockWith { $ComputerName -eq '192.168.1.21' }

        $resultaat = Invoke-Resolve -Parameters @{ ComputerName = 'PC-01'; IPv4Address = @('192.168.1.21', '10.0.0.5'); Port = 5986 }

        $resultaat | Should -Be '192.168.1.21'
        Should -Invoke -ModuleName Spoor -CommandName Test-SpoorTcpPort -Times 1 -Exactly -ParameterFilter { $ComputerName -eq '192.168.1.21' -and $Port -eq 5986 }
    }

    It 'probeert de geregistreerde adressen in volgorde en stopt bij het eerste dat antwoordt' {
        Mock -ModuleName Spoor -CommandName Get-SpoorHostAddress
        Mock -ModuleName Spoor -CommandName Test-SpoorTcpPort -MockWith { $ComputerName -eq '10.0.0.5' }

        $resultaat = Invoke-Resolve -Parameters @{ ComputerName = 'PC-01'; IPv4Address = @('192.168.1.21', '10.0.0.5'); Port = 5986 }

        $resultaat | Should -Be '10.0.0.5'
        Should -Invoke -ModuleName Spoor -CommandName Test-SpoorTcpPort -Times 1 -Exactly -ParameterFilter { $ComputerName -eq '192.168.1.21' }
        Should -Invoke -ModuleName Spoor -CommandName Test-SpoorTcpPort -Times 1 -Exactly -ParameterFilter { $ComputerName -eq '10.0.0.5' }
    }

    It 'geeft een duidelijke fout als geen enkel geregistreerd adres op de poort antwoordt' {
        Mock -ModuleName Spoor -CommandName Get-SpoorHostAddress
        Mock -ModuleName Spoor -CommandName Test-SpoorTcpPort -MockWith { $false }

        { Invoke-Resolve -Parameters @{ ComputerName = 'PC-01'; IPv4Address = @('192.168.1.21', '10.0.0.5'); Port = 5986 } } |
            Should -Throw -ExpectedMessage '*IP-adres gewijzigd*Initialize-SpoorClient*Register-SpoorClient*'
    }

    It 'probeert eerst het geregistreerde adres in hetzelfde subnet als een lokale netwerkkaart (deel 12: host-only beheernetwerk)' {
        # Zoals een VM met zowel een NAT- (10.0.2.15, op ELKE VM hetzelfde en dus NOOIT
        # bereikbaar vanaf de beheer-pc) als een host-only-kaart (192.168.56.x): zonder de
        # herschikking zou Resolve-SpoorWorkgroupAddress eerst 10.0.2.15 proberen, gewoon
        # omdat dat toevallig het EERSTE geregistreerde adres is.
        Mock -ModuleName Spoor -CommandName Get-NetIPAddress -MockWith {
            [PSCustomObject]@{ IPAddress = '192.168.56.10'; PrefixLength = 24 }
        }
        Mock -ModuleName Spoor -CommandName Get-SpoorHostAddress
        $global:SpoorTestVolgorde = [System.Collections.Generic.List[string]]::new()
        Mock -ModuleName Spoor -CommandName Test-SpoorTcpPort -MockWith {
            $global:SpoorTestVolgorde.Add($ComputerName)
            $ComputerName -eq '192.168.56.21'
        }

        $resultaat = Invoke-Resolve -Parameters @{ ComputerName = 'PC-01'; IPv4Address = @('10.0.2.15', '192.168.56.21'); Port = 5986 }

        $resultaat | Should -Be '192.168.56.21'
        # Het bewijs dat ECHT eerst het lokale subnet geprobeerd werd, en niet toevallig de
        # oorspronkelijke registratievolgorde (waar 10.0.2.15 nu net EERST in stond):
        $global:SpoorTestVolgorde | Should -Be @('192.168.56.21')
        Remove-Variable -Name SpoorTestVolgorde -Scope Global -ErrorAction SilentlyContinue
    }

    It 'geeft een duidelijke fout als er geen enkel geregistreerd IPv4-adres is' {
        { Invoke-Resolve -Parameters @{ ComputerName = 'PC-01'; IPv4Address = @(); Port = 5986 } } |
            Should -Throw -ExpectedMessage '*geen geregistreerde IPv4-adressen*Register-SpoorClient*'
    }
}
