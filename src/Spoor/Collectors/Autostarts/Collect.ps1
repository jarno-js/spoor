<#
.SYNOPSIS
    Collector C2: alles wat automatisch start.

.DESCRIPTION
    Wie een pc overneemt, wil dat zijn programma ook na een herstart nog draait, en moet het dus
    ergens laten starten. Draait op de doel-pc in Windows PowerShell 5.1, standalone.

    Twee manieren, met HETZELFDE uitvoerformaat:
    - Autoruns: autorunsc64.exe van Sysinternals, dat tientallen plaatsen kent;
    - Builtin: enkel ingebouwde commando's, voor diensten, geplande taken, Run/RunOnce en de
      Startup-mappen. Beperkter: een dienst in svchost.exe toont bv. enkel svchost.exe en niet
      de DLL, en een Run-waarde die via Taakbeheer uitgezet is, staat toch op Enabled.

.PARAMETER Options
    Mode: 'Auto', 'Autoruns' of 'Builtin'. ToolPaths wordt door Spoor ingevuld.

.EXAMPLE
    .\Collect.ps1 -Options @{ Mode = 'Builtin' }
#>
[CmdletBinding()]
param(
    [hashtable]
    $Options
)

if ($null -eq $Options) {
    $Options = @{}
}
$modus = 'Auto'
if ($Options['Mode']) {
    $modus = $Options['Mode']
}
if ($modus -notin @('Auto', 'Autoruns', 'Builtin')) {
    throw "Onbekende Mode '$modus'. Kies Auto, Autoruns of Builtin."
}

# Maakt van elk gevonden item hetzelfde object, in dezelfde volgorde, voor beide modi
function ConvertTo-Autostart {
    param([hashtable]$Veld)

    $entry = "$($Veld['Entry'])"
    # Windows maakt per aangemelde gebruiker een kopie van sommige diensten, met bij ELKE
    # aanmelding een ander achtervoegsel (CDPUserSvc_107fc0). In de sleutel wordt dat '_*',
    # anders lijken al die diensten na elke herstart verdwenen en nieuw. Entry zelf blijft echt.
    $sleutelNaam = $entry
    if ($Veld['Category'] -eq 'Services' -and $entry -match '^(.+)_[0-9a-f]{3,16}$') {
        $sleutelNaam = "$($Matches[1])_*"
    }

    [PSCustomObject]@{
        Source          = $Veld['Source']
        Category        = $Veld['Category']
        Location        = $Veld['Location']
        Entry           = $entry
        Enabled         = [bool]$Veld['Enabled']
        ImagePath       = $Veld['ImagePath']
        LaunchString    = $Veld['LaunchString']
        Description     = $Veld['Description']
        Publisher       = $Veld['Publisher']
        SignatureStatus = $Veld['SignatureStatus']
        Signer          = $Veld['Signer']
        Sha256          = $Veld['Sha256']
        LastModified    = $Veld['LastModified']
        Key             = ('{0}|{1}|{2}' -f $Veld['Category'], $Veld['Location'], $sleutelNaam).ToLowerInvariant()
        Error           = $Veld['Error']
    }
}

# ------------------------------------------------------------------ Autoruns

