function Initialize-SpoorGuiBeheerTab {
    <#
    .SYNOPSIS
        Koppelt het tabblad Beheer: VirusTotal-sleutel, clientpakket, (de)registreren, testsuite.

    .DESCRIPTION
        GEEN .GetNewClosure(): BtnRunTests' geneste DispatcherTimer.Add_Tick heeft $proces en
        $uitvoerPad nodig, maar die horen bij DEZE ene Add_Click-aanroep, en de tik wordt later
        aangeroepen vanuit de DispatcherTimer zelf. .GetNewClosure() zou dat scriptblock aan een
        NIEUWE, geïsoleerde dynamische module binden waarin Write-SpoorGuiLog/Set-SpoorGuiBusy
        (private Spoor-functies) niet bestaan (zie Write-SpoorGuiLog voor het bewijs). In plaats
        daarvan staat de nodige toestand op $timer.Tag, en leest de handler die via
        param($sender, $e)/$sender.Tag - een scriptblock-literal in een modulefunctie blijft dan
        gewoon aan de module zelf gebonden, zonder dat enige closure nodig is.
    #>
    param()
    $c = $script:SpoorGui.Controls

    $c.BtnSetVirusTotalKey.Add_Click({
            $c = $script:SpoorGui.Controls
            if ($c.PwdVirusTotalKey.SecurePassword.Length -eq 0) {
                Show-SpoorGuiMessage -Message 'Geef een VirusTotal-sleutel op.' -Icon 'Warning'
                return
            }
            $naamVar = "$($script:SpoorGui.Config.VirusTotal.ApiKeyEnvVar)"
            if (-not $naamVar) { $naamVar = 'SPOOR_VT_APIKEY' }
            $bstr = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($c.PwdVirusTotalKey.SecurePassword)
            try {
                [System.Environment]::SetEnvironmentVariable($naamVar, [System.Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr), [System.EnvironmentVariableTarget]::Process)
            } finally {
                [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
            }
            $c.PwdVirusTotalKey.Clear()
            # NOOIT de sleutel zelf loggen - enkel DAT ze gezet is.
            Write-SpoorGuiLog -Message "VirusTotal-sleutel ingesteld voor $naamVar (enkel voor dit proces, niet bewaard op schijf)."
        })

    $c.BtnClearVirusTotalKey.Add_Click({
            $c = $script:SpoorGui.Controls
            $naamVar = "$($script:SpoorGui.Config.VirusTotal.ApiKeyEnvVar)"
            if (-not $naamVar) { $naamVar = 'SPOOR_VT_APIKEY' }
            [System.Environment]::SetEnvironmentVariable($naamVar, $null, [System.EnvironmentVariableTarget]::Process)
            $c.PwdVirusTotalKey.Clear()
            Write-SpoorGuiLog -Message "VirusTotal-sleutel gewist voor $naamVar."
        })

    $c.BtnBrowsePackageDestination.Add_Click({
            $c = $script:SpoorGui.Controls
            $mapDialoog = [System.Windows.Forms.FolderBrowserDialog]::new()
            $mapDialoog.Description = 'Kies een map voor het clientpakket (bv. een USB-stick).'
            if ($mapDialoog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
                $c.TxtPackageDestination.Text = $mapDialoog.SelectedPath
            }
        })

    $c.BtnCreateClientPackage.Add_Click({
            $c = $script:SpoorGui.Controls
            if (-not (Test-SpoorGuiRequiredText -Value $c.TxtPackageDestination.Text)) {
                Show-SpoorGuiMessage -Message 'Kies eerst een doelmap.' -Icon 'Warning'
                return
            }
            $doel = $c.TxtPackageDestination.Text
            Start-SpoorGuiAction -BusyText 'Clientpakket wordt gemaakt...' -ArgumentList @($script:SpoorGui.Config.ConfigPath, $doel) -Action {
                param($ConfigPath, $Destination)
                Write-SpoorLog -Message "New-SpoorClientPackage naar '$Destination'..." -Level 'Info' -Component 'Gui'
                New-SpoorClientPackage -ConfigPath $ConfigPath -Destination $Destination -Force -Confirm:$false
                # $Destination als laatste statement: wordt $Resultaat in de OnComplete hieronder,
                # zodat die niet via .GetNewClosure() over $doel hoeft te sluiten (dat zou private
                # functies als Write-SpoorGuiLog/Show-SpoorGuiMessage onbereikbaar maken, zie
                # Write-SpoorGuiLog).
                $Destination
            } -OnComplete {
                param($Resultaat, $Fout)
                if ($Fout) { Show-SpoorGuiMessage -Message "Mislukt: $($Fout.Exception.Message)" -Icon 'Error'; return }
                Write-SpoorGuiLog -Message "Clientpakket aangemaakt in '$Resultaat\SpoorClient'."
                Show-SpoorGuiMessage -Message "Clientpakket aangemaakt in '$Resultaat\SpoorClient'."
            }
        })

    $c.BtnBrowseRegistrationPath.Add_Click({
            $c = $script:SpoorGui.Controls
            $mapDialoog = [System.Windows.Forms.FolderBrowserDialog]::new()
            $mapDialoog.Description = 'Kies de map met de Registrations-submap van het clientpakket.'
            if ($mapDialoog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
                $c.TxtRegistrationPath.Text = $mapDialoog.SelectedPath
            }
        })

    $c.BtnRegisterClient.Add_Click({
            $c = $script:SpoorGui.Controls
            $computers = Get-SpoorGuiSelectedComputerName
            if ($computers.Count -eq 0) { Show-SpoorGuiMessage -Message 'Vink minstens één pc aan.' -Icon 'Warning'; return }
            if (-not (Test-SpoorGuiRequiredText -Value $c.TxtRegistrationPath.Text)) {
                Show-SpoorGuiMessage -Message 'Kies eerst de map met de Registrations-submap.' -Icon 'Warning'
                return
            }
            if (-not (Request-SpoorGuiVaultUnlock)) { return }
            $registratiePad = $c.TxtRegistrationPath.Text
            Start-SpoorGuiAction -BusyText 'Pc(s) worden geregistreerd...' -ArgumentList @($script:SpoorGui.Config.ConfigPath, $registratiePad, $computers) -RequiresVault -Action {
                param($ConfigPath, $RegistrationPath, $Computers)
                Write-SpoorLog -Message "Register-SpoorClient voor: $($Computers -join ', ')" -Level 'Info' -Component 'Gui'
                Register-SpoorClient -ConfigPath $ConfigPath -RegistrationPath $RegistrationPath -ComputerName $Computers -Confirm:$false
            } -OnComplete {
                param($Resultaat, $Fout)
                # $Resultaat hoort bij het vaste OnComplete-contract van Start-SpoorGuiAction; deze
                # afhandelaar heeft enkel $Fout nodig.
                [void]$Resultaat
                if ($Fout) { Show-SpoorGuiMessage -Message "Mislukt: $($Fout.Exception.Message)" -Icon 'Error'; return }
                Write-SpoorGuiLog -Message 'Registratie verwerkt.'
                $script:SpoorGui.Config = Get-SpoorConfig -Path $script:SpoorGui.Config.ConfigPath
                Update-SpoorGuiComputerList
            }
        })

    $c.BtnUnregisterClient.Add_Click({
            $computers = Get-SpoorGuiSelectedComputerName
            if ($computers.Count -eq 0) { Show-SpoorGuiMessage -Message 'Vink minstens één pc aan.' -Icon 'Warning'; return }
            if (-not (Confirm-SpoorGuiAction -Message 'De registratie wordt verwijderd op de BEHEER-pc (credential, vertrouwd certificaat). Voer Uninstall-SpoorClient.ps1 apart uit OP de doel-pc zelf om die kant ook terug te draaien.' -ComputerName $computers)) { return }
            # Unregister-SpoorClient verwijdert ook het wachtwoord van elke pc uit de kluis
            # (Remove-Secret): heeft de kluis dus ontgrendeld nodig, net als Register-SpoorClient.
            if (-not (Request-SpoorGuiVaultUnlock)) { return }
            Start-SpoorGuiAction -BusyText 'Registratie wordt verwijderd...' -ArgumentList @($script:SpoorGui.Config.ConfigPath, $computers) -RequiresVault -Action {
                param($ConfigPath, $Computers)
                foreach ($naam in $Computers) {
                    Write-SpoorLog -Message "Unregister-SpoorClient voor $naam..." -Level 'Info' -Component 'Gui'
                    Unregister-SpoorClient -ConfigPath $ConfigPath -ComputerName $naam -Confirm:$false
                }
            } -OnComplete {
                param($Resultaat, $Fout)
                # $Resultaat hoort bij het vaste OnComplete-contract van Start-SpoorGuiAction; deze
                # afhandelaar heeft enkel $Fout nodig.
                [void]$Resultaat
                if ($Fout) { Show-SpoorGuiMessage -Message "Mislukt: $($Fout.Exception.Message)" -Icon 'Error'; return }
                Write-SpoorGuiLog -Message 'Registratie(s) verwijderd.'
            }
        })

    $c.BtnRunTests.Add_Click({
            $c = $script:SpoorGui.Controls
            $scriptsPad = Join-Path -Path (Split-Path -Path (Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent) -Parent) -ChildPath 'scripts\Invoke-SpoorTests.ps1'
            if (-not (Test-Path -LiteralPath $scriptsPad -PathType Leaf)) {
                Show-SpoorGuiMessage -Message 'scripts\Invoke-SpoorTests.ps1 niet gevonden (naast de module verwacht).' -Icon 'Warning'
                return
            }
            $extraArgumenten = @()
            if ($c.ChkTestsIncludeIntegration.IsChecked) { $extraArgumenten += '-IncludeIntegration' }

            Set-SpoorGuiBusy -Busy $true -Text 'Testsuite draait in een apart proces...'
            Write-SpoorGuiLog -Message "Testsuite gestart: pwsh -NoProfile -File `"$scriptsPad`" $($extraArgumenten -join ' ')"

            # EIGEN proces (niet de achtergrond-runspace van Start-SpoorGuiAction): de testsuite
            # importeert de module zelf al en moet volledig onafhankelijk van DEZE sessie draaien.
            # Uitvoer gaat naar een logbestand (in plaats van live mee te lezen): dat houdt dit
            # stuk eenvoudig, en de volledige uitvoer verschijnt alsnog in het logvenster zodra
            # het proces klaar is.
            $uitvoerPad = Join-Path -Path $env:TEMP -ChildPath "spoor-gui-tests-$([guid]::NewGuid()).log"
            $proces = Start-Process -FilePath 'pwsh.exe' -ArgumentList (@('-NoProfile', '-File', "`"$scriptsPad`"") + $extraArgumenten) `
                -NoNewWindow -PassThru -RedirectStandardOutput $uitvoerPad

            $timer = [System.Windows.Threading.DispatcherTimer]::new()
            $timer.Interval = [timespan]::FromMilliseconds(500)
            # Toestand op $timer.Tag (geen .GetNewClosure(), zie de WAAROM-uitleg hierboven): de
            # handler leest ze terug via $Afzender ($Afzender -eq $timer hier) in plaats van over
            # $proces/$uitvoerPad te sluiten.
            $timer.Tag = [PSCustomObject]@{ Process = $proces; OutputPath = $uitvoerPad }
            $timer.Add_Tick({
                    param($Afzender)
                    $toestand = $Afzender.Tag
                    if (-not $toestand.Process.HasExited) { return }
                    $Afzender.Stop()
                    if (Test-Path -LiteralPath $toestand.OutputPath -PathType Leaf) {
                        foreach ($regel in (Get-Content -LiteralPath $toestand.OutputPath)) {
                            Write-SpoorGuiLog -Message $regel
                        }
                        Remove-Item -LiteralPath $toestand.OutputPath -Force -ErrorAction SilentlyContinue
                    }
                    Write-SpoorGuiLog -Message "Testsuite klaar (exitcode $($toestand.Process.ExitCode))."
                    Set-SpoorGuiBusy -Busy $false
                })
            $timer.Start()
        })
}
