function Get-SpoorGuiLocalInterface {
    <#
    .SYNOPSIS
        Geeft de lokale IPv4-adressen van echte netwerkkaarten terug (geen loopback/APIPA).
    #>
    # Zelfde uitsluiting als Get-SpoorClientIPv4Address/Group-SpoorAddressByLocalSubnet:
    # loopback en APIPA horen bij geen enkel echt netwerk.
    return @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
            Where-Object { $_.IPAddress -ne '127.0.0.1' -and $_.IPAddress -notlike '169.254.*' })
}

function Update-SpoorGuiNetworkTab {
    <#
    .SYNOPSIS
        Vult het tabblad Netwerk: beheer-IP, lokale adressen, registraties per aangevinkte pc.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Leest enkel netwerkinstellingen en vult de GUI, wijzigt niets op het systeem.')]
    param()
    $c = $script:SpoorGui.Controls
    $config = $script:SpoorGui.Config

    $c.TxtManagementIp.Text = "$($config.ManagementHost.IPAddress)"
    $lokaal = @(Get-SpoorGuiLocalInterface)
    $c.LstLocalAddresses.ItemsSource = @($lokaal | ForEach-Object { "$($_.IPAddress) (voorvoegsel /$($_.PrefixLength), $($_.InterfaceAlias))" })

    $lokaalAlleenAdressen = @($lokaal | ForEach-Object { $_.IPAddress })
    $isLokaal = Test-SpoorGuiManagementAddressLocal -ManagementIPAddress "$($config.ManagementHost.IPAddress)" -LocalAddress $lokaalAlleenAdressen
    $c.TxtManagementWarning.Visibility = if ($isLokaal) { 'Collapsed' } else { 'Visible' }

    $registraties = [System.Collections.Generic.List[PSCustomObject]]::new()
    foreach ($naam in (Get-SpoorGuiSelectedComputerName)) {
        try {
            $commando = Get-SpoorEnvironmentCommand -Environment $config.Environment -Operation 'GetClientRegistration'
            $registratie = & $commando -Config $config -ComputerName $naam
            if ($null -ne $registratie) {
                $registraties.Add([PSCustomObject]@{
                        ComputerName  = $naam
                        IPv4Addresses = (@($registratie.IPv4Addresses) -join ', ')
                        Port          = $registratie.Port
                    })
            }
        } catch {
            Write-SpoorGuiLog -Message "Registratie van $naam kon niet gelezen worden: $($_.Exception.Message)" -Level 'Warning'
        }
    }
    $c.DgClientRegistrations.ItemsSource = $registraties
    $c.TxtRegistrationsEmpty.Visibility = if ($registraties.Count -gt 0) { 'Collapsed' } else { 'Visible' }
}