function Get-AutorunsItem {
    param([string]$Programma)

    # In de map van de tool zelf: op een doel-pc is dat de tijdelijke map die Spoor achteraf
    # verwijdert, dus ook als hier iets misloopt blijft er niets achter
    $csv = Join-Path -Path (Split-Path -Path $Programma -Parent) -ChildPath "autoruns-$([guid]::NewGuid()).csv"

    # -accepteula schrijft een registersleutel. Bestond die nog niet, dan zetten we het register
    # achteraf terug zoals het was: een collector laat niets achter.
    $eulaOuder = 'HKCU:\Software\Sysinternals'
    $eulaSleutel = "$eulaOuder\Autoruns"
    $hadOuder = Test-Path -LiteralPath $eulaOuder
    $hadSleutel = Test-Path -LiteralPath $eulaSleutel

    try {
        # -a * alle plaatsen, -c CSV, -h hashes, -s handtekeningen controleren
        # -t tijdstippen in UTC met een vast formaat (anders volgens de landinstelling van de pc)
        # *  (achteraan) alle gebruikers. Vanop afstand draait dit als het Spoor-account: zonder
        #    de * zouden net de autostarts van de echte gebruiker van de pc ontbreken.
        $uitvoer = & $Programma '-accepteula' '-nobanner' '-a' '*' '-c' '-h' '-s' '-t' '-o' $csv '*' 2>&1
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $csv)) {
            throw "autorunsc stopte met code $LASTEXITCODE zonder bruikbare uitvoer: $($uitvoer | Select-Object -First 1)"
        }

        # autorunsc schrijft UTF-16 naar de console, maar met -o (gemeten met versie 14.31)
        # gewone ANSI-tekst zonder BOM. Met de verkeerde encoding wordt elke kolomnaam onleesbaar
        # en krijg je 0 items ZONDER foutmelding. Daarom kijken we naar de eerste bytes in plaats
        # van iets te veronderstellen; een andere versie mag dus gerust weer UTF-16 schrijven.
        $bytes = [System.IO.File]::ReadAllBytes($csv)
        if ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) {
            $tekst = [System.Text.Encoding]::Unicode.GetString($bytes, 2, $bytes.Length - 2)
        } elseif ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
            $tekst = [System.Text.Encoding]::UTF8.GetString($bytes, 3, $bytes.Length - 3)
        } elseif ($bytes.Length -ge 2 -and $bytes[1] -eq 0) {
            # Gewone letters in UTF-16 hebben telkens een nul als tweede byte
            $tekst = [System.Text.Encoding]::Unicode.GetString($bytes)
        } else {
            # 0 = de ANSI-codepagina van deze Windows. Niet 'Default': dat is in PowerShell 7 UTF-8.
            $tekst = [System.Text.Encoding]::GetEncoding(0).GetString($bytes)
        }
    } finally {
        Remove-Item -LiteralPath $csv -Force -ErrorAction SilentlyContinue
        if (-not $hadSleutel -and (Test-Path -LiteralPath $eulaSleutel)) {
            Remove-Item -LiteralPath $eulaSleutel -Force -ErrorAction SilentlyContinue
        }
        if (-not $hadOuder -and (Test-Path -LiteralPath $eulaOuder) -and -not (Get-ChildItem -LiteralPath $eulaOuder)) {
            Remove-Item -LiteralPath $eulaOuder -Force -ErrorAction SilentlyContinue
        }
    }

    $rijen = @($tekst | ConvertFrom-Csv)
    if ($rijen.Count -eq 0 -or $null -eq $rijen[0].PSObject.Properties['Entry Location']) {
        throw 'De uitvoer van autorunsc heeft een onbekend formaat.'
    }

    $sids = @{}
    foreach ($rij in $rijen) {
        # Rijen zonder Entry zijn enkel tussentitels (een plaats waar autorunsc gezocht heeft)
        if (-not $rij.Entry) {
            continue
        }

        $locatie = $rij.'Entry Location'
        $naam = $rij.Entry
        $categorie = $rij.Category -replace ' ', ''

        # HKCU betekent voor elke gebruiker iets anders. Met de SID erin blijven de items van
        # twee gebruikers verschillend, en is de plaats dezelfde als in Builtin.
        if ($locatie -match '^HKCU\\(.*)$' -and $rij.Profile) {
            $rest = $Matches[1]
            if (-not $sids.ContainsKey($rij.Profile)) {
                $sids[$rij.Profile] = $rij.Profile
                try {
                    $account = New-Object -TypeName System.Security.Principal.NTAccount -ArgumentList $rij.Profile
                    $sids[$rij.Profile] = $account.Translate([System.Security.Principal.SecurityIdentifier]).Value
                } catch {
                    Write-Verbose "Geen SID gevonden voor $($rij.Profile)"
                }
            }
            $locatie = "HKU\$($sids[$rij.Profile])\$rest"
        }
        if ($categorie -eq 'ScheduledTasks' -and $naam -match '^(.*\\)([^\\]+)$') {
            $locatie = $Matches[1]
            $naam = $Matches[2]
        }

        $fout = $null
        $pad = $rij.'Image Path'
        if ($pad -match '^File not found: (.*)$') {
            $pad = $Matches[1]
            $fout = 'Het bestand bestaat niet'
        }

        # Signer ziet eruit als '(Verified) Naam' of '(Not verified) Naam'. Een naam die niet
        # bewezen is, hoort niet bij Signer: die kan iedereen in zijn bestand zetten.
        $status = $null
        $ondertekenaar = $null
        if ($rij.Signer -match '^\(Verified\) (.*)$') {
            $status = 'Valid'
            $ondertekenaar = $Matches[1]
        } elseif ($rij.'SHA-256') {
            $status = 'NotVerified'
        }

        $gewijzigd = $null
        $tijd = [datetime]::MinValue
        $stijl = [System.Globalization.DateTimeStyles]'AssumeUniversal, AdjustToUniversal'
        if ([datetime]::TryParseExact($rij.Time, 'yyyyMMdd-HHmmss', [System.Globalization.CultureInfo]::InvariantCulture, $stijl, [ref]$tijd)) {
            $gewijzigd = $tijd.ToString('o')
        }

        ConvertTo-Autostart -Veld @{
            Source          = 'Autoruns'
            Category        = $categorie
            Location        = $locatie
            Entry           = $naam
            Enabled         = $rij.Enabled -eq 'enabled'
            ImagePath       = $pad
            LaunchString    = $rij.'Launch String'
            Description     = $rij.Description
            Publisher       = $rij.Company -replace '^(\((Not )?Verified\)\s*)+', ''
            SignatureStatus = $status
            Signer          = $ondertekenaar
            Sha256          = $rij.'SHA-256'
            LastModified    = $gewijzigd
            Error           = $fout
        }
    }
}

