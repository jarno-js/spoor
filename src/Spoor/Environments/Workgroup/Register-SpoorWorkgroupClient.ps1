function Register-SpoorWorkgroupClient {
    <#
    .SYNOPSIS
        Registreert doel-pc's op de beheer-pc op basis van de bestanden op de USB-stick.

    .DESCRIPTION
        Verwerkt per doel-pc de map die Initialize-SpoorClient.ps1 achterliet: controleert
        client-info.json en winrm.cer, vertrouwt het certificaat, bewaart de credential in de
        kluis, schrijft '<Output.Path>\Clients\<PC>.json' en verwijdert credential.cms van de
        USB-stick. Een fout bij één pc houdt de andere pc's niet tegen.

        De kluis moet al bestaan (Initialize-SpoorWorkgroupVault). Normaal roep je deze functie
        niet rechtstreeks aan, maar via Register-SpoorClient.

    .PARAMETER Config
        De Spoor-configuratie (hashtable), bv. via Get-SpoorConfig.

    .PARAMETER RegistrationPath
        De map 'SpoorClient\Registrations' op de USB-stick.

    .PARAMETER ComputerName
        Enkel deze pc's registreren. Standaard alle submappen van RegistrationPath.

    .PARAMETER KeepCredentialFile
        Laat credential.cms op de USB-stick staan.

    .EXAMPLE
        Register-SpoorWorkgroupClient -Config $config -RegistrationPath 'E:\SpoorClient\Registrations'

        Registreert alle pc's op de USB-stick en geeft per pc een object met het resultaat terug.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $Config,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $RegistrationPath,

        [Parameter()]
        [ValidatePattern('^[A-Za-z0-9-]{1,15}$')]
        [string[]]
        $ComputerName,

        [Parameter()]
        [switch]
        $KeepCredentialFile
    )

    $component = 'Environment:Workgroup'

    # Vooraf controleren: zonder adminrechten zou elke pc halverwege falen bij het certificaat
    if (-not $WhatIfPreference -and -not (Test-SpoorAdministrator)) {
        throw 'Spoor: doel-pc''s registreren vereist adminrechten, omdat het certificaat in Cert:\LocalMachine\Root komt. Start PowerShell 7 als administrator (met hetzelfde Windows-account) en probeer opnieuw.'
    }
    if (-not (Test-Path -LiteralPath $RegistrationPath -PathType Container)) {
        throw "Spoor: de map '$RegistrationPath' bestaat niet. Geef de map SpoorClient\Registrations op de USB-stick op."
    }

    $kluisNaam = Get-SpoorWorkgroupVaultName -Config $Config
    $bekendeComputers = @($Config.Computers | ForEach-Object { $_.Name })

    $teRegistreren = @($ComputerName | Where-Object { $_ })
    if ($teRegistreren.Count -eq 0) {
        $teRegistreren = @(Get-ChildItem -LiteralPath $RegistrationPath -Directory | Select-Object -ExpandProperty Name)
    }
    if ($teRegistreren.Count -eq 0) {
        Write-SpoorLog -Message "Geen registraties gevonden in '$RegistrationPath'." -Level Warning -Component $component
    }

    foreach ($naam in $teRegistreren) {
        $status = 'Fout'
        $melding = ''
        $credential = $null
        $nieuwVertrouwdPad = $null

        try {
            $map = Join-Path -Path $RegistrationPath -ChildPath $naam
            $credentialPad = Join-Path -Path $map -ChildPath 'credential.cms'
            if (-not (Test-Path -LiteralPath $map -PathType Container)) {
                throw "Er is geen registratiemap voor $naam in '$RegistrationPath'."
            }

            # 1. client-info.json
            $info = Get-SpoorWorkgroupClientInfo -Path (Join-Path -Path $map -ChildPath 'client-info.json') -ComputerName $naam
            if ($info.FailedSteps.Count -gt 0) {
                $status = 'Overgeslagen'
                $melding = "Mislukte stappen op de doel-pc: $($info.FailedSteps -join '; '). Voer Initialize-SpoorClient.ps1 opnieuw uit op $naam."
                Write-SpoorLog -Message "${naam}: $melding" -Level Warning -ComputerName $naam -Component $component
                continue
            }

            # 2. Enkel pc's die bewust in de configuratie gezet zijn, worden vertrouwd
            if ($naam -notin $bekendeComputers) {
                $status = 'Overgeslagen'
                $melding = 'Staat niet bij Computers in de configuratie. Voeg de pc daar toe en registreer opnieuw.'
                Write-SpoorLog -Message "${naam}: $melding" -Level Warning -ComputerName $naam -Component $component
                continue
            }

            # 3. winrm.cer
            $certificaatPad = Join-Path -Path $map -ChildPath 'winrm.cer'
            $certificaat = Get-SpoorWorkgroupClientCertificate -Path $certificaatPad -ComputerName $naam -ExpectedThumbprint $info.Thumbprint

            if (-not $PSCmdlet.ShouldProcess($naam, 'Doel-pc registreren (certificaat vertrouwen en credential bewaren)')) {
                $status = 'Overgeslagen'
                $melding = 'Niet uitgevoerd (-WhatIf of niet bevestigd); de bestanden zijn wel in orde.'
                continue
            }

            # Zonder credential is de registratie zinloos. Dat weten we best VOOR we iets wijzigen.
            $heeftCredentialBestand = Test-Path -LiteralPath $credentialPad -PathType Leaf
            if (-not $heeftCredentialBestand -and -not (Test-SpoorWorkgroupSecret -VaultName $kluisNaam -ComputerName $naam)) {
                throw "credential.cms ontbreekt en $naam staat nog niet in de kluis. Voer Initialize-SpoorClient.ps1 -ResetPassword uit op die pc."
            }

            $vorigeRegistratie = Get-SpoorWorkgroupClientRegistration -Config $Config -ComputerName $naam
            if ($null -ne $vorigeRegistratie -and $vorigeRegistratie.Thumbprint -ne $certificaat.Thumbprint) {
                Write-SpoorLog -Message "${naam} heeft een nieuw certificaat. Het vorige ($($vorigeRegistratie.Thumbprint)) staat nog in Cert:\LocalMachine\Root en mag daar verwijderd worden." -Level Warning -ComputerName $naam -Component $component
            }

            # 4. Certificaat vertrouwen.
            # WAAROM in de vertrouwde basiscertificaten (Root)? PowerShell Remoting kent geen
            # "pinning": je kan niet zeggen "vertrouw voor PC-01 enkel dit ene certificaat".
            # Windows controleert of het servercertificaat uitgegeven is door een vertrouwde
            # uitgever. Een self-signed certificaat is zijn eigen uitgever, en wordt dus enkel
            # vertrouwd als het zelf bij de vertrouwde basiscertificaten staat.
            # Het risico is beperkt: de private sleutel is NonExportable op de doel-pc, en het
            # certificaat mag enkel voor TLS-authenticatie dienen en geen andere certificaten
            # uitgeven (gecontroleerd in Get-SpoorWorkgroupClientCertificate).
            $vertrouwdPad = "Cert:\LocalMachine\Root\$($certificaat.Thumbprint)"
            if (Test-Path -LiteralPath $vertrouwdPad) {
                Write-SpoorLog -Message "Het certificaat van $naam wordt al vertrouwd; import overgeslagen." -Level Info -ComputerName $naam -Component $component
            } else {
                Import-Certificate -FilePath $certificaatPad -CertStoreLocation 'Cert:\LocalMachine\Root' -Confirm:$false -ErrorAction Stop | Out-Null
                $nieuwVertrouwdPad = $vertrouwdPad
                Write-SpoorLog -Message "Certificaat van $naam ($($certificaat.Thumbprint)) toegevoegd aan Cert:\LocalMachine\Root." -Level Info -ComputerName $naam -Component $component
            }

            # 5 en 6. Credential ontsleutelen en in de kluis bewaren
            $melding = 'Certificaat vertrouwd en credential bewaard in de kluis.'
            if ($heeftCredentialBestand) {
                $credential = ConvertFrom-SpoorWorkgroupCredentialFile -Path $credentialPad -ComputerName $naam
                Set-Secret -Name "Spoor-$naam" -Vault $kluisNaam -Secret $credential -Confirm:$false -ErrorAction Stop
                Write-SpoorLog -Message "Credential van $naam bewaard in de kluis '$kluisNaam'." -Level Info -ComputerName $naam -Component $component
            } else {
                # Normaal als Initialize-SpoorClient.ps1 opnieuw uitgevoerd werd zonder
                # -ResetPassword: het wachtwoord is dan niet gewijzigd.
                $melding = 'Geen credential.cms gevonden; de bestaande credential in de kluis blijft behouden.'
                Write-SpoorLog -Message "${naam}: $melding" -Level Info -ComputerName $naam -Component $component
            }

            # 7. Niet-geheime gegevens bewaren
            $registratiePad = Get-SpoorWorkgroupClientPath -Config $Config -ComputerName $naam
            New-Item -ItemType Directory -Path (Split-Path -Path $registratiePad -Parent) -Force -Confirm:$false -ErrorAction Stop | Out-Null
            [PSCustomObject]@{
                ComputerName        = $naam
                IPv4Addresses       = @($info.IPv4Addresses)
                Edition             = $info.Edition
                Thumbprint          = $certificaat.Thumbprint
                CertificateNotAfter = $certificaat.NotAfter.ToString('o')
                Port                = $info.Port
                RegisteredOn        = (Get-Date).ToString('o')
            } | ConvertTo-Json | Set-Content -LiteralPath $registratiePad -Encoding utf8 -Confirm:$false -ErrorAction Stop

            $status = 'Geregistreerd'
            $nieuwVertrouwdPad = $null

            # 8. credential.cms opruimen. Flash-geheugen spreidt schrijfacties over de chips
            # (wear leveling): een bestand "overschrijven" raakt dus niet gegarandeerd de oude
            # gegevens. Veilig wissen kan niet op een USB-stick, en net daarom was dit bestand
            # vanaf het begin versleuteld.
            if ($heeftCredentialBestand -and -not $KeepCredentialFile) {
                try {
                    Remove-Item -LiteralPath $credentialPad -Force -Confirm:$false -ErrorAction Stop
                } catch {
                    # De registratie zelf is gelukt: enkel waarschuwen
                    $melding += ' credential.cms kon niet van de USB-stick verwijderd worden; doe dat zelf.'
                    Write-SpoorLog -Message "credential.cms van $naam kon niet verwijderd worden: $($_.Exception.Message)" -Level Warning -ComputerName $naam -Component $component
                }
            }

            Write-SpoorLog -Message "$naam is geregistreerd." -Level Info -ComputerName $naam -Component $component
        } catch {
            $status = 'Fout'
            $melding = $_.Exception.Message

            # Geen certificaat blijven vertrouwen van een pc waarvan de registratie mislukt is
            if ($null -ne $nieuwVertrouwdPad) {
                try {
                    Remove-Item -LiteralPath $nieuwVertrouwdPad -Confirm:$false -ErrorAction Stop
                } catch {
                    $melding += " Het certificaat kon niet opnieuw verwijderd worden uit '$nieuwVertrouwdPad'; doe dat zelf."
                }
            }
            Write-SpoorLog -Message "Registratie van $naam mislukt: $melding" -Level Error -ComputerName $naam -Component $component
        } finally {
            $credential = $null
            # In finally, zodat elke pc precies één resultaat geeft, ook na 'continue'
            [PSCustomObject]@{
                ComputerName = $naam
                Status       = $status
                Message      = $melding
            }
        }
    }
}