function Initialize-SpoorGuiNetworkTab {
    <#
    .SYNOPSIS
        Koppelt het tabblad Netwerk: beheer-IP wijzigen, en de heronboarding-wizard (4 stappen).

    .DESCRIPTION
        GEEN .GetNewClosure() op de geneste -OnComplete-scriptblocks van de heronboarding-wizard
        (stap 3 en 4), ook al worden die pas later aangeroepen vanuit Start-SpoorGuiAction's
        EIGEN DispatcherTimer-tik: .GetNewClosure() bindt een scriptblock aan een NIEUWE,
        geïsoleerde dynamische module - private Spoor-functies (Show-SpoorGuiMessage,
        Write-SpoorGuiLog, Update-SpoorGuiNetworkTab, ...) zijn daar NIET in te vinden, ook al
        wordt het scriptblock meteen (synchroon) aangeroepen (zie Write-SpoorGuiLog voor het
        bewijs). $pcNaam (lokaal aan deze Add_Click-aanroep) wordt daarom niet gesloten over,
        maar expliciet TERUGGEGEVEN door de stap-3-actie ($PcNaam als laatste statement, dus als
        $Resultaat in haar OnComplete); stap 4 heeft $pcNaam niet eens nodig, want
        Test-SpoorConnections eigen resultaat bevat al ComputerName.
    #>
    param()
    $c = $script:SpoorGui.Controls

    Update-SpoorGuiNetworkTab
    $c.TabNetwerk.Add_GotFocus({ Update-SpoorGuiNetworkTab })

    $c.BtnChangeManagementIp.Add_Click({
            $config = $script:SpoorGui.Config
            $huidig = "$($config.ManagementHost.IPAddress)"
            $nieuw = Show-SpoorGuiTextInputDialog -Title 'Beheer-IP wijzigen' -Prompt 'Nieuw IPv4-adres voor ManagementHost.IPAddress:' -InitialValue $huidig
            if ($null -eq $nieuw -or $nieuw -eq $huidig) {
                return
            }
            if (-not (Test-SpoorIPv4Address -Address $nieuw)) {
                Show-SpoorGuiMessage -Message "'$nieuw' is geen geldig IPv4-adres." -Icon 'Warning'
                return
            }
            try {
                $resultaat = Set-SpoorGuiManagementAddress -ConfigPath $config.ConfigPath -IPAddress $nieuw -Confirm:$false
                Write-SpoorGuiLog -Message "ManagementHost.IPAddress gewijzigd naar $nieuw (back-up: $($resultaat.BackupPath))."
                $controle = Test-SpoorConfig -Path $config.ConfigPath
                if (-not $controle.IsValid) {
                    Show-SpoorGuiMessage -Message "De configuratie is na de wijziging ongeldig:`n$($controle.Errors -join "`n")" -Icon 'Error'
                }
                $script:SpoorGui.Config = Get-SpoorConfig -Path $config.ConfigPath
                Update-SpoorGuiNetworkTab
                Show-SpoorGuiMessage -Message "Beheer-IP gewijzigd naar $nieuw. Een doel-pc waarvan het EIGEN IP-adres gewijzigd is, moet opnieuw onboarden (zie 'Pc opnieuw onboarden...') - certificaat en registratie gelden enkel voor het oude adres."
            } catch {
                Show-SpoorGuiMessage -Message "De wijziging is mislukt: $($_.Exception.Message)" -Icon 'Error'
            }
        })

    $c.BtnReOnboard.Add_Click({
            $config = $script:SpoorGui.Config
            $computers = Get-SpoorGuiSelectedComputerName
            if ($computers.Count -ne 1) {
                Show-SpoorGuiMessage -Message 'Vink EXACT één pc aan bovenaan om opnieuw te onboarden.' -Icon 'Warning'
                return
            }
            $pcNaam = $computers[0]

            # Stap 1: clientpakket
            $mapDialoog = [System.Windows.Forms.FolderBrowserDialog]::new()
            $mapDialoog.Description = "Stap 1/4: kies een map voor het clientpakket van $pcNaam (bv. een USB-stick)."
            if ($mapDialoog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) {
                return
            }
            try {
                New-SpoorClientPackage -ConfigPath $config.ConfigPath -Destination $mapDialoog.SelectedPath -Force -Confirm:$false
                Write-SpoorGuiLog -Message "Clientpakket aangemaakt in '$($mapDialoog.SelectedPath)\SpoorClient'."
            } catch {
                Show-SpoorGuiMessage -Message "Het clientpakket kon niet aangemaakt worden: $($_.Exception.Message)" -Icon 'Error'
                return
            }

            # Stap 2: de exacte opdracht, met de echte lokale prefixlengte van de kaart die het
            # beheer-IP draagt (zie Group-SpoorAddressByLocalSubnet: GEEN vaste /24-aanname).
            $beheerIp = "$($config.ManagementHost.IPAddress)"
            $lokaal = @(Get-SpoorGuiLocalInterface | Where-Object { $_.IPAddress -eq $beheerIp })
            if ($lokaal.Count -eq 0) {
                Show-SpoorGuiMessage -Message "Het beheer-IP ($beheerIp) staat op geen enkele lokale netwerkkaart; het subnet kan niet afgeleid worden. Werk eerst het beheer-IP bij." -Icon 'Warning'
                return
            }
            $subnet = Get-SpoorGuiSubnetFromAddress -IPAddress $beheerIp -PrefixLength ([int]$lokaal[0].PrefixLength)
            $opdracht = "& <station>:\SpoorClient\Initialize-SpoorClient.ps1 -ResetPassword -ManagementSubnet $subnet"
            Show-SpoorGuiCopyableTextDialog -Title 'Stap 2/4: opdracht voor de doel-pc' `
                -Label "Voer dit uit OP $pcNaam ZELF, als administrator, nadat het clientpakket naar die pc gekopieerd is (vervang <station> door de juiste schijfletter):" `
                -Text $opdracht

            if (-not (Confirm-SpoorGuiAction -Message "Is de opdracht hierboven op $pcNaam zelf al uitgevoerd? Ga verder om de registratie op deze beheer-pc te vernieuwen." -ComputerName @($pcNaam))) {
                return
            }

            # Stap 3: registratie vernieuwen
            $registratiePadDialoog = [System.Windows.Forms.FolderBrowserDialog]::new()
            $registratiePadDialoog.Description = "Stap 3/4: kies de map met de Registrations-submap van $pcNaam."
            if ($registratiePadDialoog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) {
                return
            }
            if (-not (Request-SpoorGuiVaultUnlock)) {
                return
            }
            Start-SpoorGuiAction -BusyText "$pcNaam opnieuw registreren..." -ArgumentList @($config.ConfigPath, $pcNaam, $registratiePadDialoog.SelectedPath) -RequiresVault -Action {
                param($ConfigPath, $PcNaam, $RegistrationPath)
                $commando = Get-SpoorEnvironmentCommand -Environment (Get-SpoorConfig -Path $ConfigPath).Environment -Operation 'Unregister'
                & $commando -Config (Get-SpoorConfig -Path $ConfigPath) -ComputerName $PcNaam -Confirm:$false -ErrorAction SilentlyContinue | Out-Null
                Write-SpoorLog -Message "Oude registratie van $PcNaam verwijderd (indien aanwezig)." -Level 'Info' -Component 'Gui'
                # $null = ...: Register-SpoorClient geeft zelf ook een PSCustomObject terug; die
                # moet hier NIET meelekken naar de pipeline, anders zou $Resultaat hieronder een
                # 2-elementenarray worden ([dat object, $PcNaam]) in plaats van enkel $PcNaam.
                $null = Register-SpoorClient -ConfigPath $ConfigPath -RegistrationPath $RegistrationPath -ComputerName $PcNaam -Confirm:$false
                # $PcNaam als laatste statement: wordt $Resultaat in de OnComplete hieronder, zodat
                # die $pcNaam niet via .GetNewClosure() hoeft te vangen (zie de WAAROM-uitleg
                # hierboven).
                $PcNaam
            } -OnComplete {
                param($Resultaat, $Fout)
                if ($Fout) {
                    Show-SpoorGuiMessage -Message "Opnieuw registreren is mislukt: $($Fout.Exception.Message)" -Icon 'Error'
                    return
                }
                $pcNaam = $Resultaat
                Write-SpoorGuiLog -Message "$pcNaam opnieuw geregistreerd."

                # Stap 4: verbindingstest
                Start-SpoorGuiAction -BusyText "Verbinding met $pcNaam testen..." -ArgumentList @($script:SpoorGui.Config.ConfigPath, $pcNaam) -RequiresVault -Action {
                    param($ConfigPath, $PcNaam)
                    Write-SpoorLog -Message "Stap 4/4: Test-SpoorConnection voor $PcNaam..." -Level 'Info' -Component 'Gui'
                    Test-SpoorConnection -ConfigPath $ConfigPath -ComputerName $PcNaam
                } -OnComplete {
                    param($TestResultaat, $TestFout)
                    if ($TestFout) {
                        Show-SpoorGuiMessage -Message "De verbindingstest is mislukt: $($TestFout.Exception.Message)" -Icon 'Error'
                        return
                    }
                    # $pcNaam komt uit Test-SpoorConnections EIGEN resultaat (ComputerName), niet
                    # via closure: dit scriptblock wordt verderop (stap 4) opnieuw los van deze
                    # aanroep aangeroepen.
                    $rij = @($TestResultaat | ConvertTo-SpoorGuiConnectionRow)[0]
                    Show-SpoorGuiMessage -Message "Heronboarding van $($rij.ComputerName) voltooid. Status: $($rij.Status). $($TestResultaat.Message)"
                    Update-SpoorGuiNetworkTab
                }
            }
        })
}
