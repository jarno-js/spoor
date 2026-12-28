BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '..\..\Helpers\SpoorTestHelpers.ps1')
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\..\src\Spoor\Spoor.psm1') -Force

    # Herkenbaar wachtwoord, zodat we het overal in logs en uitvoer kunnen zoeken
    $global:SpoorTestWachtwoord = 'GEHEIM-Testwachtwoord-4f9c'

    function Invoke-Registratie {
        param([hashtable]$Extra = @{})
        $parameters = @{ Config = $script:Config; RegistrationPath = $script:Registraties; Confirm = $false } + $Extra
        InModuleScope -ModuleName Spoor -Parameters @{ P = $parameters; Log = $script:LogBestand } {
            param($P, $Log)
            $script:SpoorLogState.Path = $Log
            $script:SpoorLogState.Level = 'Debug'
            Register-SpoorWorkgroupClient @P
        }
    }
}

AfterAll {
    Remove-Variable -Name SpoorTestWachtwoord, SpoorTestVolgorde -Scope Global -ErrorAction SilentlyContinue
    Remove-SpoorTestStub
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Register-SpoorWorkgroupClient' {
    BeforeEach {
        $basis = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString())
        $script:Registraties = Join-Path -Path $basis -ChildPath 'Registrations'
        $script:Uitvoer = Join-Path -Path $basis -ChildPath 'Output'
        $script:LogBestand = Join-Path -Path $basis -ChildPath 'test.log'
        New-Item -ItemType Directory -Path $script:Registraties -Force | Out-Null
        $script:Config = New-SpoorTestConfig -OutputPath $script:Uitvoer
        $script:CredentialPad = Join-Path -Path $script:Registraties -ChildPath 'PC-01\credential.cms'
        $script:ClientPad = Join-Path -Path $script:Uitvoer -ChildPath 'Clients\PC-01.json'

        # Elke wijzigende stap schrijft hier haar naam in: zo controleren we de volgorde, en
        # ook dat er bij een weigering helemaal niets gewijzigd is.
        $global:SpoorTestVolgorde = [System.Collections.Generic.List[string]]::new()
        Mock -ModuleName Spoor -CommandName Test-SpoorAdministrator -MockWith { $true }
        # Standaardmock (zonder filter): de functie roept Test-Path ook aan op ECHTE paden
        # (bv. $RegistrationPath, credential.cms). Zonder dit vangnet gooit Pester 6 daar een
        # fout op in plaats van, zoals Pester 5, door te vallen naar de echte cmdlet.
        # Test-Path zelf (ook module-gekwalificeerd) vanuit de mock aanroepen geeft "call depth
        # overflow"; daarom VOOR het mocken al een CommandInfo van de echte cmdlet vastleggen.
        $script:EchteTestPath = Get-Command -Name Test-Path -CommandType Cmdlet
        Mock -ModuleName Spoor -CommandName Test-Path -MockWith {
            # Get-Variable in plaats van rechtstreeks $PathType lezen: anders onder
            # Set-StrictMode een fout als die parameter niet meegegeven is.
            $pathTypeWaarde = Get-Variable -Name PathType -ErrorAction SilentlyContinue -ValueOnly
            if ($pathTypeWaarde) {
                & $script:EchteTestPath -LiteralPath $LiteralPath -PathType $pathTypeWaarde
            } else {
                & $script:EchteTestPath -LiteralPath $LiteralPath
            }
        }
        Mock -ModuleName Spoor -CommandName Test-Path -MockWith { $false } -ParameterFilter { "$LiteralPath" -like 'Cert:*' }
        Mock -ModuleName Spoor -CommandName Import-Certificate -MockWith { $global:SpoorTestVolgorde.Add('Certificaat') }
        # Geen enkele verwijdering is echt: certificaatstore en USB-stick worden enkel genoteerd
        Mock -ModuleName Spoor -CommandName Remove-Item -MockWith {
            if ("$LiteralPath" -like 'Cert:*') { $global:SpoorTestVolgorde.Add('CertificaatWeg') } else { $global:SpoorTestVolgorde.Add('Opruimen') }
        }
        Mock -ModuleName Spoor -CommandName Unprotect-CmsMessage -MockWith {
            $global:SpoorTestVolgorde.Add('Ontsleutelen')
            $pc = Split-Path -Path (Split-Path -Path "$LiteralPath" -Parent) -Leaf
            @{ UserName = "$pc\spoor-admin"; Password = $global:SpoorTestWachtwoord } | ConvertTo-Json -Compress
        }
        Mock -ModuleName Spoor -CommandName Test-SpoorWorkgroupSecret -MockWith { $false }
        Mock -ModuleName Spoor -CommandName Set-Secret -MockWith { $global:SpoorTestVolgorde.Add('Kluis') }
    }

    It 'registreert een pc, met alle stappen in de juiste volgorde' {
        $certificaat = New-SpoorTestCertificate
        New-SpoorTestRegistration -Path $script:Registraties -Certificaat $certificaat

        $resultaat = @(Invoke-Registratie)

        $resultaat.Count | Should -Be 1
        $resultaat[0].ComputerName | Should -Be 'PC-01'
        $resultaat[0].Status | Should -Be 'Geregistreerd'
        $global:SpoorTestVolgorde -join ',' | Should -Be 'Certificaat,Ontsleutelen,Kluis,Opruimen'

        Should -Invoke -ModuleName Spoor -CommandName Import-Certificate -Times 1 -Exactly -ParameterFilter { $CertStoreLocation -eq 'Cert:\LocalMachine\Root' }
        Should -Invoke -ModuleName Spoor -CommandName Remove-Item -Times 1 -Exactly -ParameterFilter { "$LiteralPath" -eq $script:CredentialPad -or "$LiteralPath" -like '*PC-01\credential.cms' }
        Should -Invoke -ModuleName Spoor -CommandName Set-Secret -Times 1 -Exactly -ParameterFilter {
            $Name -eq 'Spoor-PC-01' -and $Vault -eq 'Spoor' -and $Secret -is [pscredential] -and
            $Secret.UserName -eq 'PC-01\spoor-admin' -and $Secret.GetNetworkCredential().Password -eq $global:SpoorTestWachtwoord
        }

        $json = Get-Content -Path $script:ClientPad -Raw | ConvertFrom-Json
        $json.ComputerName | Should -Be 'PC-01'
        $json.IPv4Addresses | Should -Be '192.168.1.21'
        $json.Edition | Should -Be 'Pro'
        $json.Thumbprint | Should -Be $certificaat.Thumbprint
        $json.Port | Should -Be 5986
        $json.CertificateNotAfter | Should -Not -BeNullOrEmpty
        $json.RegisteredOn | Should -Not -BeNullOrEmpty
    }

    It 'zet het wachtwoord nooit in het logbestand, de uitvoer of het registratiebestand' {
        New-SpoorTestRegistration -Path $script:Registraties

        $alles = & {
            $InformationPreference = 'Continue'; $VerbosePreference = 'Continue'; $DebugPreference = 'Continue'
            Invoke-Registratie *>&1
        }

        ($alles | ForEach-Object { "$_" } | Out-String) | Should -Not -Match $global:SpoorTestWachtwoord
        ($alles | Format-List -Property * | Out-String) | Should -Not -Match $global:SpoorTestWachtwoord
        $log = Get-Content -Path $script:LogBestand -Raw
        $log | Should -Match 'is geregistreerd'
        $log | Should -Not -Match $global:SpoorTestWachtwoord
        Get-Content -Path $script:ClientPad -Raw | Should -Not -Match $global:SpoorTestWachtwoord
    }

    It 'lekt het wachtwoord ook niet als de ontsleutelde inhoud ongeldige JSON is' {
        New-SpoorTestRegistration -Path $script:Registraties
        Mock -ModuleName Spoor -CommandName Unprotect-CmsMessage -MockWith { "$($global:SpoorTestWachtwoord) {kapot" }

        $tekst = Invoke-Registratie *>&1 | ForEach-Object { "$_" } | Out-String

        $tekst | Should -Match 'niet de verwachte inhoud'
        $tekst | Should -Not -Match $global:SpoorTestWachtwoord
        Get-Content -Path $script:LogBestand -Raw | Should -Not -Match $global:SpoorTestWachtwoord
    }

    It 'slaat een pc met een mislukte stap over en noemt die stap' {
        New-SpoorTestRegistration -Path $script:Registraties -MislukteStap 'WinRM-certificaat aanmaken/hergebruiken'
        $resultaat = Invoke-Registratie 3>$null
        $resultaat.Status | Should -Be 'Overgeslagen'
        $resultaat.Message | Should -Match 'WinRM-certificaat aanmaken/hergebruiken'
        $resultaat.Message | Should -Match 'Initialize-SpoorClient'
        $global:SpoorTestVolgorde.Count | Should -Be 0
    }

    It 'slaat een pc over die niet in de configuratie staat' {
        New-SpoorTestRegistration -Path $script:Registraties -ComputerName 'VREEMD'
        $resultaat = Invoke-Registratie 3>$null
        $resultaat.Status | Should -Be 'Overgeslagen'
        $resultaat.Message | Should -Match 'configuratie'
        $global:SpoorTestVolgorde.Count | Should -Be 0
    }

    It 'meldt een ontbrekend verplicht veld in client-info.json' {
        New-SpoorTestRegistration -Path $script:Registraties -ZonderVeld 'Port'
        $resultaat = Invoke-Registratie 2>$null
        $resultaat.Status | Should -Be 'Fout'
        $resultaat.Message | Should -Match 'Ontbrekende velden: Port'
    }

    It 'weigert een certificaat met een afwijkende thumbprint' {
        New-SpoorTestRegistration -Path $script:Registraties -Thumbprint ('B' * 40)
        $resultaat = Invoke-Registratie 2>$null
        $resultaat.Status | Should -Be 'Fout'
        $resultaat.Message | Should -Match 'geknoeid'
        $global:SpoorTestVolgorde.Count | Should -Be 0
    }

    It 'weigert een certificaat dat <Reden>' -ForEach @(
        @{ Reden = 'vervallen is'; Parameters = @{ NotAfter = (Get-Date).AddDays(-1) }; Melding = 'vervallen' }
        @{ Reden = 'van een andere pc is'; Parameters = @{ Subject = 'CN=PC-99' }; Melding = 'CN=PC-99' }
        @{ Reden = 'andere certificaten kan uitgeven'; Parameters = @{ IsUitgever = $true }; Melding = 'meer dienen' }
        @{ Reden = 'ook code mag ondertekenen'; Parameters = @{ Doeleinden = @('1.3.6.1.5.5.7.3.1', '1.3.6.1.5.5.7.3.3') }; Melding = 'meer dienen' }
    ) {
        New-SpoorTestRegistration -Path $script:Registraties -Certificaat (New-SpoorTestCertificate @Parameters)
        $resultaat = Invoke-Registratie 2>$null
        $resultaat.Status | Should -Be 'Fout'
        $resultaat.Message | Should -Match $Melding
        $global:SpoorTestVolgorde.Count | Should -Be 0
    }

    It 'importeert een certificaat dat al vertrouwd wordt niet opnieuw' {
        New-SpoorTestRegistration -Path $script:Registraties
        Mock -ModuleName Spoor -CommandName Test-Path -MockWith { $true } -ParameterFilter { "$LiteralPath" -like 'Cert:*' }
        (Invoke-Registratie).Status | Should -Be 'Geregistreerd'
        Should -Invoke -ModuleName Spoor -CommandName Import-Certificate -Times 0
    }

    It 'behoudt de credential in de kluis als credential.cms ontbreekt maar de pc al gekend is' {
        New-SpoorTestRegistration -Path $script:Registraties -ZonderCredential
        Mock -ModuleName Spoor -CommandName Test-SpoorWorkgroupSecret -MockWith { $true }
        $resultaat = Invoke-Registratie
        $resultaat.Status | Should -Be 'Geregistreerd'
        $resultaat.Message | Should -Match 'bestaande credential'
        Should -Invoke -ModuleName Spoor -CommandName Set-Secret -Times 0
    }

    It 'geeft een fout voor er iets wijzigt als credential.cms ontbreekt en de pc niet gekend is' {
        New-SpoorTestRegistration -Path $script:Registraties -ZonderCredential
        $resultaat = Invoke-Registratie 2>$null
        $resultaat.Status | Should -Be 'Fout'
        $resultaat.Message | Should -Match '-ResetPassword'
        $global:SpoorTestVolgorde.Count | Should -Be 0
    }

    It 'laat credential.cms staan met -KeepCredentialFile' {
        New-SpoorTestRegistration -Path $script:Registraties
        (Invoke-Registratie -Extra @{ KeepCredentialFile = $true }).Status | Should -Be 'Geregistreerd'
        $global:SpoorTestVolgorde | Should -Not -Contain 'Opruimen'
    }

    It 'registreert de tweede pc ook als de eerste faalt' {
        New-SpoorTestRegistration -Path $script:Registraties -ComputerName 'PC-01' -Thumbprint ('B' * 40)
        New-SpoorTestRegistration -Path $script:Registraties -ComputerName 'PC-02'
        $resultaten = @(Invoke-Registratie 2>$null)
        $resultaten.Count | Should -Be 2
        ($resultaten | Where-Object ComputerName -EQ 'PC-01').Status | Should -Be 'Fout'
        ($resultaten | Where-Object ComputerName -EQ 'PC-02').Status | Should -Be 'Geregistreerd'
    }

    It 'registreert met -ComputerName enkel die pc' {
        New-SpoorTestRegistration -Path $script:Registraties -ComputerName 'PC-01'
        New-SpoorTestRegistration -Path $script:Registraties -ComputerName 'PC-02'
        $resultaten = @(Invoke-Registratie -Extra @{ ComputerName = 'PC-02' })
        $resultaten.ComputerName | Should -Be 'PC-02'
    }

    It 'trekt het vertrouwen in het nieuwe certificaat weer in als een latere stap faalt' {
        New-SpoorTestRegistration -Path $script:Registraties
        Mock -ModuleName Spoor -CommandName Set-Secret -MockWith { throw 'kluis vergrendeld' }
        (Invoke-Registratie 2>$null).Status | Should -Be 'Fout'
        # credential.cms blijft staan ('Opruimen' ontbreekt), zodat je het opnieuw kan proberen
        $global:SpoorTestVolgorde -join ',' | Should -Be 'Certificaat,Ontsleutelen,CertificaatWeg'
    }

    It 'weigert een credential die bij een andere pc hoort' {
        New-SpoorTestRegistration -Path $script:Registraties
        Mock -ModuleName Spoor -CommandName Unprotect-CmsMessage -MockWith { '{"UserName":"PC-99\\spoor-admin","Password":"x"}' }
        (Invoke-Registratie 2>$null).Message | Should -Match 'hoort niet bij PC-01'
        Should -Invoke -ModuleName Spoor -CommandName Set-Secret -Times 0
    }

    It 'geeft vooraf een duidelijke fout zonder adminrechten' {
        New-SpoorTestRegistration -Path $script:Registraties
        Mock -ModuleName Spoor -CommandName Test-SpoorAdministrator -MockWith { $false }
        { Invoke-Registratie } | Should -Throw -ExpectedMessage '*adminrechten*'
        $global:SpoorTestVolgorde.Count | Should -Be 0
    }

    It 'wijzigt niets met -WhatIf' {
        New-SpoorTestRegistration -Path $script:Registraties
        (Invoke-Registratie -Extra @{ WhatIf = $true }).Status | Should -Be 'Overgeslagen'
        $global:SpoorTestVolgorde.Count | Should -Be 0
        Test-Path -Path $script:ClientPad | Should -Be $false
    }
}
