BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '..\..\Helpers\SpoorTestHelpers.ps1')
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\..\src\Spoor\Spoor.psm1') -Force

    function Invoke-Sessie {
        param([hashtable]$Extra = @{}, [string[]]$ComputerName = 'PC-01')
        $parameters = @{ Config = $script:Config; ComputerName = $ComputerName } + $Extra
        InModuleScope -ModuleName Spoor -Parameters @{ P = $parameters } { param($P) New-SpoorWorkgroupSession @P }
    }
}

AfterAll {
    Remove-SpoorTestStub
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'New-SpoorWorkgroupSession' {
    BeforeEach {
        $script:Uitvoer = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString())
        $script:Config = New-SpoorTestConfig -OutputPath $script:Uitvoer
        New-SpoorTestClientFile -OutputPath $script:Uitvoer | Out-Null
        Mock -ModuleName Spoor -CommandName Write-SpoorLog
        # Geen lokale interfaces: Resolve-SpoorWorkgroupAddress' eigen herschikking (Sort-
        # SpoorAddressByLocalSubnet, deel 12) laat de registratievolgorde dan ongemoeid, zodat
        # deze tests niet afhangen van het ECHTE netwerk van de pc waarop ze draaien (192.168.1.x
        # en 10.0.0.x hieronder zijn net veelgebruikte, mogelijk ECHTE lokale subnetten).
        Mock -ModuleName Spoor -CommandName Get-NetIPAddress -MockWith { @() }
        Mock -ModuleName Spoor -CommandName Test-SpoorWorkgroupSecret -MockWith { $true }
        Mock -ModuleName Spoor -CommandName Get-Secret -MockWith { [pscredential]::new('PC-01\spoor-admin', [securestring]::new()) }
        Mock -ModuleName Spoor -CommandName Get-SpoorHostAddress -MockWith { '192.168.1.21' }
        # Valt enkel terug op de poorttest als de naam niet naar een geregistreerd IPv4-adres
        # resolvet (zie Resolve-SpoorWorkgroupAddress); hier altijd bereikbaar.
        Mock -ModuleName Spoor -CommandName Test-SpoorTcpPort -MockWith { $true }
        Mock -ModuleName Spoor -CommandName New-PSSession -MockWith { [PSCustomObject]@{ Doel = "$ComputerName" } }
    }

    It 'verbindt op het IPv4-adres waarnaar de naam resolvet (nooit op naam), via HTTPS, met de poort uit de registratie en de credential uit de kluis' {
        (Invoke-Sessie).Doel | Should -Be '192.168.1.21'
        Should -Invoke -ModuleName Spoor -CommandName Get-Secret -Times 1 -Exactly -ParameterFilter { $Name -eq 'Spoor-PC-01' -and $Vault -eq 'Spoor' }
        Should -Invoke -ModuleName Spoor -CommandName New-PSSession -Times 1 -Exactly -ParameterFilter {
            $UseSSL -and $Port -eq 5986 -and $Credential.UserName -eq 'PC-01\spoor-admin' -and $ComputerName -eq '192.168.1.21'
        }
        # Nooit een poorttest nodig: de naam resolvet al naar een geregistreerd adres
        Should -Invoke -ModuleName Spoor -CommandName Test-SpoorTcpPort -Times 0
    }

    It 'valt terug op het eerste geregistreerde IPv4-adres dat bereikbaar is als de naam niet naar een geregistreerd adres resolvet' {
        Mock -ModuleName Spoor -CommandName Get-SpoorHostAddress
        (Invoke-Sessie).Doel | Should -Be '192.168.1.21'
        Should -Invoke -ModuleName Spoor -CommandName Test-SpoorTcpPort -Times 1 -Exactly -ParameterFilter { $ComputerName -eq '192.168.1.21' -and $Port -eq 5986 }
    }

    It 'probeert het tweede geregistreerde IPv4-adres als het eerste niet bereikbaar is' {
        Mock -ModuleName Spoor -CommandName Get-SpoorHostAddress
        Mock -ModuleName Spoor -CommandName Test-SpoorTcpPort -MockWith { $ComputerName -eq '10.0.0.5' }
        (Invoke-Sessie).Doel | Should -Be '10.0.0.5'
    }

    It 'verbindt NOOIT op IPv6: Get-SpoorHostAddress geeft enkel IPv4 terug en de naam wordt zelf nooit meegegeven aan New-PSSession' {
        Invoke-Sessie | Out-Null
        Should -Invoke -ModuleName Spoor -CommandName New-PSSession -Times 1 -Exactly -ParameterFilter { $ComputerName -ne 'PC-01' -and $ComputerName -match '^\d+\.\d+\.\d+\.\d+$' }
    }

    It 'geeft een duidelijke fout als geen enkel geregistreerd adres bereikbaar is' {
        Mock -ModuleName Spoor -CommandName Get-SpoorHostAddress
        Mock -ModuleName Spoor -CommandName Test-SpoorTcpPort -MockWith { $false }
        $uitvoer = @(Invoke-Sessie 2>&1)
        $uitvoer[0] | Should -BeOfType ([System.Management.Automation.ErrorRecord])
        $uitvoer[0].Exception.Message | Should -Match 'IP-adres gewijzigd.*Initialize-SpoorClient.*Register-SpoorClient'
        Should -Invoke -ModuleName Spoor -CommandName New-PSSession -Times 0
    }

    It 'schakelt de certificaatcontrole nooit uit' {
        Invoke-Sessie | Out-Null
        Should -Invoke -ModuleName Spoor -CommandName New-PSSession -Times 1 -Exactly -ParameterFilter {
            -not $SessionOption.SkipCACheck -and -not $SessionOption.SkipCNCheck -and -not $SessionOption.SkipRevocationCheck
        }
    }

    It 'gebruikt aparte timeouts: <Naam>' -ForEach @(
        @{ Naam = 'standaardwaarden'; Configuratie = $null; Extra = @{}; Openen = 15; Bewerking = 600 }
        @{ Naam = 'uit de configuratie'; Configuratie = @{ OpenTimeoutSeconds = 5; OperationTimeoutSeconds = 900 }; Extra = @{}; Openen = 5; Bewerking = 900 }
        @{ Naam = 'een van de twee in de configuratie'; Configuratie = @{ OperationTimeoutSeconds = 900 }; Extra = @{}; Openen = 15; Bewerking = 900 }
        @{ Naam = 'parameter gaat voor op de configuratie'; Configuratie = @{ OpenTimeoutSeconds = 5; OperationTimeoutSeconds = 900 }; Extra = @{ OperationTimeoutSeconds = 20 }; Openen = 5; Bewerking = 20 }
    ) {
        if ($Configuratie) { $script:Config.Connection = $Configuratie }
        Invoke-Sessie -Extra $Extra | Out-Null
        Should -Invoke -ModuleName Spoor -CommandName New-PSSession -Times 1 -Exactly -ParameterFilter {
            $SessionOption.OpenTimeout.TotalSeconds -eq $Openen -and $SessionOption.OperationTimeout.TotalSeconds -eq $Bewerking
        }
    }

    It 'gebruikt -SkipCACheck of -SkipCNCheck nergens in de code van de module' {
        $bron = Join-Path -Path $PSScriptRoot -ChildPath '..\..\..\src\Spoor'
        $gevonden = foreach ($bestand in Get-ChildItem -Path $bron -Filter '*.ps1' -Recurse) {
            $tokens = $null
            [System.Management.Automation.Language.Parser]::ParseFile($bestand.FullName, [ref]$tokens, [ref]$null) | Out-Null
            # Commentaar telt niet mee: daar staat net uitgelegd waarom het niet mag
            $tokens | Where-Object { $_.Kind -ne 'Comment' -and $_.Text -match 'SkipC[AN]Check' }
        }
        $gevonden | Should -BeNullOrEmpty
    }

    It 'geeft een duidelijke, niet-stoppende fout als het <_> ontbreekt' -ForEach @('secret', 'registratiebestand') {
        if ($_ -eq 'secret') {
            Mock -ModuleName Spoor -CommandName Test-SpoorWorkgroupSecret -MockWith { $false }
        } else {
            $script:Config.Output.Path = Join-Path -Path $TestDrive -ChildPath 'lege-map'
        }
        $uitvoer = @(Invoke-Sessie 2>&1)
        $uitvoer.Count | Should -Be 1
        $uitvoer[0] | Should -BeOfType ([System.Management.Automation.ErrorRecord])
        $uitvoer[0].Exception.Message | Should -Be 'PC-01 is niet geregistreerd, voer Register-SpoorClient uit.'
        Should -Invoke -ModuleName Spoor -CommandName New-PSSession -Times 0
    }

    It 'gaat door met de volgende pc als er een faalt, en geeft de vertaalde melding' {
        New-SpoorTestClientFile -OutputPath $script:Uitvoer -ComputerName 'PC-02' | Out-Null
        # PC-01 en PC-02 resolven in deze test naar hetzelfde adres (zie New-SpoorTestClientFile);
        # Resolve-SpoorWorkgroupAddress zelf mocken op naam is hier dus de eenvoudigste manier om
        # de mock voor New-PSSession de twee pc's te laten onderscheiden. Resolve's eigen
        # IP-kiezende logica staat al apart getest in Resolve-SpoorWorkgroupAddress.Tests.ps1.
        Mock -ModuleName Spoor -CommandName Resolve-SpoorWorkgroupAddress -MockWith { "ADRES-VAN-$ComputerName" }
        Mock -ModuleName Spoor -CommandName New-PSSession -ParameterFilter { "$ComputerName" -eq 'ADRES-VAN-PC-01' } -MockWith {
            throw [System.Management.Automation.ErrorRecord]::new([System.Exception]::new('x'), 'AccessDenied,PSSessionOpenFailed', 'OpenError', $null)
        }
        $uitvoer = @(Invoke-Sessie -ComputerName 'PC-01', 'PC-02' 2>&1)
        $fouten = @($uitvoer | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] })
        $fouten.Count | Should -Be 1
        $fouten[0].Exception.Message | Should -Match '^Toegang geweigerd op PC-01'
        @($uitvoer | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }).Doel | Should -Be 'ADRES-VAN-PC-02'
    }

    It 'probeert een tweede keer (na een korte pauze) als het openen van de sessie de eerste keer mislukt, en slaagt dan alsnog' {
        # REGRESSIETEST voor punt 2: bij PARALLEL werken (bv. een baseline nemen voor meerdere
        # pc's tegelijk) bleek het openen van een sessie soms sporadisch mislukken/uitlopen
        # terwijl dezelfde pc vlak ervoor en erna gewoon OK gaf. Mock Start-Sleep weg (geen
        # echte pauze nodig in een test) en laat New-PSSession precies ÉÉN keer mislukken.
        Mock -ModuleName Spoor -CommandName Start-Sleep
        $script:poging = 0
        Mock -ModuleName Spoor -CommandName New-PSSession -MockWith {
            $script:poging++
            if ($script:poging -eq 1) {
                throw [System.Management.Automation.ErrorRecord]::new([System.Exception]::new('voorbijgaande hik'), 'WinRMOperationTimeout,PSSessionOpenFailed', 'OpenError', $null)
            }
            [PSCustomObject]@{ Doel = "$ComputerName" }
        }

        $resultaat = Invoke-Sessie
        $resultaat.Doel | Should -Be '192.168.1.21'
        $script:poging | Should -Be 2 -Because 'de eerste poging mislukte, de tweede moet het alsnog proberen'
        Should -Invoke -ModuleName Spoor -CommandName Start-Sleep -Times 1 -Exactly -ParameterFilter { $Seconds -eq 2 }
    }

    It 'geeft de vertaalde fout als OOK de tweede poging mislukt' {
        Mock -ModuleName Spoor -CommandName Start-Sleep
        Mock -ModuleName Spoor -CommandName New-PSSession -MockWith {
            throw [System.Management.Automation.ErrorRecord]::new([System.Exception]::new('x'), 'AccessDenied,PSSessionOpenFailed', 'OpenError', $null)
        }
        $uitvoer = @(Invoke-Sessie 2>&1)
        $uitvoer[0] | Should -BeOfType ([System.Management.Automation.ErrorRecord])
        $uitvoer[0].Exception.Message | Should -Match 'Toegang geweigerd'
        Should -Invoke -ModuleName Spoor -CommandName New-PSSession -Times 2 -Exactly
    }

    It 'schrijft het .NET-type EN de melding van de onderliggende uitzondering naar het logbestand, op een niveau dat de standaarddrempel (Info) haalt' {
        # REGRESSIETEST voor punt 2: deze technische details gingen voorheen via -Level Verbose
        # naar Write-SpoorLog, wat de standaard-bestandsdrempel (Info) niet haalt - ze kwamen dus
        # NOOIT in het logbestand terecht, enkel de VERTAALDE melding. "De melding staat enkel in
        # de GUI" uit de bugmelding verwijst naar precies dit verschil.
        Mock -ModuleName Spoor -CommandName Start-Sleep
        Mock -ModuleName Spoor -CommandName New-PSSession -MockWith {
            throw [System.Management.Automation.ErrorRecord]::new([System.TimeoutException]::new('de verbinding verliep'), 'WinRMOperationTimeout,PSSessionOpenFailed', 'OpenError', $null)
        }
        @(Invoke-Sessie 2>&1) | Out-Null
        Should -Invoke -ModuleName Spoor -CommandName Write-SpoorLog -ParameterFilter {
            $Level -eq 'Warning' -and $Message -match 'System\.TimeoutException' -and $Message -match 'de verbinding verliep'
        }
    }
}

