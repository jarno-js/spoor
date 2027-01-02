function Test-SpoorPrerequisite {
    <#
    .SYNOPSIS
        Controleert of deze beheer-pc klaar is om te verzamelen.

    .DESCRIPTION
        Doorloopt een vaste lijst van controles (PowerShell-versie, vereiste modules, de
        configuratie, het beheercertificaat, de secretkluis, de schrijfbaarheid van Output.Path,
        Autoruns, de VirusTotal-sleutel en adminrechten) en geeft er telkens ÉÉN typed resultaat
        voor terug (type 'Spoor.PrerequisiteResult', zie Spoor.Format.ps1xml): Name, Status
        (OK/Waarschuwing/Fout), Detail en Fix (wat de gebruiker moet doen).

        Een controle die niet van toepassing is (bv. de VirusTotal-sleutel als VirusTotal
        uitstaat, of Autoruns als de collector Autostarts niet ingeschakeld is) wordt gewoon
        NIET teruggegeven: elke regel die er wel is, is ook relevant.

        BELANGRIJK: geen enkele controle toont ooit een wachtwoord of API-sleutel. Van de
        VirusTotal-sleutel wordt enkel gecontroleerd OF ze gezet is (Test-Path-achtig), nooit
        wat ze is; de kluis zelf blijft potdicht (enkel of ze bestaat).

        Invoke-SpoorCollection roept deze functie zelf al aan vóór het verzamelen begint, en
        stopt met een duidelijke fout zodra één controle Status Fout heeft (zie
        -SkipPrerequisiteCheck om dat in tests over te slaan).

    .PARAMETER Config
        Een reeds ingelezen configuratie (hashtable), bv. via Get-SpoorConfig. Gebruik dit (in
        plaats van -ConfigPath) als de aanroeper de configuratie al geladen heeft, zodat ze niet
        een tweede keer van schijf gelezen wordt.

    .PARAMETER ConfigPath
        Optioneel pad naar het configuratiebestand. Zie Get-SpoorConfig voor de zoekvolgorde.
        Wordt genegeerd als -Config gebruikt wordt.

    .PARAMETER Local
        Geeft aan dat er met -Local (op deze pc zelf) verzameld gaat worden. Enkel dan is de
        controle op adminrechten relevant (bij een externe pc zeggen de rechten van DEZE sessie
        niets over wat daar kan); en enkel DAN worden de modules SecretManagement/SecretStore/
        ThreadJob, het beheercertificaat en de secretkluis NIET gecontroleerd, want -Local haalt
        nooit een credential van een andere pc op en gebruikt nooit thread jobs (zie
        Invoke-SpoorCollection.ps1) — die controles zouden een lokale run dan enkel onnodig
        blokkeren op infrastructuur die er niets mee te maken heeft.

    .EXAMPLE
        Test-SpoorPrerequisite

        Controleert met de configuratie die normaal gevonden zou worden.

    .EXAMPLE
        Test-SpoorPrerequisite -Config $config -Local | Where-Object Status -ne 'OK'

        Toont enkel de controles die aandacht vragen.
    #>
    [CmdletBinding(DefaultParameterSetName = 'ByPath')]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory, ParameterSetName = 'ByConfig')]
        [ValidateNotNull()]
        [hashtable]
        $Config,

        [Parameter(ParameterSetName = 'ByPath')]
        [string]
        $ConfigPath,

        [Parameter()]
        [switch]
        $Local
    )

    $resultaten = [System.Collections.Generic.List[PSCustomObject]]::new()
    function Add-Resultaat {
        param($Name, $Status, $Detail, $Fix = '')
        $item = [PSCustomObject]@{ Name = $Name; Status = $Status; Detail = $Detail; Fix = $Fix }
        $item.PSObject.TypeNames.Insert(0, 'Spoor.PrerequisiteResult')
        $resultaten.Add($item)
        # Eén regel per controle: zonder dit heeft een lange reeks controles (bv. via de GUI,
        # Start-SpoorGuiAction) niets te tonen tot de HELE functie klaar is. Write-SpoorLog
        # schrijft Info altijd ook via Write-Information (zie Write-SpoorLog.ps1), dus dit
        # verandert niets aan wat deze functie teruggeeft, enkel wat onderweg zichtbaar is.
        #
        # Eenvoudige, stapsgewijze opbouw (geen geneste "$(if (...) {...})" in de string zelf)
        # EN een try/catch rond de aanroep: deze regel is een ZUIVERE voortgangsmelding en mag
        # de ECHTE controle (hierboven al in $resultaten gezet) nooit laten mislukken, wat de
        # oorzaak van een eventuele fout hier ook is.
        try {
            $voortgangsBericht = "$Name" + ': ' + "$Status"
            if ($Detail) {
                $voortgangsBericht = $voortgangsBericht + ' - ' + "$Detail"
            }
            Write-SpoorLog -Message $voortgangsBericht -Level 'Info' -Component 'Prerequisite'
        } catch {
            # Bewust niet verder dan Verbose: een mislukte voortgangsregel mag de controle zelf
            # niet raken (zie hierboven), maar mag ook niet helemaal spoorloos verdwijnen.
            Write-Verbose -Message "Spoor: voortgangsregel voor '$Name' kon niet gelogd worden: $($_.Exception.Message)"
        }
    }

    # 1. PowerShell-versie. De moduleversie zelf vereist al 7.2 (zie Spoor.psd1); deze controle
    # bestaat vooral voor wie het startscript van buiten de module aanroept, vóór de module
    # al geladen is.
    $psVersie = $PSVersionTable.PSVersion
    if ($psVersie.Major -ge 7 -and ($psVersie.Major -gt 7 -or $psVersie.Minor -ge 2)) {
        Add-Resultaat -Name 'PowerShell-versie' -Status 'OK' -Detail "PowerShell $psVersie."
    } else {
        Add-Resultaat -Name 'PowerShell-versie' -Status 'Fout' -Detail "PowerShell $psVersie, Spoor vereist minstens 7.2." -Fix 'Installeer PowerShell 7.2 of hoger (https://aka.ms/powershell) en start deze sessie opnieuw op.'
    }

    # 2. Vereiste modules. Microsoft.PowerShell.ThreadJob levert Start-ThreadJob, nodig voor
    # parallel verzamelen (zie Invoke-SpoorParallelCollection); SecretManagement/SecretStore
    # zijn nodig om een credential van een ANDERE pc uit de kluis te halen. Bij -Local raakt
    # Invoke-SpoorCollection geen van beide aan (één pc, geen remoting, geen kluis nodig; zie
    # Invoke-SpoorCollection.ps1), dus zouden deze controles een lokale run enkel onnodig
    # blokkeren op infrastructuur die er niets mee te maken heeft.
    if (-not $Local) {
        $vereisteModules = @(
            @{ Naam = 'Microsoft.PowerShell.SecretManagement'; MinimumVersie = [version]'1.1.2' }
            @{ Naam = 'Microsoft.PowerShell.SecretStore'; MinimumVersie = [version]'1.0.6' }
            @{ Naam = 'Microsoft.PowerShell.ThreadJob'; MinimumVersie = [version]'2.0.0' }
        )
        foreach ($module in $vereisteModules) {
            $gevonden = Get-Module -ListAvailable -Name $module.Naam -ErrorAction SilentlyContinue |
                Sort-Object -Property Version -Descending | Select-Object -First 1
            if ($null -eq $gevonden) {
                Add-Resultaat -Name "Module: $($module.Naam)" -Status 'Fout' -Detail 'Niet geïnstalleerd.' -Fix "Install-Module $($module.Naam) -Scope CurrentUser"
            } elseif ($gevonden.Version -lt $module.MinimumVersie) {
                Add-Resultaat -Name "Module: $($module.Naam)" -Status 'Waarschuwing' -Detail "Versie $($gevonden.Version) geïnstalleerd, minstens $($module.MinimumVersie) aangeraden." -Fix "Update-Module $($module.Naam) -Scope CurrentUser"
            } else {
                Add-Resultaat -Name "Module: $($module.Naam)" -Status 'OK' -Detail "Versie $($gevonden.Version)."
            }
        }
    }

    # 3. De configuratie zelf. Zonder geldige configuratie hebben de meeste andere controles
    # (kluis, certificaat, Output.Path, Autoruns, VirusTotal) geen betrouwbaar antwoord: die
    # worden dan overgeslagen in plaats van op giswerk gebaseerd te zijn.
    $effectieveConfig = $null
    if ($PSCmdlet.ParameterSetName -eq 'ByConfig') {
        $validatie = Test-SpoorConfig -Config $Config
        if ($validatie.IsValid) {
            $effectieveConfig = $Config
            Add-Resultaat -Name 'Configuratie' -Status 'OK' -Detail 'Geldig.'
        } else {
            Add-Resultaat -Name 'Configuratie' -Status 'Fout' -Detail ($validatie.Errors -join ' ') -Fix 'Herstel de configuratie, zie Detail voor de concrete fout(en).'
        }
    } else {
        try {
            $effectieveConfig = Get-SpoorConfig -Path $ConfigPath
            Add-Resultaat -Name 'Configuratie' -Status 'OK' -Detail 'Geldig.'
        } catch {
            Add-Resultaat -Name 'Configuratie' -Status 'Fout' -Detail $_.Exception.Message -Fix 'Herstel de configuratie, zie Detail voor de concrete fout(en), of geef -ConfigPath/-Config op.'
        }
    }

    if ($null -ne $effectieveConfig) {
        # 4. Beheercertificaat en 5. Secretkluis: allebei enkel nodig om een credential van een
        # ANDERE pc te ontsleutelen/bewaren. Bij -Local gebeurt dat niet (zie punt 2 hierboven).
        if (-not $Local) {
            # Beheercertificaat (enkel voor de omgeving Workgroup voorzien; andere omgevingen
            # slaan deze controle over in plaats van een niet-bestaande operatie te forceren).
            try {
                $certificaatCommand = Get-SpoorEnvironmentCommand -Environment $effectieveConfig.Environment -Operation 'GetManagementCertificate'
                # -WhatIf: dit is een CONTROLE, geen aanmaak. Zonder -WhatIf zou een ontbrekend of
                # verlopen certificaat hier stilletjes al (opnieuw) aangemaakt worden, wat een
                # "Test-"-functie niet hoort te doen; een al-geldig certificaat wordt sowieso gewoon
                # teruggegeven (de aanmaak zit enkel in het ShouldProcess-blok, zie de functie zelf).
                $certificaat = & $certificaatCommand -WhatIf
                if ($null -eq $certificaat) {
                    Add-Resultaat -Name 'Beheercertificaat' -Status 'Fout' -Detail "Geen certificaat gevonden (FriendlyName 'Spoor Management Encryption')." -Fix 'Voer een eerste Invoke-SpoorCollection uit (dat maakt het certificaat automatisch aan), of roep de aanmaakfunctie van de omgeving zelf aan.'
                } elseif ($certificaat.NotAfter -lt (Get-Date).AddDays(30)) {
                    Add-Resultaat -Name 'Beheercertificaat' -Status 'Waarschuwing' -Detail "Verloopt op $($certificaat.NotAfter) (binnen 30 dagen)." -Fix 'Voer Invoke-SpoorCollection opnieuw uit vóór die datum: een verlopend certificaat wordt dan automatisch vernieuwd.'
                } else {
                    Add-Resultaat -Name 'Beheercertificaat' -Status 'OK' -Detail "Geldig tot $($certificaat.NotAfter)."
                }
            } catch {
                Add-Resultaat -Name 'Beheercertificaat' -Status 'Waarschuwing' -Detail "Niet te controleren voor omgeving '$($effectieveConfig.Environment)': $($_.Exception.Message)"
            }

            # Secretkluis. Zonder de module SecretManagement bestaat Get-SecretVault niet: dat is
            # dan al apart gemeld bij de modulecontrole hierboven, dus hier enkel kort doorverwijzen
            # in plaats van PowerShell's eigen "term niet herkend"-fout te laten doorsijpelen.
            try {
                $kluisNaamCommand = Get-SpoorEnvironmentCommand -Environment $effectieveConfig.Environment -Operation 'GetVaultName'
                $kluisNaam = & $kluisNaamCommand -Config $effectieveConfig
                if ($null -eq (Get-Command -Name 'Get-SecretVault' -ErrorAction SilentlyContinue)) {
                    Add-Resultaat -Name "Secretkluis '$kluisNaam'" -Status 'Fout' -Detail 'Niet te controleren: de module Microsoft.PowerShell.SecretManagement ontbreekt (zie hierboven).' -Fix 'Installeer eerst de ontbrekende module(s), zie hierboven.'
                } else {
                    $kluis = Get-SecretVault -Name $kluisNaam -ErrorAction SilentlyContinue
                    if ($null -eq $kluis) {
                        Add-Resultaat -Name "Secretkluis '$kluisNaam'" -Status 'Fout' -Detail 'Bestaat nog niet.' -Fix "Initialize-SpoorWorkgroupVault -Config `$config (of de overeenkomstige functie van de omgeving)."
                    } else {
                        Add-Resultaat -Name "Secretkluis '$kluisNaam'" -Status 'OK' -Detail "Geregistreerd (module $($kluis.ModuleName))."
                    }
                }
            } catch {
                Add-Resultaat -Name 'Secretkluis' -Status 'Waarschuwing' -Detail "Niet te controleren voor omgeving '$($effectieveConfig.Environment)': $($_.Exception.Message)"
            }
        }

        # 6. Output.Path schrijfbaar: een echte schrijftest, want 'de map bestaat' zegt niets
        # over rechten (bv. een map die enkel-lezen staat voor dit account).
        $uitvoerPad = $effectieveConfig.Output.Path
        try {
            New-Item -ItemType Directory -Path $uitvoerPad -Force -ErrorAction Stop | Out-Null
            $testBestand = Join-Path -Path $uitvoerPad -ChildPath ".spoor-schrijftest-$([guid]::NewGuid()).tmp"
            [System.IO.File]::WriteAllText($testBestand, 'test')
            Remove-Item -LiteralPath $testBestand -Force -ErrorAction Stop
            Add-Resultaat -Name 'Output.Path schrijfbaar' -Status 'OK' -Detail $uitvoerPad
        } catch {
            Add-Resultaat -Name 'Output.Path schrijfbaar' -Status 'Fout' -Detail "$($uitvoerPad): $($_.Exception.Message)" -Fix 'Geef dit account schrijfrechten op die map, of wijzig Output.Path in de configuratie.'
        }

        # 7. Externe hulpprogramma's (bv. Autoruns): generiek, net als de rest van de kern —
        # geen enkele collector wordt hier bij naam genoemd. Een collector-optie 'Mode' met
        # waarde 'Autoruns' is de afspraak waarmee een collector zegt dat haar optionele
        # hulpprogramma('s) voor DEZE run verplicht zijn (zie Collectors/Autostarts/Collect.ps1
        # voor de enige collector die dat vandaag gebruikt): zonder die waarde blijven
        # OptionalTools gewoon optioneel, en wordt hier dus niets over gemeld.
        foreach ($collectorDef in (Get-SpoorCollector | Where-Object { $_.Name -in @($effectieveConfig.Collectors.Enabled) })) {
            $opties = Get-SpoorCollectorOption -Collector $collectorDef -Config $effectieveConfig
            if (-not ($opties.Contains('Mode') -and $opties.Mode -eq 'Autoruns')) {
                continue
            }
            foreach ($toolNaam in (@($collectorDef.RequiredTools) + @($collectorDef.OptionalTools) | Select-Object -Unique)) {
                $tool = Get-SpoorTool -Name $toolNaam -Path $effectieveConfig.Tools.Path
                if ($tool.IsUsable) {
                    Add-Resultaat -Name "Hulpprogramma: $toolNaam" -Status 'OK' -Detail "Aanwezig en geldig ondertekend door Microsoft ($($tool.Path))."
                } else {
                    Add-Resultaat -Name "Hulpprogramma: $toolNaam" -Status 'Fout' -Detail $tool.Message -Fix 'Installeer het ontbrekende hulpprogramma met Install-SpoorTool, of kies een andere Mode voor deze collector.'
                }
            }
        }

        # 8. VirusTotal-sleutel: enkel relevant als VirusTotal effectief ingeschakeld is. Enkel
        # OF ze gezet is wordt gecontroleerd, nooit de waarde zelf (zie de beschrijving hierboven).
        if ($effectieveConfig.Contains('VirusTotal') -and $null -ne $effectieveConfig.VirusTotal -and $effectieveConfig.VirusTotal.Contains('Enabled') -and $effectieveConfig.VirusTotal.Enabled) {
            $sleutelGezet = $null -ne (Get-SpoorVirusTotalApiKey -Config $effectieveConfig)
            $envNaam = 'SPOOR_VT_APIKEY'
            if ($effectieveConfig.VirusTotal.Contains('ApiKeyEnvVar') -and $effectieveConfig.VirusTotal.ApiKeyEnvVar) {
                $envNaam = $effectieveConfig.VirusTotal.ApiKeyEnvVar
            }
            if ($sleutelGezet) {
                Add-Resultaat -Name 'VirusTotal-sleutel' -Status 'OK' -Detail "Omgevingsvariabele '$envNaam' is gezet."
            } else {
                Add-Resultaat -Name 'VirusTotal-sleutel' -Status 'Waarschuwing' -Detail "VirusTotal.Enabled staat aan, maar de omgevingsvariabele '$envNaam' is niet gezet." -Fix "Zet de omgevingsvariabele '$envNaam' met je VirusTotal-API-sleutel, of zet VirusTotal.Enabled op `$false."
            }
        }
    }

    # 9. Administrator: enkel relevant bij -Local, want de rechten van DEZE sessie zeggen niets
    # over wat op een externe pc kan (daar gelden de rechten van het account waarmee verbonden
    # wordt, zie Get-SpoorWorkgroupCredential).
    if ($Local) {
        if (Test-SpoorAdministrator) {
            Add-Resultaat -Name 'Administrator' -Status 'OK' -Detail 'Deze sessie draait als administrator.'
        } else {
            Add-Resultaat -Name 'Administrator' -Status 'Waarschuwing' -Detail 'Deze sessie draait niet als administrator.' -Fix 'Start PowerShell als administrator voor volledige, lokale verzameling (sommige collectors, zoals Autostarts en de Security-eventlog, geven anders onvolledige gegevens).'
        }
    }

    return $resultaten.ToArray()
}
