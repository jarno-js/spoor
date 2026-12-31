BeforeAll {
    # Dit bestand draait standalone op de doel-pc (geen Spoor-module), dus wordt het
    # hier ook gewoon dot-gesourced in plaats van via Import-Module.
    $script:FunctiesPad = Join-Path -Path $PSScriptRoot -ChildPath '..\..\..\..\src\Spoor\Environments\Workgroup\Client\SpoorClient.Functions.ps1'
    . $script:FunctiesPad

    # Cmdlets die hier niet bestaan (bv. op een niet-Windows testagent) krijgen een lege
    # stub, zodat Pester ze hieronder kan mocken zonder "command not found"-fouten. Op
    # deze pc bestaan ze wel degelijk (Windows), maar GEEN ENKELE test hieronder mag ze
    # echt aanroepen: alles wat het systeem zou kunnen wijzigen, wordt gemockt.
    $script:TeMockenCmdlets = @(
        'New-LocalUser', 'Set-LocalUser', 'Get-LocalUser', 'Get-LocalGroup', 'Get-LocalGroupMember',
        'Add-LocalGroupMember', 'Remove-LocalUser',
        'New-NetFirewallRule', 'Get-NetFirewallRule', 'Remove-NetFirewallRule', 'Disable-NetFirewallRule',
        'New-SelfSignedCertificate', 'Export-Certificate', 'Protect-CmsMessage',
        'Enable-PSRemoting', 'Get-NetIPAddress'
    )
    foreach ($cmdletNaam in $script:TeMockenCmdlets) {
        if (-not (Get-Command -Name $cmdletNaam -ErrorAction SilentlyContinue)) {
            New-Item -Path "function:script:$cmdletNaam" -Value { } -Force | Out-Null
        }
    }

    function New-TestCertificaat {
        <#
        .SYNOPSIS
            Bouwt een volledig in-memory X509Certificate2 op, zonder enige certificaatopslag
            (Cert:\CurrentUser\My of Cert:\LocalMachine\My) aan te raken.

        .PARAMETER IPAddresses
            Optioneel: zet een ECHTE Subject Alternative Name (IP Address-items) op het
            certificaat, zodat tests tegen de ECHTE .Extensions/.Format()-uitlezing in
            New-SpoorClientCertificate kunnen draaien in plaats van tegen een nagemaakt veld.
        #>
        param([string]$Subject = 'CN=SpoorTest', [string[]]$DnsNames = @(), [string[]]$IPAddresses = @())

        $rsa = [System.Security.Cryptography.RSA]::Create(2048)
        $aanvraag = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new(
            $Subject, $rsa, [System.Security.Cryptography.HashAlgorithmName]::SHA256, [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
        if ($DnsNames.Count -gt 0 -or $IPAddresses.Count -gt 0) {
            $sanBuilder = [System.Security.Cryptography.X509Certificates.SubjectAlternativeNameBuilder]::new()
            foreach ($naam in $DnsNames) {
                $sanBuilder.AddDnsName($naam)
            }
            foreach ($adres in $IPAddresses) {
                $sanBuilder.AddIpAddress([System.Net.IPAddress]::Parse($adres))
            }
            $aanvraag.CertificateExtensions.Add($sanBuilder.Build())
        }
        return $aanvraag.CreateSelfSigned([datetimeoffset]::UtcNow.AddDays(-1), [datetimeoffset]::UtcNow.AddYears(1))
    }
}

Describe 'New-SpoorClientPassword' {
    It 'genereert een wachtwoord van 24 tekens' {
        (New-SpoorClientPassword).Length | Should -Be 24
    }

    It 'bevat minstens één hoofdletter, kleine letter, cijfer en speciaal teken' {
        $wachtwoord = New-SpoorClientPassword
        $wachtwoord | Should -Match '[A-Z]'
        $wachtwoord | Should -Match '[a-z]'
        $wachtwoord | Should -Match '[0-9]'
        $wachtwoord | Should -Match '[^A-Za-z0-9]'
    }

    It 'geeft bij twee aanroepen een verschillend wachtwoord terug' {
        $eerste = New-SpoorClientPassword
        $tweede = New-SpoorClientPassword
        $eerste | Should -Not -Be $tweede
    }
}

Describe 'Set-SpoorClientAccount' {
    It 'maakt een nieuw account aan en voegt het toe aan Administrators via de SID, niet via de naam' {
        Mock -CommandName Get-LocalUser -MockWith { $null }
        Mock -CommandName New-LocalUser
        Mock -CommandName Get-LocalGroup -MockWith { [PSCustomObject]@{ Name = 'Administrators'; SID = 'S-1-5-32-544' } }
        Mock -CommandName Get-LocalGroupMember -MockWith { throw 'geen lid' }
        Mock -CommandName Add-LocalGroupMember

        $securePassword = ConvertTo-SecureString -String 'Test-Wachtwoord-123!' -AsPlainText -Force
        Set-SpoorClientAccount -Password $securePassword -Confirm:$false | Out-Null

        Should -Invoke -CommandName New-LocalUser -Times 1 -Exactly -ParameterFilter { $Name -eq 'spoor-admin' }
        Should -Invoke -CommandName Get-LocalGroup -Times 1 -Exactly -ParameterFilter { $SID -eq 'S-1-5-32-544' }
        Should -Invoke -CommandName Add-LocalGroupMember -Times 1 -Exactly -ParameterFilter {
            ($Member | ForEach-Object { $_.Name }) -contains 'spoor-admin'
        }
    }

    It 'wijzigt het wachtwoord niet als het account al bestaat en -ResetPassword niet is opgegeven' {
        Mock -CommandName Get-LocalUser -MockWith { [PSCustomObject]@{ Name = 'spoor-admin' } }
        Mock -CommandName New-LocalUser
        Mock -CommandName Set-LocalUser
        Mock -CommandName Get-LocalGroup -MockWith { [PSCustomObject]@{ Name = 'Administrators'; SID = 'S-1-5-32-544' } }
        Mock -CommandName Get-LocalGroupMember -MockWith { [PSCustomObject]@{ Name = 'spoor-admin' } }
        Mock -CommandName Add-LocalGroupMember

        $resultaat = Set-SpoorClientAccount -Password $null -Confirm:$false -WarningAction SilentlyContinue

        Should -Invoke -CommandName New-LocalUser -Times 0
        Should -Invoke -CommandName Set-LocalUser -Times 0
        $resultaat.WachtwoordGewijzigd | Should -Be $false
    }

    It 'reset het wachtwoord van een bestaand account wanneer -ResetPassword is opgegeven' {
        Mock -CommandName Get-LocalUser -MockWith { [PSCustomObject]@{ Name = 'spoor-admin' } }
        Mock -CommandName Set-LocalUser
        Mock -CommandName Get-LocalGroup -MockWith { [PSCustomObject]@{ Name = 'Administrators'; SID = 'S-1-5-32-544' } }
        Mock -CommandName Get-LocalGroupMember -MockWith { [PSCustomObject]@{ Name = 'spoor-admin' } }
        Mock -CommandName Add-LocalGroupMember

        $securePassword = ConvertTo-SecureString -String 'Nieuw-Wachtwoord-456!' -AsPlainText -Force
        $resultaat = Set-SpoorClientAccount -Password $securePassword -ResetPassword -Confirm:$false

        Should -Invoke -CommandName Set-LocalUser -Times 1 -Exactly
        $resultaat.WachtwoordGewijzigd | Should -Be $true
    }
}

Describe 'Set-SpoorClientTokenPolicy' {
    BeforeEach {
        # Enkel registeroproepen naar de Spoor/policy-sleutels worden gemockt; andere
        # Test-Path/New-Item-aanroepen (bv. op TestDrive) blijven gewoon echt werken.
        Mock -CommandName Test-Path -ParameterFilter { $Path -like 'HKLM:*' } -MockWith { $false }
        Mock -CommandName New-Item -ParameterFilter { $Path -like 'HKLM:*' }
        Mock -CommandName New-ItemProperty -ParameterFilter { $Path -like 'HKLM:*' }
    }

    It 'bewaart de oorspronkelijke waarde als de sleutel al bestond' {
        Mock -CommandName Get-ItemProperty -ParameterFilter { $Name -eq 'LocalAccountTokenFilterPolicy' } -MockWith {
            [PSCustomObject]@{ LocalAccountTokenFilterPolicy = 0 }
        }
        Mock -CommandName Get-ItemProperty -ParameterFilter { $Name -eq 'PreviousLocalAccountTokenFilterPolicy' } -MockWith { $null }

        Set-SpoorClientTokenPolicy -Confirm:$false

        Should -Invoke -CommandName New-ItemProperty -Times 1 -Exactly -ParameterFilter {
            $Name -eq 'PreviousLocalAccountTokenFilterPolicy' -and $Value -eq '0'
        }
        Should -Invoke -CommandName New-ItemProperty -Times 1 -Exactly -ParameterFilter {
            $Name -eq 'LocalAccountTokenFilterPolicy' -and $Value -eq 1
        }
    }

    It "bewaart 'BestondNiet' als de sleutel nog niet bestond" {
        Mock -CommandName Get-ItemProperty -ParameterFilter { $Name -eq 'LocalAccountTokenFilterPolicy' } -MockWith { $null }
        Mock -CommandName Get-ItemProperty -ParameterFilter { $Name -eq 'PreviousLocalAccountTokenFilterPolicy' } -MockWith { $null }

        Set-SpoorClientTokenPolicy -Confirm:$false

        Should -Invoke -CommandName New-ItemProperty -Times 1 -Exactly -ParameterFilter {
            $Name -eq 'PreviousLocalAccountTokenFilterPolicy' -and $Value -eq 'BestondNiet'
        }
    }

    It 'bewaart niets opnieuw als er al een bewaarde waarde is (tweede uitvoering, idempotent)' {
        Mock -CommandName Get-ItemProperty -ParameterFilter { $Name -eq 'LocalAccountTokenFilterPolicy' } -MockWith {
            [PSCustomObject]@{ LocalAccountTokenFilterPolicy = 1 }
        }
        Mock -CommandName Get-ItemProperty -ParameterFilter { $Name -eq 'PreviousLocalAccountTokenFilterPolicy' } -MockWith {
            [PSCustomObject]@{ PreviousLocalAccountTokenFilterPolicy = 'BestondNiet' }
        }

        Set-SpoorClientTokenPolicy -Confirm:$false

        Should -Invoke -CommandName New-ItemProperty -Times 0 -ParameterFilter { $Name -eq 'PreviousLocalAccountTokenFilterPolicy' }
    }
}

Describe 'Set-SpoorClientFirewall' {
    It 'maakt de firewallregel met het juiste RemoteAddress en poort 5986' {
        Mock -CommandName Get-NetFirewallRule -MockWith { @() }
        Mock -CommandName New-NetFirewallRule

        Set-SpoorClientFirewall -ManagementHostIP '192.168.1.10' -Confirm:$false

        Should -Invoke -CommandName New-NetFirewallRule -Times 1 -Exactly -ParameterFilter {
            $RemoteAddress -eq '192.168.1.10' -and $LocalPort -eq 5986 -and $Group -eq 'Spoor'
        }
    }

    It 'verwijdert een bestaande Spoor-firewallregel voor er een nieuwe gemaakt wordt' {
        Mock -CommandName Get-NetFirewallRule -MockWith { [PSCustomObject]@{ Name = 'Spoor-WinRM-HTTPS-In' } }
        Mock -CommandName Remove-NetFirewallRule
        Mock -CommandName New-NetFirewallRule

        Set-SpoorClientFirewall -ManagementHostIP '192.168.1.10' -Confirm:$false

        Should -Invoke -CommandName Remove-NetFirewallRule -Times 1 -Exactly
    }
}

Describe 'Test-SpoorAddressInSubnet' {
    It 'herkent een adres binnen het subnet' {
        Test-SpoorAddressInSubnet -Address '192.168.56.21' -Subnet '192.168.56.0/24' | Should -Be $true
    }

    It 'herkent een adres buiten het subnet' {
        Test-SpoorAddressInSubnet -Address '10.0.2.15' -Subnet '192.168.56.0/24' | Should -Be $false
    }

    It 'gebruikt de echte prefixlengte (geen vaste /24-aanname)' {
        Test-SpoorAddressInSubnet -Address '192.168.56.21' -Subnet '192.168.56.0/28' | Should -Be $false
        Test-SpoorAddressInSubnet -Address '192.168.56.5' -Subnet '192.168.56.0/28' | Should -Be $true
    }

    It 'weigert een ongeldig subnet met een duidelijke fout' {
        { Test-SpoorAddressInSubnet -Address '192.168.56.21' -Subnet 'niet-een-subnet' } | Should -Throw -ExpectedMessage '*geldig subnet*'
    }
}

Describe 'Get-SpoorClientIPv4Address' {
    It 'geeft alle adressen terug zonder -ManagementSubnet' {
        Mock -CommandName Get-NetIPAddress -MockWith {
            @(
                [PSCustomObject]@{ IPAddress = '10.0.2.15' }
                [PSCustomObject]@{ IPAddress = '192.168.56.21' }
            )
        }
        Get-SpoorClientIPv4Address | Should -Be @('10.0.2.15', '192.168.56.21')
    }

    It 'beperkt het resultaat tot -ManagementSubnet, bv. voor een demo-beheernetwerk' {
        Mock -CommandName Get-NetIPAddress -MockWith {
            @(
                [PSCustomObject]@{ IPAddress = '10.0.2.15' }
                [PSCustomObject]@{ IPAddress = '192.168.56.21' }
            )
        }
        Get-SpoorClientIPv4Address -ManagementSubnet '192.168.56.0/24' | Should -Be @('192.168.56.21')
    }
}

Describe 'New-SpoorClientCertificate' {
    It 'hergebruikt een geldig bestaand certificaat met de juiste Subject en het huidige IP-adres in de SAN' {
        $computerNaam = $env:COMPUTERNAME
        $bestaandCertificaat = New-TestCertificaat -Subject "CN=$computerNaam" -DnsNames @($computerNaam) -IPAddresses @('192.168.1.50')
        $bestaandCertificaat.FriendlyName = 'Spoor WinRM'
        $bestaandCertificaat | Add-Member -MemberType NoteProperty -Name NotAfter -Value (Get-Date).AddYears(1) -Force
        Mock -CommandName Get-ChildItem -ParameterFilter { $Path -eq 'Cert:\LocalMachine\My' } -MockWith { $bestaandCertificaat }
        Mock -CommandName Get-SpoorClientIPv4Address -MockWith { @('192.168.1.50') }
        Mock -CommandName New-SelfSignedCertificate

        $resultaat = New-SpoorClientCertificate -Confirm:$false

        $resultaat | Should -Be $bestaandCertificaat
        Should -Invoke -CommandName New-SelfSignedCertificate -Times 0
    }

    It 'hergebruikt een bestaand certificaat NIET als het huidige IP-adres (na een IP-wijziging) niet in de SAN staat' {
        # Zie BUG: na een IP-wijziging (bv. host-only-kaart erbij, of een andere DHCP-lease)
        # bevat de SAN van het oude certificaat nog het VORIGE adres (hier 10.0.2.15); de
        # beheer-pc verbindt nu op 192.168.56.10, en dat adres staat er niet in. Het
        # certificaat moet dan NIET hergebruikt worden, ook al is het verder nog geldig en
        # heeft het de juiste Subject/DNS-naam.
        $computerNaam = $env:COMPUTERNAME
        $verouderdCertificaat = New-TestCertificaat -Subject "CN=$computerNaam" -DnsNames @($computerNaam) -IPAddresses @('10.0.2.15')
        $verouderdCertificaat.FriendlyName = 'Spoor WinRM'
        $verouderdCertificaat | Add-Member -MemberType NoteProperty -Name NotAfter -Value (Get-Date).AddYears(1) -Force
        $nieuwCertificaat = New-TestCertificaat -Subject "CN=$computerNaam" -DnsNames @($computerNaam) -IPAddresses @('192.168.56.10')
        Mock -CommandName Get-ChildItem -ParameterFilter { $Path -eq 'Cert:\LocalMachine\My' } -MockWith { $verouderdCertificaat }
        Mock -CommandName Get-SpoorClientIPv4Address -MockWith { @('192.168.56.10') }
        Mock -CommandName New-SelfSignedCertificate -MockWith { $nieuwCertificaat }

        $resultaat = New-SpoorClientCertificate -Confirm:$false

        Should -Invoke -CommandName New-SelfSignedCertificate -Times 1 -Exactly -ParameterFilter {
            ($TextExtension -join '') -like '*IPAddress=192.168.56.10*'
        }
        # Het resultaat (en dus de thumbprint die Set-SpoorClientWinRM straks krijgt, zie
        # Initialize-SpoorClient.ps1) is het NIEUWE certificaat, niet het verouderde.
        $resultaat.Thumbprint | Should -Be $nieuwCertificaat.Thumbprint
        $resultaat.Thumbprint | Should -Not -Be $verouderdCertificaat.Thumbprint
    }

    It 'geeft -ManagementSubnet door, zodat enkel adressen uit dat subnet in de SAN komen' {
        Mock -CommandName Get-ChildItem -ParameterFilter { $Path -eq 'Cert:\LocalMachine\My' } -MockWith { @() }
        Mock -CommandName Get-NetIPAddress -MockWith {
            @(
                [PSCustomObject]@{ IPAddress = '10.0.2.15' }
                [PSCustomObject]@{ IPAddress = '192.168.56.21' }
            )
        }
        Mock -CommandName New-SelfSignedCertificate -MockWith { [System.Security.Cryptography.X509Certificates.X509Certificate2]::new() }

        New-SpoorClientCertificate -ManagementSubnet '192.168.56.0/24' -Confirm:$false | Out-Null

        Should -Invoke -CommandName New-SelfSignedCertificate -Times 1 -Exactly -ParameterFilter {
            ($TextExtension -join '') -like '*IPAddress=192.168.56.21*' -and
            ($TextExtension -join '') -notlike '*10.0.2.15*'
        }
    }

    It 'hergebruikt een oud certificaat ZONDER de juiste Subject niet' {
        $computerNaam = $env:COMPUTERNAME
        $certificaatZonderSubject = [PSCustomObject]@{
            FriendlyName = 'Spoor WinRM'
            NotAfter     = (Get-Date).AddYears(1)
            Subject      = ''
            DnsNameList  = [PSCustomObject]@{ Unicode = $computerNaam }
        }
        Mock -CommandName Get-ChildItem -ParameterFilter { $Path -eq 'Cert:\LocalMachine\My' } -MockWith { $certificaatZonderSubject }
        Mock -CommandName Get-SpoorClientIPv4Address -MockWith { @('192.168.1.50') }
        Mock -CommandName New-SelfSignedCertificate -MockWith { [System.Security.Cryptography.X509Certificates.X509Certificate2]::new() }

        New-SpoorClientCertificate -Confirm:$false | Out-Null

        Should -Invoke -CommandName New-SelfSignedCertificate -Times 1 -Exactly
    }

    It 'maakt een nieuw certificaat aan met de juiste Subject en de computernaam/IP-adressen in de Subject Alternative Name' {
        Mock -CommandName Get-ChildItem -ParameterFilter { $Path -eq 'Cert:\LocalMachine\My' } -MockWith { @() }
        Mock -CommandName Get-SpoorClientIPv4Address -MockWith { @('192.168.1.50') }
        Mock -CommandName New-SelfSignedCertificate -MockWith { [System.Security.Cryptography.X509Certificates.X509Certificate2]::new() }

        New-SpoorClientCertificate -Confirm:$false | Out-Null

        $computerNaam = $env:COMPUTERNAME
        Should -Invoke -CommandName New-SelfSignedCertificate -Times 1 -Exactly -ParameterFilter {
            $Type -eq 'SSLServerAuthentication' -and
            $Subject -eq "CN=$computerNaam" -and
            $FriendlyName -eq 'Spoor WinRM' -and
            ($TextExtension -join '') -like "*DNS=$computerNaam*" -and
            ($TextExtension -join '') -like '*IPAddress=192.168.1.50*'
        }
    }
}

Describe 'Set-SpoorClientWinRM' {
    BeforeEach {
        Mock -CommandName Enable-PSRemoting
        Mock -CommandName Get-ChildItem -ParameterFilter { $Path -eq 'WSMan:\localhost\Listener' } -MockWith { @() }
        Mock -CommandName New-Item -ParameterFilter { $Path -eq 'WSMan:\localhost\Listener' }
        Mock -CommandName Get-NetFirewallRule -ParameterFilter { $Name -eq 'WINRM-HTTP-In-TCP*' } -MockWith { @() }
    }

    It 'maakt de HTTPS-listener met -HostName gelijk aan de computernaam' {
        Set-SpoorClientWinRM -CertificateThumbprint 'ABC123' -Confirm:$false

        Should -Invoke -CommandName New-Item -Times 1 -Exactly -ParameterFilter {
            $Path -eq 'WSMan:\localhost\Listener' -and
            $Transport -eq 'HTTPS' -and
            $HostName -eq $env:COMPUTERNAME -and
            $CertificateThumbPrint -eq 'ABC123'
        }
    }
}

Describe 'Export-SpoorClientRegistration' {
    BeforeEach {
        $script:RegistratiesPad = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString())
        New-Item -ItemType Directory -Path $script:RegistratiesPad -Force | Out-Null
        $script:ManagementCerPad = Join-Path -Path $TestDrive -ChildPath 'management.cer'
        'placeholder' | Set-Content -Path $script:ManagementCerPad

        Mock -CommandName Export-Certificate
        Mock -CommandName Get-SpoorClientIPv4Address -MockWith { @('192.168.1.50') }
    }

    It 'versleutelt het wachtwoord met Protect-CmsMessage en zet het NOOIT onversleuteld in client-info.json' {
        $geheimWachtwoord = 'Dit-Is-Het-Geheime-Wachtwoord-987!'
        $securePassword = ConvertTo-SecureString -String $geheimWachtwoord -AsPlainText -Force
        $ontvangenProtectInvoer = $null
        Mock -CommandName Protect-CmsMessage -MockWith { $script:OntvangenProtectInvoer = $Content }

        $winrmCertificaat = New-TestCertificaat
        $stappen = @([PSCustomObject]@{ Naam = 'Test'; Status = 'OK'; Melding = '' })

        Export-SpoorClientRegistration -RegistrationsPath $script:RegistratiesPad -ManagementCertificatePath $script:ManagementCerPad `
            -WinRMCertificate $winrmCertificaat -Password $securePassword -Port 5986 -Prerequisite $null -Steps $stappen -Confirm:$false

        $doelMap = Join-Path -Path $script:RegistratiesPad -ChildPath $env:COMPUTERNAME
        $clientInfoPad = Join-Path -Path $doelMap -ChildPath 'client-info.json'
        Test-Path -Path $clientInfoPad | Should -Be $true

        $clientInfoTekst = Get-Content -Path $clientInfoPad -Raw
        $clientInfoTekst | Should -Not -Match ([regex]::Escape($geheimWachtwoord))

        # Protect-CmsMessage moet wél het wachtwoord ontvangen hebben: dat is net het
        # versleutelingskanaal (naar credential.cms), niet een lek.
        $script:OntvangenProtectInvoer | Should -Match ([regex]::Escape($geheimWachtwoord))

        $clientInfo = $clientInfoTekst | ConvertFrom-Json
        $versleutelStap = $clientInfo.Steps | Where-Object { $_.Naam -eq 'Credential versleutelen' }
        $versleutelStap.Status | Should -Be 'OK'
    }

    It 'gooit een terminating error met -ResetPassword erin als Protect-CmsMessage faalt, maar schrijft client-info.json toch' {
        $geheimWachtwoord = 'Dit-Mag-Nergens-Onversleuteld-Staan-321!'
        $securePassword = ConvertTo-SecureString -String $geheimWachtwoord -AsPlainText -Force
        Mock -CommandName Protect-CmsMessage -MockWith { throw 'management.cer is ongeldig' }

        $winrmCertificaat = New-TestCertificaat
        $stappen = @([PSCustomObject]@{ Naam = 'Test'; Status = 'OK'; Melding = '' })

        { Export-SpoorClientRegistration -RegistrationsPath $script:RegistratiesPad -ManagementCertificatePath $script:ManagementCerPad `
                -WinRMCertificate $winrmCertificaat -Password $securePassword -Port 5986 -Prerequisite $null -Steps $stappen -Confirm:$false -ErrorAction Stop } |
            Should -Throw -ExpectedMessage '*-ResetPassword*'

        $doelMap = Join-Path -Path $script:RegistratiesPad -ChildPath $env:COMPUTERNAME
        $clientInfoPad = Join-Path -Path $doelMap -ChildPath 'client-info.json'
        Test-Path -Path $clientInfoPad | Should -Be $true

        $clientInfoTekst = Get-Content -Path $clientInfoPad -Raw
        $clientInfoTekst | Should -Not -Match ([regex]::Escape($geheimWachtwoord))

        $clientInfo = Get-Content -Path $clientInfoPad -Raw | ConvertFrom-Json
        $versleutelStap = $clientInfo.Steps | Where-Object { $_.Naam -eq 'Credential versleutelen' }
        $versleutelStap.Status | Should -Be 'Fout'

        Test-Path -Path (Join-Path -Path $doelMap -ChildPath 'credential.cms') | Should -Be $false
    }

    It 'geeft -ManagementSubnet door aan Get-SpoorClientIPv4Address, voor de IPAddresses in client-info.json' {
        Mock -CommandName Get-SpoorClientIPv4Address -MockWith { @('192.168.56.21') } -ParameterFilter { $ManagementSubnet -eq '192.168.56.0/24' }

        $stappen = @([PSCustomObject]@{ Naam = 'Test'; Status = 'OK'; Melding = '' })
        Export-SpoorClientRegistration -RegistrationsPath $script:RegistratiesPad -ManagementCertificatePath $script:ManagementCerPad `
            -WinRMCertificate $null -Password $null -Port 5986 -Prerequisite $null -Steps $stappen -ManagementSubnet '192.168.56.0/24' -Confirm:$false

        $doelMap = Join-Path -Path $script:RegistratiesPad -ChildPath $env:COMPUTERNAME
        $clientInfo = Get-Content -Path (Join-Path -Path $doelMap -ChildPath 'client-info.json') -Raw | ConvertFrom-Json
        $clientInfo.IPAddresses | Should -Be @('192.168.56.21')
    }

    It 'schrijft geen credential.cms als er geen wachtwoord is (bv. account bestond al zonder -ResetPassword)' {
        Mock -CommandName Protect-CmsMessage

        $stappen = @([PSCustomObject]@{ Naam = 'Test'; Status = 'OK'; Melding = '' })
        Export-SpoorClientRegistration -RegistrationsPath $script:RegistratiesPad -ManagementCertificatePath $script:ManagementCerPad `
            -WinRMCertificate $null -Password $null -Port 5986 -Prerequisite $null -Steps $stappen -Confirm:$false

        Should -Invoke -CommandName Protect-CmsMessage -Times 0

        $doelMap = Join-Path -Path $script:RegistratiesPad -ChildPath $env:COMPUTERNAME
        Test-Path -Path (Join-Path -Path $doelMap -ChildPath 'credential.cms') | Should -Be $false
        Test-Path -Path (Join-Path -Path $doelMap -ChildPath 'client-info.json') | Should -Be $true
    }

    It 'wijzigt niets bij gebruik van -WhatIf' {
        $securePassword = ConvertTo-SecureString -String 'Zou-Niet-Mogen-Verschijnen' -AsPlainText -Force
        $stappen = @([PSCustomObject]@{ Naam = 'Test'; Status = 'OK'; Melding = '' })

        Export-SpoorClientRegistration -RegistrationsPath $script:RegistratiesPad -ManagementCertificatePath $script:ManagementCerPad `
            -WinRMCertificate $null -Password $securePassword -Port 5986 -Prerequisite $null -Steps $stappen -WhatIf

        $doelMap = Join-Path -Path $script:RegistratiesPad -ChildPath $env:COMPUTERNAME
        Test-Path -Path $doelMap | Should -Be $false
    }
}