Describe 'ConvertTo-SpoorWorkgroupConnectionError' {
    It 'vertaalt <Id> met tekst "<Tekst>" naar een melding over: <Verwacht>' -ForEach @(
        @{ Id = 'CannotConnect,PSSessionOpenFailed'; Tekst = 'x'; Verwacht = 'is niet bereikbaar.*firewallregel' }
        @{ Id = 'ComputerNotFound,PSSessionOpenFailed'; Tekst = 'x'; Verwacht = 'is niet bereikbaar.*firewallregel' }
        @{ Id = 'WinRMOperationTimeout,PSSessionOpenFailed'; Tekst = 'x'; Verwacht = 'is niet bereikbaar.*firewallregel' }
        @{ Id = '12002,PSSessionOpenFailed'; Tekst = 'x'; Verwacht = 'is niet bereikbaar.*firewallregel' }
        @{ Id = '12175,PSSessionOpenFailed'; Tekst = 'x'; Verwacht = 'certificaat.*Register-SpoorClient' }
        @{ Id = '12038,PSSessionOpenFailed'; Tekst = 'x'; Verwacht = 'certificaat.*Register-SpoorClient' }
        @{ Id = 'AccessDenied,PSSessionOpenFailed'; Tekst = 'x'; Verwacht = 'Toegang geweigerd.*-ResetPassword' }
        @{ Id = 'LogonFailure,PSSessionOpenFailed'; Tekst = 'x'; Verwacht = 'Toegang geweigerd.*-ResetPassword' }
        @{ Id = 'Iets'; Tekst = 'Access is denied.'; Verwacht = 'Toegang geweigerd.*-ResetPassword' }
        @{ Id = 'Iets'; Tekst = 'The SSL certificate is signed by an unknown certificate authority.'; Verwacht = 'certificaat.*Register-SpoorClient' }
        @{ Id = 'Iets'; Tekst = 'The operation has timed out.'; Verwacht = 'is niet bereikbaar.*firewallregel' }
        @{ Id = 'Iets'; Tekst = 'iets heel anders'; Verwacht = 'mislukt \(Iets\): iets heel anders' }
    ) {
        $fout = [System.Management.Automation.ErrorRecord]::new([System.Exception]::new($Tekst), $Id, 'OpenError', $null)
        $melding = InModuleScope -ModuleName Spoor -Parameters @{ Fout = $fout } { param($Fout) ConvertTo-SpoorWorkgroupConnectionError -ErrorRecord $Fout -ComputerName 'PC-01' }
        $melding | Should -Match 'PC-01'
        $melding | Should -Match $Verwacht
    }

    It 'herkent de numerieke foutcode <Code> van een echte remoting-fout' -ForEach @(
        @{ Code = -2144108526; Verwacht = 'is niet bereikbaar' }
        @{ Code = 5; Verwacht = 'Toegang geweigerd' }
        @{ Code = -2147012721; Verwacht = 'Het certificaat' } # 0x80072F8F: 12175 verpakt als HRESULT
    ) {
        $uitzondering = [System.Management.Automation.Remoting.PSRemotingTransportException]::new('x')
        $uitzondering.ErrorCode = $Code
        $fout = [System.Management.Automation.ErrorRecord]::new($uitzondering, 'PSSessionOpenFailed', 'OpenError', $null)
        InModuleScope -ModuleName Spoor -Parameters @{ Fout = $fout } { param($Fout) ConvertTo-SpoorWorkgroupConnectionError -ErrorRecord $Fout -ComputerName 'PC-01' } |
            Should -Match $Verwacht
    }
}
