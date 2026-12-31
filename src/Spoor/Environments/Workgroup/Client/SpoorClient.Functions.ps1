#Requires -Version 5.1

<#
    Functies voor de eenmalige Spoor-onboarding op een doel-pc in een werkgroep.

    Dit bestand draait STANDALONE op de doel-pc, in Windows PowerShell 5.1. Het heeft
    de Spoor-module niet nodig (die staat niet op de doel-pc) en mag daarom GEEN syntax
    gebruiken die enkel in PowerShell 7+ bestaat (bv. ??, ?., ternary, -Parallel).
#>

Set-StrictMode -Version Latest

function Write-SpoorClientLog {
    <#
    .SYNOPSIS
        Schrijft een Spoor-clientlogregel naar het logbestand en de console.

    .DESCRIPTION
        Gebruikt hetzelfde JSON Lines-formaat als Write-SpoorLog in de Spoor-module (één
        JSON-object per regel: Timestamp, Level, ComputerName, Component, Message), zodat
        de logs van de doel-pc's later op dezelfde manier verwerkt kunnen worden als die
        van de beheer-pc. Dit script draait standalone (geen Spoor-module op de doel-pc),
        dus de functie is hier zelfstandig herschreven in plaats van hergebruikt.

    .PARAMETER Message
        De te loggen boodschap.

    .PARAMETER Level
        Het niveau van de logregel: Debug, Verbose, Info, Warning of Error.

    .PARAMETER LogPath
        Pad naar het logbestand. De map wordt aangemaakt als ze nog niet bestaat.

    .EXAMPLE
        Write-SpoorClientLog -Message 'Gestart' -Level Info -LogPath 'C:\Spoor\onboarding.log'
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $Message,

        [Parameter()]
        [ValidateSet('Debug', 'Verbose', 'Info', 'Warning', 'Error')]
        [string]
        $Level = 'Info',

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $LogPath
    )

    $logMap = Split-Path -Path $LogPath -Parent
    if ($logMap -and -not (Test-Path -Path $logMap -PathType Container)) {
        New-Item -ItemType Directory -Path $logMap -Force | Out-Null
    }

    $logRegel = [PSCustomObject]@{
        Timestamp    = (Get-Date).ToString('o')
        Level        = $Level
        ComputerName = $env:COMPUTERNAME
        Component    = 'Client'
        Message      = $Message
    }

    ($logRegel | ConvertTo-Json -Compress) | Out-File -FilePath $LogPath -Append -Encoding utf8

    switch ($Level) {
        'Debug' { Write-Debug -Message $Message }
        'Verbose' { Write-Verbose -Message $Message }
        'Info' { Write-Information -MessageData $Message -InformationAction Continue }
        'Warning' { Write-Warning -Message $Message }
        'Error' { Write-Error -Message $Message -ErrorAction Continue }
    }
}

function Test-SpoorClientPrerequisite {
    <#
    .SYNOPSIS
        Controleert of deze pc aan de vereisten voor de Spoor-onboarding voldoet.

    .DESCRIPTION
        Controleert administratorrechten (nodig om een lokaal account, firewallregels,
        certificaten en registerwaarden aan te maken), de PowerShell-versie (minstens
        5.1) en dat dit Windows 11 is (build 22000 of hoger). Geeft ook de Windows-editie
        (Home of Pro) terug, voor rapportage in client-info.json. Bij een probleem gooit
        de functie een duidelijke fout in plaats van verder te gaan.

    .EXAMPLE
        Test-SpoorClientPrerequisite

        Geeft bij succes een object terug met IsAdministrator, PSVersion, Build en Edition.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param()

    $huidigePrincipal = New-Object -TypeName 'System.Security.Principal.WindowsPrincipal' -ArgumentList ([System.Security.Principal.WindowsIdentity]::GetCurrent())
    $isAdministrator = $huidigePrincipal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdministrator) {
        throw 'Spoor: dit script moet als Administrator uitgevoerd worden (rechtsklik op PowerShell > Als administrator uitvoeren).'
    }

    if ($PSVersionTable.PSVersion -lt [version]'5.1') {
        throw "Spoor: deze pc heeft PowerShell $($PSVersionTable.PSVersion), maar minstens 5.1 is vereist."
    }

    $besturingssysteem = Get-CimInstance -ClassName Win32_OperatingSystem
    $build = [int]$besturingssysteem.BuildNumber
    if ($build -lt 22000) {
        throw "Spoor: deze pc draait build $build. De Workgroup-onboarding van Spoor ondersteunt enkel Windows 11 (build 22000 of hoger)."
    }

    $editie = 'Onbekend'
    if ($besturingssysteem.Caption -match 'Home') {
        $editie = 'Home'
    } elseif ($besturingssysteem.Caption -match 'Pro') {
        $editie = 'Pro'
    }

    return [PSCustomObject]@{
        IsAdministrator = $isAdministrator
        PSVersion       = $PSVersionTable.PSVersion.ToString()
        Build           = $build
        Edition         = $editie
    }
}