# ------------------------------------------------------------------ Builtin

# Haalt het programma uit een commandoregel. Dat is lastiger dan het lijkt, want aanhalings-
# tekens zijn niet verplicht: 'C:\Program Files\App\a.exe -x' is geldig.
function Get-CommandPath {
    param([string]$CommandLine)

    $regel = [System.Environment]::ExpandEnvironmentVariables("$CommandLine").Trim()
    # Schrijfwijzen die Windows intern voor diensten gebruikt
    $regel = $regel -replace '^\\\?\?\\', '' -replace '^\\SystemRoot\\', "$env:SystemRoot\" -replace '^system32\\', "$env:SystemRoot\System32\"
    if (-not $regel) {
        return $null
    }

    # 1. Tussen aanhalingstekens: ondubbelzinnig
    if ($regel -match '^"([^"]+)"') {
        $kandidaten = @($Matches[1])
    } else {
        # 2. Zonder: zoals Windows zelf zoekt. Eerst tot de eerste spatie, dan tot de tweede...
        #    Het eerste bestaande bestand wint. Staat er dus een C:\Program.exe, dan is dat ook
        #    echt wat Windows start, en net dat moet een onderzoeker zien.
        $woorden = $regel -split ' '
        $kandidaten = for ($i = 0; $i -lt $woorden.Count; $i++) {
            $woorden[0..$i] -join ' '
        }
    }

    foreach ($kandidaat in $kandidaten) {
        foreach ($poging in @($kandidaat, "$kandidaat.exe")) {
            if ($poging -match '[\\/]') {
                if ([System.IO.File]::Exists($poging)) {
                    return $poging
                }
            } else {
                # Enkel een naam (notepad.exe): zoeken in de gewone mappen
                foreach ($map in @("$env:SystemRoot\System32", $env:SystemRoot) + @("$env:Path" -split ';' | Where-Object { $_ })) {
                    $volledig = "$($map.TrimEnd('\'))\$poging"
                    if ([System.IO.File]::Exists($volledig)) {
                        return $volledig
                    }
                }
            }
        }
    }

    # 3. Het bestand bestaat niet (meer): tot en met een bekende extensie, en anders het eerste woord
    if ($regel -match '^"([^"]+)"' -or $regel -match '^(.+?\.(exe|dll|sys|com|bat|cmd|vbs|js|ps1|scr|msi))(\s|$)') {
        return $Matches[1]
    }
    return ($regel -split ' ')[0]
}

