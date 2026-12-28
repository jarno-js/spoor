function Test-SpoorConfig {
    <#
    .SYNOPSIS
        Valideert een Spoor-configuratie.

    .DESCRIPTION
        Controleert een configuratie-hashtable (rechtstreeks via -Config, of ingelezen
        vanaf schijf via -Path) op alle structurele en inhoudelijke regels die Spoor
        verwacht. Alle fouten worden verzameld en samen teruggegeven (er wordt niet
        gestopt bij de eerste fout), zodat een gebruiker in één keer alle problemen
        in zijn configuratie kan oplossen.

    .PARAMETER Config
        De configuratie als hashtable, bijvoorbeeld rechtstreeks na Import-PowerShellDataFile.

    .PARAMETER Path
        Pad naar een .psd1-configuratiebestand dat eerst ingelezen wordt.

    .EXAMPLE
        Test-SpoorConfig -Path '.\config\Spoor.config.psd1'

        Valideert het configuratiebestand en geeft een object terug met IsValid en Errors.

    .EXAMPLE
        $resultaat = Test-SpoorConfig -Config $config
        if (-not $resultaat.IsValid) { $resultaat.Errors }

        Valideert een reeds ingelezen configuratie-hashtable.
    #>
    [CmdletBinding(DefaultParameterSetName = 'ByConfig')]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory, ParameterSetName = 'ByConfig')]
        [ValidateNotNull()]
        [hashtable]
        $Config,

        [Parameter(Mandatory, ParameterSetName = 'ByPath')]
        [ValidateNotNullOrEmpty()]
        [string]
        $Path
    )

    if ($PSCmdlet.ParameterSetName -eq 'ByPath') {
        $Config = Import-SpoorConfigFile -Path $Path
    }

    $fouten = [System.Collections.Generic.List[string]]::new()

    # Verplichte sleutels op het hoogste niveau
    $verplichteSleutels = @('Environment', 'ManagementHost', 'Computers', 'Collectors', 'Rules', 'Logging', 'Output')
    foreach ($sleutel in $verplichteSleutels) {
        if (-not $Config.Contains($sleutel)) {
            $fouten.Add("De verplichte sleutel '$sleutel' ontbreekt in de configuratie.")
        }
    }

    # Environment: moet een bestaande map zijn onder src/Spoor/Environments/.
    # Bewust NIET hardcoded op 'Workgroup', zodat later toegevoegde omgevingen automatisch ondersteund worden.
    if ($Config.Contains('Environment')) {
        $environmentenPath = Join-Path -Path $PSScriptRoot -ChildPath '..\Environments'
        $beschikbareOmgevingen = @()
        if (Test-Path -Path $environmentenPath -PathType Container) {
            $beschikbareOmgevingen = @(Get-ChildItem -Path $environmentenPath -Directory | Select-Object -ExpandProperty Name)
        }
        if ($Config.Environment -notin $beschikbareOmgevingen) {
            $fouten.Add("De omgeving '$($Config.Environment)' bestaat niet. Beschikbare omgevingen: $($beschikbareOmgevingen -join ', ').")
        } else {
            # Elke omgeving moet zichzelf beschrijven via een geldig Environment.psd1
            # (zie Environments/README.md) voor Get-SpoorEnvironmentCommand ermee kan werken.
            $environmentManifestPad = Join-Path -Path (Join-Path -Path $environmentenPath -ChildPath $Config.Environment) -ChildPath 'Environment.psd1'
            if (-not (Test-Path -Path $environmentManifestPad -PathType Leaf)) {
                $fouten.Add("De omgeving '$($Config.Environment)' heeft geen Environment.psd1.")
            } else {
                try {
                    $environmentManifest = Import-PowerShellDataFile -Path $environmentManifestPad -ErrorAction Stop
                    if (-not $environmentManifest.Contains('Name') -or $environmentManifest.Name -ne $Config.Environment) {
                        $fouten.Add("Environment.psd1 van de omgeving '$($Config.Environment)' heeft geen (of een verkeerde) Name.")
                    }
                } catch {
                    $fouten.Add("Environment.psd1 van de omgeving '$($Config.Environment)' kon niet gelezen worden: $($_.Exception.Message)")
                }
            }
        }
    }

    # ManagementHost.IPAddress: moet een geldig IPv4-adres zijn.
    # Eerst het type van ManagementHost zelf controleren: met Set-StrictMode crasht
    # een latere aanroep van .Contains() op bv. een string of een getal, in plaats van
    # netjes een fout te melden. Bij een verkeerd type worden de subcontroles overgeslagen.
    if ($Config.Contains('ManagementHost')) {
        $managementHost = $Config.ManagementHost
        if ($managementHost -isnot [hashtable]) {
            $fouten.Add("ManagementHost moet een hashtable zijn (@{ ... }).")
        } elseif (-not $managementHost.Contains('IPAddress') -or [string]::IsNullOrWhiteSpace($managementHost.IPAddress)) {
            $fouten.Add("ManagementHost.IPAddress ontbreekt of is leeg.")
        } elseif (-not (Test-SpoorIPv4Address -Address $managementHost.IPAddress)) {
            $fouten.Add("ManagementHost.IPAddress ('$($managementHost.IPAddress)') is geen geldig IPv4-adres.")
        }
    }

    # Computers: minstens één, geldige NetBIOS-namen, geen duplicaten
    if ($Config.Contains('Computers')) {
        $computers = @($Config.Computers)
        if ($computers.Count -eq 0) {
            $fouten.Add("Computers moet minstens één computer bevatten.")
        } else {
            $gezieneNamen = [System.Collections.Generic.List[string]]::new()
            foreach ($computer in $computers) {
                $naam = $computer.Name
                if ([string]::IsNullOrWhiteSpace($naam)) {
                    $fouten.Add("Een computer in Computers heeft geen (of een lege) Name.")
                    continue
                }
                if ($naam -notmatch '^[A-Za-z0-9-]{1,15}$') {
                    $fouten.Add("De computernaam '$naam' is geen geldige NetBIOS-naam (max. 15 tekens, enkel letters, cijfers en koppeltekens toegelaten).")
                }
                if ($gezieneNamen -contains $naam) {
                    $fouten.Add("De computernaam '$naam' komt meermaals voor in Computers.")
                } else {
                    $gezieneNamen.Add($naam)
                }
            }
        }
    }

    # Logging.Level: moet een van de toegelaten niveaus zijn
    $toegelatenNiveaus = @('Debug', 'Verbose', 'Info', 'Warning', 'Error')
    if ($Config.Contains('Logging')) {
        $logging = $Config.Logging
        if ($logging -isnot [hashtable]) {
            $fouten.Add("Logging moet een hashtable zijn (@{ ... }).")
        } else {
            if (-not $logging.Contains('Path') -or [string]::IsNullOrWhiteSpace($logging.Path)) {
                $fouten.Add("Logging.Path ontbreekt of is leeg.")
            }

            if (-not $logging.Contains('Level') -or $logging.Level -notin $toegelatenNiveaus) {
                $fouten.Add("Logging.Level moet een van de volgende waarden zijn: $($toegelatenNiveaus -join ', ').")
            }

            # Logging.RetentionDays: geheel getal van 1 t/m 365
            if (-not $logging.Contains('RetentionDays')) {
                $fouten.Add("Logging.RetentionDays ontbreekt.")
            } else {
                $retentie = $logging.RetentionDays
                if ($retentie -isnot [int] -or $retentie -lt 1 -or $retentie -gt 365) {
                    $fouten.Add("Logging.RetentionDays ($retentie) moet een geheel getal zijn tussen 1 en 365.")
                }
            }

            # Logging.Audit (optioneel, deel 8): wat Enable-/Disable-/Get-SpoorLogging als
            # gewenst beschouwt. Enkel de vorm hier controleren; de GUID's zelf zijn niet te
            # verifiëren zonder auditpol aan te roepen (en dat vereist adminrechten).
            if ($logging.Contains('Audit') -and $null -ne $logging.Audit) {
                $audit = $logging.Audit
                if ($audit -isnot [hashtable]) {
                    $fouten.Add("Logging.Audit moet een hashtable zijn (@{ ... }).")
                } else {
                    if ($audit.Contains('Subcategories')) {
                        foreach ($subcat in @($audit.Subcategories)) {
                            if ($subcat -isnot [hashtable]) {
                                $fouten.Add("Logging.Audit.Subcategories bevat een element dat geen hashtable is (@{ Guid = ...; Name = ...; Success = ...; Failure = ... }).")
                                continue
                            }
                            if (-not $subcat.Contains('Guid') -or "$($subcat.Guid)" -notmatch '^\{[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\}$') {
                                $fouten.Add("Logging.Audit.Subcategories bevat een Guid ('$($subcat.Guid)') die geen geldige GUID in accolades is, bv. '{0CCE9215-69AE-11D9-BED3-505054503030}'.")
                            }
                            foreach ($sleutel in @('Success', 'Failure')) {
                                if ($subcat.Contains($sleutel) -and $subcat[$sleutel] -isnot [bool]) {
                                    $fouten.Add("Logging.Audit.Subcategories: '$sleutel' van subcategorie '$($subcat.Name)' moet `$true of `$false zijn.")
                                }
                            }
                        }
                    }

                    foreach ($sleutel in @('IncludeCommandLineInProcessCreation', 'EnableScriptBlockLogging')) {
                        if ($audit.Contains($sleutel) -and $audit[$sleutel] -isnot [bool]) {
                            $fouten.Add("Logging.Audit.$sleutel moet `$true of `$false zijn.")
                        }
                    }

                    if ($audit.Contains('SecurityLogMaxSizeMB')) {
                        $grootte = $audit.SecurityLogMaxSizeMB
                        if ($grootte -isnot [int] -or $grootte -lt 20 -or $grootte -gt 4096) {
                            $fouten.Add("Logging.Audit.SecurityLogMaxSizeMB ($grootte) moet een geheel getal zijn tussen 20 en 4096.")
                        }
                    }
                }
            }
        }
    }

    # Output.Path: verplicht, want hieronder bewaart Spoor o.a. de registraties (Clients\)
    if ($Config.Contains('Output')) {
        if ($Config.Output -isnot [hashtable]) {
            $fouten.Add("Output moet een hashtable zijn (@{ ... }).")
        } elseif (-not $Config.Output.Contains('Path') -or [string]::IsNullOrWhiteSpace($Config.Output.Path)) {
            $fouten.Add("Output.Path ontbreekt of is leeg.")
        }
    }

    # Connection (optioneel): de timeouts
    if ($Config.Contains('Connection')) {
        if ($Config.Connection -isnot [hashtable]) {
            $fouten.Add("Connection moet een hashtable zijn (@{ ... }).")
        } else {
            foreach ($sleutel in @('OpenTimeoutSeconds', 'OperationTimeoutSeconds')) {
                if ($Config.Connection.Contains($sleutel)) {
                    $waarde = $Config.Connection[$sleutel]
                    if ($waarde -isnot [int] -or $waarde -lt 1 -or $waarde -gt 3600) {
                        $fouten.Add("Connection.$sleutel ($waarde) moet een geheel getal zijn tussen 1 en 3600.")
                    }
                }
            }
            if ($Config.Connection.Contains('ThrottleLimit')) {
                $drempel = $Config.Connection.ThrottleLimit
                if ($drempel -isnot [int] -or $drempel -lt 1 -or $drempel -gt 16) {
                    $fouten.Add("Connection.ThrottleLimit ($drempel) moet een geheel getal zijn tussen 1 en 16.")
                }
            }
        }
    }

    # Tools (optioneel): de map met externe programma's
    if ($Config.Contains('Tools')) {
        if ($Config.Tools -isnot [hashtable]) {
            $fouten.Add("Tools moet een hashtable zijn (@{ ... }).")
        } elseif ($Config.Tools.Contains('Path') -and ($Config.Tools.Path -isnot [string] -or [string]::IsNullOrWhiteSpace($Config.Tools.Path))) {
            $fouten.Add('Tools.Path moet het pad van een map zijn.')
        }
    }

    # Secrets (optioneel): als de sleutel er staat, moet de kluisnaam bruikbaar zijn.
    # Wildcards e.d. zijn niet toegelaten, omdat de SecretManagement-cmdlets die uitvouwen.
    if ($Config.Contains('Secrets')) {
        if ($Config.Secrets -isnot [hashtable]) {
            $fouten.Add("Secrets moet een hashtable zijn (@{ ... }).")
        } elseif ($Config.Secrets.Contains('VaultName') -and "$($Config.Secrets.VaultName)" -notmatch '^[A-Za-z0-9._-]+$') {
            $fouten.Add("Secrets.VaultName ('$($Config.Secrets.VaultName)') is geen geldige kluisnaam (enkel letters, cijfers, punt, koppelteken en underscore).")
        }
    }

    # SpoorAccount (optioneel): als de sleutel er staat, moet de naam bruikbaar zijn als deel van
    # een padpatroon (*\Users\<naam>\*, zie Invoke-SpoorComputerAnalysis). Een lokale accountnaam
    # bevat sowieso geen \, /, * of ?, dus die komen hier niet voor.
    if ($Config.Contains('SpoorAccount')) {
        if ($Config.SpoorAccount -isnot [hashtable]) {
            $fouten.Add("SpoorAccount moet een hashtable zijn (@{ ... }).")
        } elseif ($Config.SpoorAccount.Contains('Name') -and [string]::IsNullOrWhiteSpace("$($Config.SpoorAccount.Name)")) {
            $fouten.Add('SpoorAccount.Name mag niet leeg zijn.')
        }
    }

    # AllowedPorts (optioneel): alle poorten moeten gehele getallen van 1 t/m 65535 zijn
    if ($Config.Contains('AllowedPorts') -and $null -ne $Config.AllowedPorts) {
        if ($Config.AllowedPorts -isnot [hashtable]) {
            $fouten.Add("AllowedPorts moet een hashtable zijn (@{ ... }).")
        } else {
            $alleOpgegevenPoorten = [System.Collections.Generic.List[object]]::new()
            if ($Config.AllowedPorts.Contains('Global')) {
                foreach ($poort in @($Config.AllowedPorts.Global)) { $alleOpgegevenPoorten.Add($poort) }
            }
            if ($Config.AllowedPorts.Contains('PerProcess')) {
                foreach ($proces in $Config.AllowedPorts.PerProcess.Keys) {
                    foreach ($poort in @($Config.AllowedPorts.PerProcess[$proces])) { $alleOpgegevenPoorten.Add($poort) }
                }
            }
            foreach ($poort in $alleOpgegevenPoorten) {
                if ($poort -isnot [int] -or $poort -lt 1 -or $poort -gt 65535) {
                    $fouten.Add("De poort '$poort' in AllowedPorts is geen geldig poortnummer (1 t/m 65535).")
                }
            }
        }
    }

    # Containment (optioneel, deel 11): hoe Invoke-SpoorContainment een pc isoleert
    if ($Config.Contains('Containment') -and $null -ne $Config.Containment) {
        $containment = $Config.Containment
        if ($containment -isnot [hashtable]) {
            $fouten.Add("Containment moet een hashtable zijn (@{ ... }).")
        } else {
            foreach ($sleutel in $containment.Keys) {
                if ($sleutel -notin @('AllowDhcp', 'ConfirmSeconds')) {
                    $fouten.Add("Containment kent de sleutel '$sleutel' niet. Beschikbaar: AllowDhcp, ConfirmSeconds.")
                }
            }
            if ($containment.Contains('AllowDhcp') -and $containment.AllowDhcp -isnot [bool]) {
                $fouten.Add("Containment.AllowDhcp moet `$true of `$false zijn.")
            }
            if ($containment.Contains('ConfirmSeconds')) {
                $waarde = $containment.ConfirmSeconds
                if ($waarde -isnot [int] -or $waarde -lt 10 -or $waarde -gt 3600) {
                    $fouten.Add("Containment.ConfirmSeconds ($waarde) moet een geheel getal zijn tussen 10 en 3600.")
                }
            }
        }
    }

    # Dynamisch opgevraagd, net als de collectors hieronder
    $beschikbareRegels = @(Get-SpoorRule)

    # Allowlist (optioneel)
    if ($Config.Contains('Allowlist') -and $null -ne $Config.Allowlist) {
        foreach ($fout in (Test-SpoorAllowlistDefinition -Allowlist $Config.Allowlist -RuleId @($beschikbareRegels | ForEach-Object { $_.Id }))) {
            $fouten.Add($fout)
        }
    }

    # TrustedPublishers (optioneel)
    if ($Config.Contains('TrustedPublishers')) {
        $ongeldig = @($Config.TrustedPublishers | Where-Object { $_ -isnot [string] -or [string]::IsNullOrWhiteSpace($_) })
        if ($Config.TrustedPublishers -isnot [array] -or $ongeldig.Count -gt 0) {
            $fouten.Add("TrustedPublishers moet een lijst met namen zijn, bv. @('Microsoft Corporation').")
        }
    }

    # Analysis (optioneel): de drempels voor het combineren van signalen
    if ($Config.Contains('Analysis')) {
        if ($Config.Analysis -isnot [hashtable]) {
            $fouten.Add("Analysis moet een hashtable zijn (@{ ... }).")
        } else {
            foreach ($sleutel in $Config.Analysis.Keys) {
                if ($sleutel -eq 'VirusTotal') {
                    # Apart behandeld hieronder: dit is een hashtable, geen geheel getal
                    continue
                }
                $waarde = $Config.Analysis[$sleutel]
                if ($sleutel -notin @('CriticalMinRules', 'WarningMinWeight')) {
                    $fouten.Add("Analysis kent de sleutel '$sleutel' niet. Beschikbaar: CriticalMinRules, WarningMinWeight, VirusTotal.")
                } elseif ($waarde -isnot [int] -or $waarde -lt 1 -or $waarde -gt 100) {
                    $fouten.Add("Analysis.$sleutel ($waarde) moet een geheel getal zijn tussen 1 en 100.")
                }
            }

            # Analysis.VirusTotal (optioneel, deel 10): hoe een VirusTotal-resultaat meeweegt
            if ($Config.Analysis.Contains('VirusTotal') -and $null -ne $Config.Analysis.VirusTotal) {
                $vtAnalyse = $Config.Analysis.VirusTotal
                if ($vtAnalyse -isnot [hashtable]) {
                    $fouten.Add("Analysis.VirusTotal moet een hashtable zijn (@{ ... }).")
                } else {
                    foreach ($sleutel in $vtAnalyse.Keys) {
                        $waarde = $vtAnalyse[$sleutel]
                        if ($sleutel -notin @('MaliciousThreshold', 'MaliciousWeight', 'LowDetectionWeight')) {
                            $fouten.Add("Analysis.VirusTotal kent de sleutel '$sleutel' niet. Beschikbaar: MaliciousThreshold, MaliciousWeight, LowDetectionWeight.")
                        } elseif ($waarde -isnot [int] -or $waarde -lt 0 -or $waarde -gt 100) {
                            $fouten.Add("Analysis.VirusTotal.$sleutel ($waarde) moet een geheel getal zijn tussen 0 en 100.")
                        }
                    }
                }
            }
        }
    }

    # VirusTotal (optioneel, deel 10): de API-sleutel ZELF staat hier nooit in, enkel de naam
    # van de omgevingsvariabele (ApiKeyEnvVar) waarin ze staat.
    if ($Config.Contains('VirusTotal') -and $null -ne $Config.VirusTotal) {
        $vt = $Config.VirusTotal
        if ($vt -isnot [hashtable]) {
            $fouten.Add("VirusTotal moet een hashtable zijn (@{ ... }).")
        } else {
            if ($vt.Contains('Enabled') -and $vt.Enabled -isnot [bool]) {
                $fouten.Add("VirusTotal.Enabled moet `$true of `$false zijn.")
            }
            if ($vt.Contains('ApiKeyEnvVar') -and [string]::IsNullOrWhiteSpace("$($vt.ApiKeyEnvVar)")) {
                $fouten.Add("VirusTotal.ApiKeyEnvVar mag niet leeg zijn.")
            }
            foreach ($sleutel in @('RequestsPerMinute', 'DailyLimit')) {
                if ($vt.Contains($sleutel)) {
                    $waarde = $vt[$sleutel]
                    if ($waarde -isnot [int] -or $waarde -lt 1 -or $waarde -gt 100000) {
                        $fouten.Add("VirusTotal.$sleutel ($waarde) moet een geheel getal zijn tussen 1 en 100000.")
                    }
                }
            }
            foreach ($sleutel in @('CacheDays', 'NotFoundCacheDays')) {
                if ($vt.Contains($sleutel)) {
                    $waarde = $vt[$sleutel]
                    if ($waarde -isnot [int] -or $waarde -lt 0 -or $waarde -gt 365) {
                        $fouten.Add("VirusTotal.$sleutel ($waarde) moet een geheel getal zijn tussen 0 en 365.")
                    }
                }
            }
            if ($vt.Contains('TimeoutSeconds')) {
                $waarde = $vt.TimeoutSeconds
                if ($waarde -isnot [int] -or $waarde -lt 1 -or $waarde -gt 600) {
                    $fouten.Add("VirusTotal.TimeoutSeconds ($waarde) moet een geheel getal zijn tussen 1 en 600.")
                }
            }
        }
    }

    # Collectors.Enabled en Rules.Enabled: moeten arrays zijn (leeg toegelaten)
    if ($Config.Contains('Collectors')) {
        if ($Config.Collectors -isnot [hashtable]) {
            $fouten.Add("Collectors moet een hashtable zijn (@{ ... }).")
        } elseif (-not $Config.Collectors.Contains('Enabled') -or $Config.Collectors.Enabled -isnot [array]) {
            $fouten.Add("Collectors.Enabled moet een array zijn (mag leeg zijn).")
        } else {
            # Bewust dynamisch opgevraagd en nergens hardcoded: een nieuwe map in Collectors/
            # wordt zo automatisch een geldige naam in de configuratie.
            $beschikbareCollectors = @(Get-SpoorCollector)
            $collectorNamen = @($beschikbareCollectors | ForEach-Object { $_.Name })
            foreach ($naam in $Config.Collectors.Enabled) {
                if ($naam -notin $collectorNamen) {
                    $fouten.Add("De collector '$naam' in Collectors.Enabled bestaat niet. Beschikbare collectors: $($collectorNamen -join ', ').")
                }
            }

            if ($Config.Collectors.Contains('Options')) {
                if ($Config.Collectors.Options -isnot [hashtable]) {
                    $fouten.Add("Collectors.Options moet een hashtable zijn (@{ ... }).")
                } else {
                    foreach ($naam in $Config.Collectors.Options.Keys) {
                        $collector = $beschikbareCollectors | Where-Object { $_.Name -eq $naam }
                        $opties = $Config.Collectors.Options[$naam]
                        if ($null -eq $collector) {
                            $fouten.Add("Collectors.Options bevat de onbekende collector '$naam'. Beschikbare collectors: $($collectorNamen -join ', ').")
                        } elseif ($opties -isnot [hashtable]) {
                            $fouten.Add("Collectors.Options.$naam moet een hashtable zijn (@{ ... }).")
                        } else {
                            # Een tikfout in een optie zou anders stilzwijgend genegeerd worden
                            foreach ($optie in $opties.Keys) {
                                if (-not $collector.DefaultOptions.Contains($optie)) {
                                    $fouten.Add("De collector '$naam' kent de optie '$optie' niet. Beschikbare opties: $(@($collector.DefaultOptions.Keys | Sort-Object) -join ', ').")
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    if ($Config.Contains('Rules')) {
        if ($Config.Rules -isnot [hashtable]) {
            $fouten.Add("Rules moet een hashtable zijn (@{ ... }).")
        } elseif (-not $Config.Rules.Contains('Enabled') -or $Config.Rules.Enabled -isnot [array]) {
            $fouten.Add("Rules.Enabled moet een array zijn (mag leeg zijn).")
        } else {
            $regelNamen = @($beschikbareRegels | ForEach-Object { $_.Name })
            foreach ($naam in $Config.Rules.Enabled) {
                if ($naam -notin $regelNamen) {
                    $fouten.Add("De regel '$naam' in Rules.Enabled bestaat niet. Beschikbare regels: $($regelNamen -join ', ').")
                }
            }

            if ($Config.Rules.Contains('Options')) {
                if ($Config.Rules.Options -isnot [hashtable]) {
                    $fouten.Add("Rules.Options moet een hashtable zijn (@{ ... }).")
                } else {
                    foreach ($naam in $Config.Rules.Options.Keys) {
                        $regel = $beschikbareRegels | Where-Object { $_.Name -eq $naam }
                        $opties = $Config.Rules.Options[$naam]
                        if ($null -eq $regel) {
                            $fouten.Add("Rules.Options bevat de onbekende regel '$naam'. Beschikbare regels: $($regelNamen -join ', ').")
                        } elseif ($opties -isnot [hashtable]) {
                            $fouten.Add("Rules.Options.$naam moet een hashtable zijn (@{ ... }).")
                        } else {
                            foreach ($optie in $opties.Keys) {
                                if (-not $regel.DefaultOptions.Contains($optie)) {
                                    $fouten.Add("De regel '$naam' kent de optie '$optie' niet. Beschikbare opties: $(@($regel.DefaultOptions.Keys | Sort-Object) -join ', ').")
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    return [PSCustomObject]@{
        IsValid = ($fouten.Count -eq 0)
        Errors  = $fouten.ToArray()
    }
}