function Get-SpoorClientRandomIndex {
    <#
    .SYNOPSIS
        Geeft een cryptografisch veilig willekeurig geheel getal terug in [0, Maximum).

    .DESCRIPTION
        Hulpfunctie voor New-SpoorClientPassword. Leest 4 willekeurige bytes uit de
        opgegeven RandomNumberGenerator en herleidt die via modulo naar het gevraagde
        bereik. De lichte modulo-vertekening die dat met zich meebrengt is voor een
        wachtwoord van deze lengte verwaarloosbaar en ruim voldoende veiliger dan
        Get-Random (zie New-SpoorClientPassword).

    .PARAMETER RandomNumberGenerator
        De te gebruiken RandomNumberGenerator-instantie.

    .PARAMETER Maximum
        De exclusieve bovengrens van het gevraagde bereik.

    .EXAMPLE
        Get-SpoorClientRandomIndex -RandomNumberGenerator $rng -Maximum 10
    #>
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory)]
        [System.Security.Cryptography.RandomNumberGenerator]
        $RandomNumberGenerator,

        [Parameter(Mandatory)]
        [ValidateRange(1, 2147483647)]
        [int]
        $Maximum
    )

    $bytes = New-Object -TypeName 'byte[]' -ArgumentList 4
    $RandomNumberGenerator.GetBytes($bytes)
    $getal = [System.BitConverter]::ToUInt32($bytes, 0)
    return [int]($getal % [uint32]$Maximum)
}

function New-SpoorClientPassword {
    <#
    .SYNOPSIS
        Genereert een willekeurig, cryptografisch veilig wachtwoord van 24 tekens.

    .DESCRIPTION
        Gebruikt System.Security.Cryptography.RandomNumberGenerator in plaats van
        Get-Random: Get-Random is NIET cryptografisch veilig (de interne toestand is
        voorspelbaar genoeg om in bepaalde omstandigheden gereconstrueerd te worden), wat
        voor het wachtwoord van een lokaal admin-account onaanvaardbaar is. Het resultaat
        bevat gegarandeerd minstens één hoofdletter, één kleine letter, één cijfer en één
        speciaal teken.

    .EXAMPLE
        New-SpoorClientPassword

        Geeft een nieuw willekeurig wachtwoord van 24 tekens terug.
    #>
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Genereert enkel een tekenreeks in het geheugen; wijzigt niets op het systeem. De effectieve wijziging gebeurt in Set-SpoorClientAccount, dat wel ShouldProcess ondersteunt.')]
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $hoofdletters = 'ABCDEFGHJKLMNPQRSTUVWXYZ'
    $kleineLetters = 'abcdefghijkmnopqrstuvwxyz'
    $cijfers = '23456789'
    $speciaal = '!@#$%^&*-_=+?'
    $alleTekens = $hoofdletters + $kleineLetters + $cijfers + $speciaal
    $lengte = 24

    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $wachtwoordTekens = New-Object -TypeName 'System.Collections.Generic.List[char]'

        # Eerst gegarandeerd één teken van elk type, de rest wordt aangevuld uit de volledige tekenset
        foreach ($set in @($hoofdletters, $kleineLetters, $cijfers, $speciaal)) {
            $index = Get-SpoorClientRandomIndex -RandomNumberGenerator $rng -Maximum $set.Length
            $wachtwoordTekens.Add($set[$index])
        }

        while ($wachtwoordTekens.Count -lt $lengte) {
            $index = Get-SpoorClientRandomIndex -RandomNumberGenerator $rng -Maximum $alleTekens.Length
            $wachtwoordTekens.Add($alleTekens[$index])
        }

        # Schudden: anders staan de vier verplichte tekens altijd op de eerste vier plaatsen
        $geschud = $wachtwoordTekens | Sort-Object -Property { Get-SpoorClientRandomIndex -RandomNumberGenerator $rng -Maximum 1000000 }
        return -join $geschud
    } finally {
        $rng.Dispose()
    }
}