# Per uniek pad maar een keer hashen: veel diensten delen svchost.exe (zie collector C1)
$bestandsCache = @{}
function Get-FileDetail {
    param([string]$Path)

    if (-not $bestandsCache.ContainsKey($Path)) {
        $detail = @{ Publisher = $null; SignatureStatus = $null; Signer = $null; Sha256 = $null; LastModified = $null; Error = $null }
        try {
            $bestand = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
            $detail.LastModified = $bestand.LastWriteTimeUtc.ToString('o')
            $detail.Publisher = $bestand.VersionInfo.CompanyName
            $detail.Sha256 = (Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash
            $handtekening = Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction Stop
            $detail.SignatureStatus = "$($handtekening.Status)"
            if ($null -ne $handtekening.SignerCertificate) {
                $detail.Signer = $handtekening.SignerCertificate.GetNameInfo([System.Security.Cryptography.X509Certificates.X509NameType]::SimpleName, $false)
            }
        } catch {
            $detail.Error = $_.Exception.Message
        }
        $bestandsCache[$Path] = $detail
    }
    return $bestandsCache[$Path]
}

function New-BuiltinItem {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Maakt enkel een object in het geheugen.')]
    param([string]$Category, [string]$Location, [string]$Entry, [bool]$Enabled, [string]$LaunchString, [string]$Description, [string]$ImagePath)

    if (-not $ImagePath) {
        $ImagePath = Get-CommandPath -CommandLine $LaunchString
    }
    $veld = @{}
    if ($ImagePath) {
        $veld = (Get-FileDetail -Path $ImagePath).Clone()
    }
    $veld.Source = 'Builtin'
    $veld.Category = $Category
    $veld.Location = $Location
    $veld.Entry = $Entry
    $veld.Enabled = $Enabled
    $veld.ImagePath = $ImagePath
    $veld.LaunchString = $LaunchString
    $veld.Description = $Description
    ConvertTo-Autostart -Veld $veld
}

function Get-ServiceItem {
    foreach ($dienst in (Get-CimInstance -ClassName Win32_Service -ErrorAction Stop)) {
        $uitleg = '{0} (start: {1}, account: {2})' -f $dienst.DisplayName, $dienst.StartMode, $dienst.StartName
        New-BuiltinItem -Category 'Services' -Location 'HKLM\System\CurrentControlSet\Services' -Entry $dienst.Name -Enabled ($dienst.StartMode -ne 'Disabled') -LaunchString $dienst.PathName -Description $uitleg
    }
}

function Get-TaskItem {
    foreach ($taak in (Get-ScheduledTask -ErrorAction Stop)) {
        $uitleg = 'Auteur: {0}. {1}' -f $taak.Author, $taak.Description
        foreach ($actie in $taak.Actions) {
            # Een taak start een programma (Execute) of een COM-object (ClassId)
            $opdracht = ''
            $programma = ''
            if ($null -ne $actie.PSObject.Properties['Execute'] -and $actie.Execute) {
                $opdracht = ('{0} {1}' -f $actie.Execute, $actie.Arguments).Trim()
                # Execute staat apart van de argumenten, dus hier valt niets te raden
                $programma = Get-CommandPath -CommandLine ('"{0}"' -f $actie.Execute.Trim('"', ' '))
            } elseif ($null -ne $actie.PSObject.Properties['ClassId']) {
                $opdracht = ('COM {0} {1}' -f $actie.ClassId, $actie.Data).Trim()
            }
            $parameters = @{
                Category     = 'ScheduledTasks'
                Location     = $taak.TaskPath
                Entry        = $taak.TaskName
                Enabled      = "$($taak.State)" -ne 'Disabled'
                LaunchString = $opdracht
                Description  = $uitleg
                ImagePath    = $programma
            }
            if ($opdracht -like 'COM *') {
                # Geen programma: rechtstreeks, zodat er niet naar een bestand 'COM' gezocht wordt
                $parameters.Remove('ImagePath')
                $parameters.Source = 'Builtin'
                ConvertTo-Autostart -Veld $parameters
            } else {
                New-BuiltinItem @parameters
            }
        }
    }
}

function Get-RunKeyItem {
    $run = 'Microsoft\Windows\CurrentVersion'
    $plaatsen = @(
        "HKLM\SOFTWARE\$run\Run", "HKLM\SOFTWARE\$run\RunOnce"
        "HKLM\SOFTWARE\Wow6432Node\$run\Run", "HKLM\SOFTWARE\Wow6432Node\$run\RunOnce"
    )
    # Elke aangemelde gebruiker heeft zijn register geladen onder HKEY_USERS\<SID>. Wie niet
    # aangemeld is, ontbreekt: zijn register laden zou een wijziging op de doel-pc zijn.
    # -ErrorAction Continue: een geweigerde gebruiker geeft een fout, maar de rest gaat door.
    foreach ($hive in (Get-ChildItem -LiteralPath 'Registry::HKEY_USERS' -ErrorAction Continue)) {
        if ($hive.PSChildName -notlike '*_Classes') {
            $plaatsen += "HKU\$($hive.PSChildName)\Software\$run\Run", "HKU\$($hive.PSChildName)\Software\$run\RunOnce"
        }
    }

    foreach ($plaats in $plaatsen) {
        $pad = 'Registry::' + ($plaats -replace '^HKLM\\', 'HKEY_LOCAL_MACHINE\' -replace '^HKU\\', 'HKEY_USERS\')
        if (-not (Test-Path -LiteralPath $pad)) {
            continue
        }
        $sleutel = Get-Item -LiteralPath $pad -ErrorAction Stop
        foreach ($naam in $sleutel.GetValueNames()) {
            # Niet laten uitvouwen: in het bewijs hoort wat er letterlijk staat (%APPDATA%\x.exe)
            $waarde = "$($sleutel.GetValue($naam, '', 'DoNotExpandEnvironmentNames'))"
            New-BuiltinItem -Category 'Logon' -Location $plaats -Entry $naam -Enabled $true -LaunchString $waarde
        }
    }
}

function Get-StartupFolderItem {
    $mappen = @("$env:ProgramData\Microsoft\Windows\Start Menu\Programs\Startup")
    foreach ($gebruiker in (Get-ChildItem -LiteralPath "$env:SystemDrive\Users" -Directory -Force -ErrorAction Continue)) {
        $mappen += "$($gebruiker.FullName)\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup"
    }

    $shell = $null
    foreach ($map in $mappen) {
        if (-not (Test-Path -LiteralPath $map -ErrorAction SilentlyContinue)) {
            continue
        }
        foreach ($bestand in (Get-ChildItem -LiteralPath $map -File -Force -ErrorAction Continue)) {
            if ($bestand.Name -eq 'desktop.ini') {
                continue
            }
            $opdracht = $bestand.FullName
            $doel = $bestand.FullName
            if ($bestand.Extension -eq '.lnk') {
                # CreateShortcut opent een bestaande snelkoppeling; zonder Save() wijzigt er niets
                if ($null -eq $shell) {
                    $shell = New-Object -ComObject WScript.Shell
                }
                $snelkoppeling = $shell.CreateShortcut($bestand.FullName)
                if ($snelkoppeling.TargetPath) {
                    $doel = $snelkoppeling.TargetPath
                    $opdracht = ('"{0}" {1}' -f $doel, $snelkoppeling.Arguments).Trim()
                }
            }
            New-BuiltinItem -Category 'Logon' -Location $map -Entry $bestand.Name -Enabled $true -LaunchString $opdracht -ImagePath $doel
        }
    }
}

# ------------------------------------------------------------------ Uitvoeren

$programma = $null
if ($Options['ToolPaths']) {
    $programma = $Options['ToolPaths']['autorunsc64.exe']
}

$items = $null
if ($modus -eq 'Autoruns' -and -not $programma) {
    throw 'Mode is Autoruns, maar autorunsc64.exe is niet beschikbaar. Voer Install-SpoorTool -Name Autoruns uit op de beheer-pc.'
}
if ($modus -ne 'Builtin' -and $programma) {
    try {
        $items = @(Get-AutorunsItem -Programma $programma)
    } catch {
        if ($modus -eq 'Autoruns') {
            throw
        }
        # Bv. tegengehouden door de virusscanner. In Source is te zien dat Builtin gebruikt is.
        Write-Warning "Autoruns is mislukt, de ingebouwde methode wordt gebruikt: $($_.Exception.Message)"
    }
}

if ($null -ne $items) {
    $items
} else {
    foreach ($bron in @('Get-ServiceItem', 'Get-TaskItem', 'Get-RunKeyItem', 'Get-StartupFolderItem')) {
        try {
            & $bron
        } catch {
            # Een bron die mislukt, mag de andere niet tegenhouden. Wel een echte fout: de status
            # wordt zo 'Fout', en een onvolledige lijst wordt nooit met een baseline vergeleken.
            Write-Error -Message "${bron}: $($_.Exception.Message)"
        }
    }
}