function Set-SpoorClientAccount {
    <#
    .SYNOPSIS
        Maakt het lokale account 'spoor-admin' aan, of reset het wachtwoord.

    .DESCRIPTION
        Maakt 'spoor-admin' aan als lokaal account als het nog niet bestaat. Bestaat het
        al en is -ResetPassword niet opgegeven, dan wordt het wachtwoord NIET gewijzigd
        (zodat een al bij de beheer-pc geregistreerde credential geldig blijft) en komt
        er enkel een waarschuwing dat er dan ook geen nieuwe credential geëxporteerd kan
        worden (dat wachtwoord bestaat dan nergens meer in leesbare vorm).

        Het account wordt aan de Administrators-groep toegevoegd via de ingebouwde SID
        S-1-5-32-544 in plaats van de groepsnaam: de naam van die groep is vertaald
        ('Administrators', 'Administratoren', ...), de SID is dat nooit.

        PasswordNeverExpires staat aan: zonder dat zou het wachtwoord na verloop van tijd
        verlopen en zou PowerShell Remoting naar deze pc plots stoppen, mogelijk net op
        het moment dat de pc onderzocht moet worden. Dat is een bewuste afweging (zie het
        SWOT van dit project): het account is apart, enkel bereikbaar via HTTPS vanaf het
        IP van de beheer-pc, en volledig terugdraaibaar met Uninstall-SpoorClient.

    .PARAMETER Password
        Het (nieuwe) wachtwoord, als SecureString. Mag $null zijn als het account al
        bestaat en -ResetPassword niet is opgegeven.

    .PARAMETER ResetPassword
        Reset het wachtwoord van een reeds bestaand account.

    .EXAMPLE
        Set-SpoorClientAccount -Password $securePassword

        Maakt 'spoor-admin' aan (of laat een bestaand account qua wachtwoord ongewijzigd).
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([PSCustomObject])]
    param(
        [Parameter()]
        [AllowNull()]
        [securestring]
        $Password,

        [Parameter()]
        [switch]
        $ResetPassword
    )

    $accountNaam = 'spoor-admin'
    # New-LocalUser staat voor -Description maximaal 48 tekens toe
    $beschrijving = 'Spoor IR-account (zie Uninstall-SpoorClient)'
    $wachtwoordGewijzigd = $false

    $bestaandAccount = Get-LocalUser -Name $accountNaam -ErrorAction SilentlyContinue

    if ($null -eq $bestaandAccount) {
        if ($null -eq $Password) {
            throw "Spoor: er is geen wachtwoord opgegeven om het account '$accountNaam' aan te maken."
        }
        if ($PSCmdlet.ShouldProcess($accountNaam, 'Lokaal account aanmaken')) {
            $nieuwAccountParameters = @{
                Name                     = $accountNaam
                Password                 = $Password
                FullName                 = 'Spoor Admin'
                Description              = $beschrijving
                PasswordNeverExpires     = $true
                UserMayNotChangePassword = $true
            }
            New-LocalUser @nieuwAccountParameters | Out-Null
            $wachtwoordGewijzigd = $true
        }
    } elseif ($ResetPassword) {
        if ($null -eq $Password) {
            throw "Spoor: er is geen nieuw wachtwoord opgegeven om te resetten voor '$accountNaam'."
        }
        if ($PSCmdlet.ShouldProcess($accountNaam, 'Wachtwoord resetten')) {
            Set-LocalUser -Name $accountNaam -Password $Password
            $wachtwoordGewijzigd = $true
        }
    } else {
        Write-Warning "Spoor: het account '$accountNaam' bestaat al en -ResetPassword is niet opgegeven. Het wachtwoord wordt niet gewijzigd en er wordt dus ook geen nieuwe credential geëxporteerd."
    }

    $administratorsGroep = Get-LocalGroup -SID 'S-1-5-32-544'
    $isLid = $false
    try {
        $isLid = $null -ne (Get-LocalGroupMember -Group $administratorsGroep -Member $accountNaam -ErrorAction Stop)
    } catch {
        $isLid = $false
    }

    if (-not $isLid) {
        if ($PSCmdlet.ShouldProcess($accountNaam, "Toevoegen aan de groep '$($administratorsGroep.Name)'")) {
            Add-LocalGroupMember -Group $administratorsGroep -Member $accountNaam
        }
    }

    return [PSCustomObject]@{
        AccountName         = $accountNaam
        WachtwoordGewijzigd = $wachtwoordGewijzigd
    }
}

function Set-SpoorClientTokenPolicy {
    <#
    .SYNOPSIS
        Zet LocalAccountTokenFilterPolicy op 1, zodat een lokaal admin-account via WinRM volledige rechten behoudt.

    .DESCRIPTION
        Zonder domein filtert Windows (via "remote UAC") de beheerrechten van een lokaal
        account weg zodra het via het netwerk inlogt, ook al is het lid van
        Administrators. Met LocalAccountTokenFilterPolicy = 1 in
        HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System wordt die filter
        uitgeschakeld, voor ALLE lokale accounts op deze pc, niet enkel spoor-admin. Dat
        is een bewust aanvaard risico (zie het SWOT van dit project): het wordt beperkt
        door een apart account te gebruiken, de firewall enkel het IP van de beheer-pc
        toe te laten op poort 5986, en door deze instelling via Uninstall-SpoorClient
        weer exact terug te zetten.

        De oorspronkelijke waarde (of het feit dat de sleutel niet bestond) wordt EERST
        bewaard in HKLM:\SOFTWARE\Spoor\Client, zodat Uninstall-SpoorClient de pc precies
        terug in de staat van vóór de onboarding kan zetten, ook al werd dit script
        ondertussen meermaals uitgevoerd.

    .EXAMPLE
        Set-SpoorClientTokenPolicy

        Zet LocalAccountTokenFilterPolicy op 1 en bewaart de oorspronkelijke waarde.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([void])]
    param()

    $policyPad = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
    $spoorStatePad = 'HKLM:\SOFTWARE\Spoor\Client'

    if (-not (Test-Path -Path $spoorStatePad)) {
        if ($PSCmdlet.ShouldProcess($spoorStatePad, 'Registersleutel aanmaken')) {
            New-Item -Path $spoorStatePad -Force | Out-Null
        }
    }

    # Enkel bij de EERSTE uitvoering bewaren: anders zou een tweede uitvoering de reeds
    # gewijzigde waarde (1) bewaren in plaats van de echte oorspronkelijke waarde.
    $reedsBewaard = Get-ItemProperty -Path $spoorStatePad -Name 'PreviousLocalAccountTokenFilterPolicy' -ErrorAction SilentlyContinue
    if ($null -eq $reedsBewaard) {
        $huidigeWaarde = Get-ItemProperty -Path $policyPad -Name 'LocalAccountTokenFilterPolicy' -ErrorAction SilentlyContinue
        $teBewarenWaarde = 'BestondNiet'
        if ($null -ne $huidigeWaarde) {
            $teBewarenWaarde = [string]$huidigeWaarde.LocalAccountTokenFilterPolicy
        }

        if ($PSCmdlet.ShouldProcess($spoorStatePad, "Oorspronkelijke waarde ($teBewarenWaarde) bewaren")) {
            New-ItemProperty -Path $spoorStatePad -Name 'PreviousLocalAccountTokenFilterPolicy' -Value $teBewarenWaarde -PropertyType String -Force | Out-Null
        }
    }

    if ($PSCmdlet.ShouldProcess($policyPad, 'LocalAccountTokenFilterPolicy op 1 zetten')) {
        if (-not (Test-Path -Path $policyPad)) {
            New-Item -Path $policyPad -Force | Out-Null
        }
        New-ItemProperty -Path $policyPad -Name 'LocalAccountTokenFilterPolicy' -Value 1 -PropertyType DWord -Force | Out-Null
    }
}

function Test-SpoorAddressInSubnet {
    <#
    .SYNOPSIS
        Zegt of een IPv4-adres in een CIDR-subnet valt (bv. '192.168.56.0/24').

    .DESCRIPTION
        Hulpfunctie voor -ManagementSubnet (zie Get-SpoorClientIPv4Address): op een demo-
        beheernetwerk (bv. VM's met zowel een NAT- als een host-only-kaart) wil je enkel de
        adressen van ÉÉN specifiek subnet in de SAN en de registratie, niet alle lokale
        adressen van deze pc.

    .PARAMETER Address
        Het te controleren IPv4-adres.

    .PARAMETER Subnet
        Het subnet in CIDR-notatie, bv. '192.168.56.0/24'.

    .EXAMPLE
        Test-SpoorAddressInSubnet -Address '192.168.56.21' -Subnet '192.168.56.0/24'
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [string]
        $Address,

        [Parameter(Mandatory)]
        [string]
        $Subnet
    )

    if ($Subnet -notmatch '^(?<netwerk>\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})/(?<prefix>\d{1,2})$') {
        throw "Spoor: '$Subnet' is geen geldig subnet in CIDR-notatie (verwacht bv. '192.168.56.0/24')."
    }
    $prefix = [int]$Matches['prefix']
    if ($prefix -gt 32) {
        throw "Spoor: '$Subnet' heeft een ongeldige prefixlengte (0-32 verwacht)."
    }

    # [uint32] in plaats van met octetten jongleren: zo is "zit X in hetzelfde /P-subnet als
    # Y" gewoon één bitmasker en -eq.
    function ConvertTo-SpoorIPv4UInt32 {
        param([string]$Adres)
        [uint32]$waarde = 0
        foreach ($byte in ([System.Net.IPAddress]::Parse($Adres).GetAddressBytes())) {
            $waarde = ($waarde * 256) + [uint32]$byte
        }
        return $waarde
    }

    if ($prefix -eq 0) {
        $masker = [uint32]0
    } elseif ($prefix -ge 32) {
        $masker = [uint32]::MaxValue
    } else {
        $masker = [uint32]([uint32]::MaxValue -shl (32 - $prefix))
    }

    $adresWaarde = ConvertTo-SpoorIPv4UInt32 -Adres $Address
    $netwerkWaarde = (ConvertTo-SpoorIPv4UInt32 -Adres $Matches['netwerk']) -band $masker
    return (($adresWaarde -band $masker) -eq $netwerkWaarde)
}

function Get-SpoorClientIPv4Address {
    <#
    .SYNOPSIS
        Geeft alle bruikbare IPv4-adressen van deze pc terug.

    .DESCRIPTION
        Hulpfunctie: geeft alle actieve IPv4-adressen terug, behalve het loopback-adres
        (127.0.0.1) en APIPA-adressen (169.254.x.x). Windows kent zichzelf zo'n
        169.254.x.x-adres toe als er geen DHCP-server bereikbaar is; zulke adressen zijn
        niet bruikbaar om vanaf de beheer-pc naar deze pc te verbinden.

    .PARAMETER ManagementSubnet
        Optioneel, bv. '192.168.56.0/24': beperkt het resultaat tot adressen uit DIT subnet
        (zie Initialize-SpoorClient.ps1 -ManagementSubnet). Nodig op een pc met meerdere
        netwerkkaarten (bv. een VM met ook een NAT-kaart) waar enkel één kaart echt bij het
        beheernetwerk hoort: zonder deze beperking zou de SAN en de registratie ook een
        adres bevatten dat de beheer-pc nooit kan gebruiken (en dat op een VM bovendien
        identiek kan zijn aan dat van een andere doel-pc, bv. 10.0.2.15 op elke VM).

    .EXAMPLE
        Get-SpoorClientIPv4Address

    .EXAMPLE
        Get-SpoorClientIPv4Address -ManagementSubnet '192.168.56.0/24'
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter()]
        [string]
        $ManagementSubnet
    )

    $adressen = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.IPAddress -ne '127.0.0.1' -and $_.IPAddress -notlike '169.254.*' } |
        Select-Object -ExpandProperty IPAddress

    if ($ManagementSubnet) {
        $adressen = @($adressen | Where-Object { Test-SpoorAddressInSubnet -Address $_ -Subnet $ManagementSubnet })
    }

    return [string[]]@($adressen)
}

function New-SpoorClientCertificate {
    <#
    .SYNOPSIS
        Hergebruikt of maakt het WinRM-certificaat van deze doel-pc.

    .DESCRIPTION
        Zoekt in Cert:\LocalMachine\My naar een geldig certificaat met FriendlyName
        'Spoor WinRM' (minstens nog 30 dagen geldig, Subject 'CN=<computernaam>', met
        de huidige computernaam in de Subject Alternative Name, EN met ELK huidig
        IPv4-adres van deze pc in diezelfde SAN). Die laatste controle is nodig omdat een
        SAN enkel het adres toelaat dat ERIN staat: is het IP-adres van deze pc gewijzigd
        (nieuwe netwerkkaart, nieuwe DHCP-lease, ...) sinds het certificaat gemaakt werd,
        dan zou de beheer-pc verbinden op een adres dat niet in de SAN staat, en weigert
        WinRM de TLS-verbinding - ook al is het certificaat verder nog perfect geldig. Is
        er geen bruikbaar certificaat, dan wordt een nieuw self-signed certificaat gemaakt
        met diezelfde Subject en een Subject Alternative Name die zowel de computernaam
        (DNS) als elk huidig IPv4-adres bevat (behalve loopback en APIPA): zo kan de
        beheer-pc achteraf verbinden met deze pc op naam ÉN op IP-adres, en klopt het
        certificaat in beide gevallen met waarnaar verbonden wordt. De Subject is ook
        nodig omdat Set-SpoorClientWinRM de WinRM-listener aanmaakt met -HostName
        <computernaam>, en WinRM die HostName vergelijkt met de CN van het certificaat.

        Een EVENTUEEL verouderd certificaat (met dezelfde FriendlyName, maar een oud
        IP-adres in de SAN) wordt bewust NIET verwijderd: WinRM gebruikt enkel het
        certificaat waaraan Set-SpoorClientWinRM de listener koppelt (de aanroeper van
        deze functie geeft precies DIT nieuwe certificaat door), dus het oude certificaat
        heeft verder geen enkel effect meer. Het heeft bovendien een NIET-exporteerbare
        private key (KeyExportPolicy NonExportable): die kan toch nergens anders meer voor
        gebruikt worden. Opruimen zou dus enkel cosmetisch zijn, en niet zonder risico (een
        volgende Initialize-SpoorClient-run die toevallig tussen de verwijdering en de
        nieuwe aanmaak crasht, zou dan zonder ENKEL bruikbaar certificaat achterblijven).

    .PARAMETER ManagementSubnet
        Optioneel, bv. '192.168.56.0/24': enkel adressen uit dit subnet komen in de SAN (zie
        Get-SpoorClientIPv4Address -ManagementSubnet).

    .EXAMPLE
        New-SpoorClientCertificate

        Geeft het bestaande (of nieuw aangemaakte) WinRM-certificaat terug.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([System.Security.Cryptography.X509Certificates.X509Certificate2])]
    param(
        [Parameter()]
        [string]
        $ManagementSubnet
    )

    $friendlyName = 'Spoor WinRM'
    $computerNaam = $env:COMPUTERNAME
    $huidigeAdressen = @(Get-SpoorClientIPv4Address -ManagementSubnet $ManagementSubnet)

    $kandidaten = @(Get-ChildItem -Path 'Cert:\LocalMachine\My' |
            Where-Object {
                $_.FriendlyName -eq $friendlyName -and
                $_.NotAfter -ge (Get-Date).AddDays(30) -and
                $_.Subject -eq "CN=$computerNaam" -and
                $_.DnsNameList.Unicode -contains $computerNaam
            } |
            Sort-Object -Property NotAfter -Descending)

    foreach ($kandidaat in $kandidaten) {
        # 2.5.29.17 = Subject Alternative Name. .Format() is TAALAFHANKELIJK ("IP Address="
        # op een Engelse Windows, iets anders op een Nederlandse); in plaats van op dat label
        # te zoeken, halen we gewoon elk IPv4-patroon uit de opgemaakte tekst - een DNS-naam
        # in dezelfde SAN ziet er nooit zo uit, dus dat blijft voldoende specifiek, ongeacht
        # de taal van deze Windows.
        $sanExtensie = $kandidaat.Extensions | Where-Object { $_.Oid.Value -eq '2.5.29.17' } | Select-Object -First 1
        $sanAdressen = @()
        if ($null -ne $sanExtensie) {
            $sanAdressen = @([regex]::Matches($sanExtensie.Format($false), '\b\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}\b') | ForEach-Object { $_.Value })
        }
        $ontbrekendAdres = @($huidigeAdressen | Where-Object { $sanAdressen -notcontains $_ })
        if ($ontbrekendAdres.Count -eq 0) {
            return $kandidaat
        }
    }

    $sanOnderdelen = New-Object -TypeName 'System.Collections.Generic.List[string]'
    $sanOnderdelen.Add("DNS=$computerNaam")
    foreach ($ipAdres in $huidigeAdressen) {
        $sanOnderdelen.Add("IPAddress=$ipAdres")
    }
    $sanTekst = '2.5.29.17={text}' + ($sanOnderdelen -join '&')

    if ($PSCmdlet.ShouldProcess('Cert:\LocalMachine\My', "Nieuw WinRM-certificaat '$friendlyName' aanmaken")) {
        # Zonder -Subject weigert New-SelfSignedCertificate (of WinRM de listener), en
        # WinRM vergelijkt de HostName van de listener met de CN van het certificaat
        # (zie Set-SpoorClientWinRM): die twee moeten dus overeenkomen.
        $certificaatParameters = @{
            Type              = 'SSLServerAuthentication'
            Subject           = "CN=$computerNaam"
            FriendlyName      = $friendlyName
            CertStoreLocation = 'Cert:\LocalMachine\My'
            KeyExportPolicy   = 'NonExportable'
            NotAfter          = (Get-Date).AddYears(2)
            TextExtension     = @($sanTekst)
        }
        return New-SelfSignedCertificate @certificaatParameters
    }

    return $null
}

function Set-SpoorClientWinRM {
    <#
    .SYNOPSIS
        Schakelt PowerShell Remoting in, enkel via HTTPS, met het opgegeven certificaat.

    .DESCRIPTION
        Zet remoting aan met Enable-PSRemoting. -SkipNetworkProfileCheck is nodig omdat
        werkgroep-netwerken vaak als 'Openbaar' staan (zonder domein wordt het
        netwerkprofiel niet automatisch op 'Privé' gezet) en Enable-PSRemoting dat anders
        weigert. Verwijdert daarna de HTTP-listener (poort 5985): Spoor gebruikt
        UITSLUITEND HTTPS, zodat er geen onversleuteld WinRM-verkeer mogelijk blijft.
        Maakt vervolgens een nieuwe HTTPS-listener met het meegegeven certificaat (een
        eventuele oudere HTTPS-listener wordt eerst verwijderd, zodat dit idempotent is).
        De listener krijgt -HostName <computernaam> mee: WinRM vergelijkt die HostName met
        de CN van het certificaat (zie New-SpoorClientCertificate) om te bepalen of het
        certificaat bij de listener past. Zonder -HostName weigert WinRM het certificaat.

        Schakelt ook de ingebouwde firewallregels voor de HTTP-listener uit, op basis van
        de (taalonafhankelijke) Name 'WINRM-HTTP-In-TCP*' in plaats van de DisplayName
        ('Windows Remote Management (HTTP-In)'): die DisplayName is vertaald en zou op
        een Nederlandstalige Windows niet gevonden worden.

    .PARAMETER CertificateThumbprint
        De thumbprint van het certificaat dat de nieuwe HTTPS-listener moet gebruiken.

    .EXAMPLE
        Set-SpoorClientWinRM -CertificateThumbprint $certificaat.Thumbprint
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $CertificateThumbprint
    )

    if ($PSCmdlet.ShouldProcess('WinRM', 'PowerShell Remoting inschakelen')) {
        Enable-PSRemoting -SkipNetworkProfileCheck -Force | Out-Null
    }

    $httpListeners = Get-ChildItem -Path 'WSMan:\localhost\Listener' -ErrorAction SilentlyContinue |
        Where-Object { $_.Keys -contains 'Transport=HTTP' }
    foreach ($listener in $httpListeners) {
        if ($PSCmdlet.ShouldProcess($listener.PSPath, 'HTTP-listener verwijderen')) {
            Remove-Item -Path $listener.PSPath -Recurse -Force
        }
    }

    $httpsListeners = Get-ChildItem -Path 'WSMan:\localhost\Listener' -ErrorAction SilentlyContinue |
        Where-Object { $_.Keys -contains 'Transport=HTTPS' }
    foreach ($listener in $httpsListeners) {
        if ($PSCmdlet.ShouldProcess($listener.PSPath, 'Bestaande HTTPS-listener verwijderen')) {
            Remove-Item -Path $listener.PSPath -Recurse -Force
        }
    }

    if ($PSCmdlet.ShouldProcess('WSMan:\localhost\Listener', 'Nieuwe HTTPS-listener aanmaken')) {
        New-Item -Path 'WSMan:\localhost\Listener' -Transport HTTPS -Address '*' -HostName $env:COMPUTERNAME -CertificateThumbPrint $CertificateThumbprint -Force | Out-Null
    }

    $httpFirewallRegels = Get-NetFirewallRule -Name 'WINRM-HTTP-In-TCP*' -ErrorAction SilentlyContinue
    foreach ($regel in $httpFirewallRegels) {
        if ($PSCmdlet.ShouldProcess($regel.Name, 'Firewallregel uitschakelen')) {
            Disable-NetFirewallRule -Name $regel.Name
        }
    }
}

function Set-SpoorClientFirewall {
    <#
    .SYNOPSIS
        Maakt de firewallregel die poort 5986 enkel voor de beheer-pc opent.

    .DESCRIPTION
        Verwijdert een eventuele bestaande Spoor-firewallregel (groep 'Spoor') en maakt
        een nieuwe regel die inkomend TCP-verkeer op poort 5986 enkel toelaat vanaf het
        IP-adres van de beheer-pc. Zo is de WinRM-HTTPS-listener, en dus het apart
        aangemaakte admin-account, enkel bereikbaar vanaf die ene pc.

    .PARAMETER ManagementHostIP
        Het IPv4-adres van de beheer-pc.

    .EXAMPLE
        Set-SpoorClientFirewall -ManagementHostIP '192.168.1.10'
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $ManagementHostIP
    )

    $regelNaam = 'Spoor-WinRM-HTTPS-In'

    foreach ($regel in (Get-NetFirewallRule -Group 'Spoor' -ErrorAction SilentlyContinue)) {
        if ($PSCmdlet.ShouldProcess($regel.Name, 'Bestaande Spoor-firewallregel verwijderen')) {
            Remove-NetFirewallRule -Name $regel.Name
        }
    }

    if ($PSCmdlet.ShouldProcess($regelNaam, "Firewallregel aanmaken (enkel $ManagementHostIP toegelaten op poort 5986)")) {
        $regelParameters = @{
            Name          = $regelNaam
            DisplayName   = 'Spoor WinRM HTTPS (enkel beheer-pc)'
            Group         = 'Spoor'
            Direction     = 'Inbound'
            Protocol      = 'TCP'
            LocalPort     = 5986
            RemoteAddress = $ManagementHostIP
            Action        = 'Allow'
            Profile       = 'Any'
        }
        New-NetFirewallRule @regelParameters | Out-Null
    }
}

function Export-SpoorClientRegistration {
    <#
    .SYNOPSIS
        Schrijft het resultaat van de onboarding weg in Registrations\<COMPUTERNAAM>\.

    .DESCRIPTION
        Maakt in de opgegeven Registrations-map een submap met de computernaam, en
        schrijft daarin:
          - winrm.cer: het publieke deel van het WinRM-certificaat (indien beschikbaar)
          - credential.cms: het account en wachtwoord van spoor-admin, als JSON,
            versleuteld met Protect-CmsMessage met het publieke certificaat van de
            beheer-pc (management.cer). Het wachtwoord bestaat ENKEL in het geheugen van
            dit proces en in dit versleutelde bestand; het komt nooit op het scherm en
            nooit in een logregel terecht, en kan enkel door de beheer-pc (die als enige
            de bijhorende private sleutel heeft) weer ontsleuteld worden. Wordt enkel
            geschreven als er effectief een (nieuw) wachtwoord is.
          - client-info.json: een overzicht van deze pc (computernaam, IP-adressen,
            Windows-editie/build, PowerShell-versie, certificaatgegevens, poort,
            tijdstip) en, per onboardingstap, de status (OK/Overgeslagen/Fout) en melding.

        WinRMCertificate en Prerequisite mogen $null zijn: als een eerdere stap mislukt
        is, moet er toch nog een client-info.json met de beschikbare gegevens en de
        foutmelding geschreven kunnen worden.

        Als er een wachtwoord is, maar Protect-CmsMessage faalt (bv. management.cer is
        beschadigd of ontbreekt), is dat GEEN waarschuwing: het account spoor-admin
        bestaat dan al (met een nieuw wachtwoord), maar dat wachtwoord staat nergens
        bewaard, dus is de onboarding van deze pc stuk zonder dat iemand dat zou merken.
        client-info.json wordt daarom EERST geschreven (met een extra stap 'Credential
        versleutelen' op status 'Fout'), en pas DAARNA gooit deze functie een terminating
        error, zodat Initialize-SpoorClient.ps1 stopt in plaats van "Klaar." te melden.

    .PARAMETER RegistrationsPath
        Pad naar de Registrations-map uit het clientpakket.

    .PARAMETER ManagementCertificatePath
        Pad naar management.cer (het publieke beheercertificaat van de beheer-pc).

    .PARAMETER WinRMCertificate
        Het WinRM-certificaat van deze pc, of $null als dat nog niet aangemaakt is.

    .PARAMETER Password
        Het wachtwoord van spoor-admin, als SecureString, of $null als er geen nieuw
        wachtwoord is (dan wordt credential.cms niet geschreven).

    .PARAMETER Port
        De WinRM-HTTPS-poort.

    .PARAMETER Prerequisite
        Het resultaat van Test-SpoorClientPrerequisite, of $null als die stap niet
        (succesvol) is uitgevoerd.

    .PARAMETER Steps
        Een lijst van stapresultaten (objecten met Naam, Status en Melding) voor client-info.json.

    .PARAMETER ManagementSubnet
        Optioneel, bv. '192.168.56.0/24': enkel adressen uit dit subnet komen in de
        IPAddresses van client-info.json (zie Get-SpoorClientIPv4Address -ManagementSubnet).

    .EXAMPLE
        Export-SpoorClientRegistration -RegistrationsPath 'E:\SpoorClient\Registrations' -ManagementCertificatePath 'E:\SpoorClient\management.cer' -WinRMCertificate $cert -Password $securePassword -Port 5986 -Prerequisite $prereq -Steps $stappen
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $RegistrationsPath,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $ManagementCertificatePath,

        [Parameter()]
        [AllowNull()]
        [System.Security.Cryptography.X509Certificates.X509Certificate2]
        $WinRMCertificate,

        [Parameter()]
        [AllowNull()]
        [securestring]
        $Password,

        [Parameter()]
        [int]
        $Port = 5986,

        [Parameter()]
        [AllowNull()]
        [PSCustomObject]
        $Prerequisite,

        [Parameter(Mandatory)]
        [array]
        $Steps,

        [Parameter()]
        [string]
        $ManagementSubnet
    )

    $computerNaam = $env:COMPUTERNAME
    $doelMap = Join-Path -Path $RegistrationsPath -ChildPath $computerNaam

    if (-not $PSCmdlet.ShouldProcess($doelMap, 'Registratiegegevens wegschrijven')) {
        return
    }

    if (-not (Test-Path -Path $doelMap -PathType Container)) {
        New-Item -ItemType Directory -Path $doelMap -Force | Out-Null
    }

    if ($null -ne $WinRMCertificate) {
        try {
            $winrmCerPad = Join-Path -Path $doelMap -ChildPath 'winrm.cer'
            Export-Certificate -Cert $WinRMCertificate -FilePath $winrmCerPad -Force | Out-Null
        } catch {
            Write-Warning "Spoor: winrm.cer kon niet geëxporteerd worden: $($_.Exception.Message)"
        }
    }

    # Lokale kopie van de stappen, zodat we hieronder zelf een stap 'Credential
    # versleutelen' kunnen toevoegen voor client-info.json, zonder de lijst van de
    # aanroeper (Initialize-SpoorClient.ps1) te wijzigen.
    $stappenVoorClientInfo = New-Object -TypeName 'System.Collections.Generic.List[PSCustomObject]'
    foreach ($stap in $Steps) { $stappenVoorClientInfo.Add($stap) }

    $credentialVersleutelingsFout = $null

    if ($null -ne $Password) {
        $bstr = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($Password)
        try {
            $platteWachtwoord = [System.Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)

            # $platteWachtwoord bestaat enkel hier, in het geheugen van dit proces, en
            # wordt hieronder onmiddellijk versleuteld. Hij wordt NERGENS gelogd en NOOIT
            # op het scherm getoond.
            $credentialJson = [PSCustomObject]@{
                UserName = "$computerNaam\spoor-admin"
                Password = $platteWachtwoord
            } | ConvertTo-Json -Compress

            try {
                $credentialPad = Join-Path -Path $doelMap -ChildPath 'credential.cms'
                $credentialJson | Protect-CmsMessage -To $ManagementCertificatePath -OutFile $credentialPad
                $stappenVoorClientInfo.Add([PSCustomObject]@{ Naam = 'Credential versleutelen'; Status = 'OK'; Melding = '' })
            } catch {
                # GEEN waarschuwing: het account spoor-admin bestaat dan met een wachtwoord
                # dat nergens bewaard staat. Dat moet de onboarding laten stoppen (zie
                # hieronder), niet enkel een melding tonen die genegeerd kan worden.
                $credentialVersleutelingsFout = $_.Exception.Message
                $stappenVoorClientInfo.Add([PSCustomObject]@{ Naam = 'Credential versleutelen'; Status = 'Fout'; Melding = $credentialVersleutelingsFout })
            }
        } finally {
            [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
        }
    }

    $certThumbprint = $null
    $certNotAfter = $null
    if ($null -ne $WinRMCertificate) {
        $certThumbprint = $WinRMCertificate.Thumbprint
        $certNotAfter = $WinRMCertificate.NotAfter.ToString('o')
    }

    $editie = $null
    $build = $null
    $psVersie = $null
    if ($null -ne $Prerequisite) {
        $editie = $Prerequisite.Edition
        $build = $Prerequisite.Build
        $psVersie = $Prerequisite.PSVersion
    }

    $clientInfo = [PSCustomObject]@{
        ComputerName           = $computerNaam
        IPAddresses            = @(Get-SpoorClientIPv4Address -ManagementSubnet $ManagementSubnet)
        WindowsEdition         = $editie
        WindowsBuild           = $build
        PSVersion              = $psVersie
        CertificateThumbprint  = $certThumbprint
        CertificateNotAfter    = $certNotAfter
        Port                   = $Port
        Timestamp              = (Get-Date).ToString('o')
        Steps                  = $stappenVoorClientInfo.ToArray()
    }

    $clientInfoPad = Join-Path -Path $doelMap -ChildPath 'client-info.json'
    ($clientInfo | ConvertTo-Json -Depth 5) | Set-Content -Path $clientInfoPad -Encoding utf8

    # client-info.json staat hierboven al op schijf: pas NU mag deze functie stoppen.
    if ($null -ne $credentialVersleutelingsFout) {
        throw "Spoor: credential.cms kon niet versleuteld worden: $credentialVersleutelingsFout. Het account spoor-admin bestaat wel, maar zijn wachtwoord is nergens bewaard. Los het probleem op en voer Initialize-SpoorClient.ps1 opnieuw uit met -ResetPassword."
    }
}
