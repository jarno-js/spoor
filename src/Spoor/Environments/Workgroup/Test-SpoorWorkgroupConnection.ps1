function Test-SpoorWorkgroupConnection {
    <#
    .SYNOPSIS
        Test per doel-pc of Spoor er volledig mee kan werken.

    .DESCRIPTION
        Controleert achtereenvolgens of de WinRM-poort open staat, of er een sessie geopend kan
        worden, en of het account in die sessie echt adminrechten heeft. Elke pc wordt
        onafhankelijk van de andere getest en geeft altijd precies één resultaat terug.

    .PARAMETER Config
        De Spoor-configuratie (hashtable), bv. via Get-SpoorConfig.

    .PARAMETER ComputerName
        Enkel deze pc's testen. Standaard alle pc's uit de configuratie.

    .EXAMPLE
        Test-SpoorWorkgroupConnection -Config $config

        Test alle pc's uit de configuratie.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $Config,

        [Parameter()]
        [ValidatePattern('^[A-Za-z0-9-]{1,15}$')]
        [string[]]
        $ComputerName
    )

    $component = 'Environment:Workgroup'
    $teTesten = @($ComputerName | Where-Object { $_ })
    if ($teTesten.Count -eq 0) {
        $teTesten = @($Config.Computers | ForEach-Object { $_.Name })
    }

    # Deze scriptblock draait op de DOEL-pc, in Windows PowerShell 5.1: geen syntax gebruiken
    # die enkel in PowerShell 7 bestaat (??, ?., ternary...).
    $controle = {
        $identiteit = [System.Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object -TypeName System.Security.Principal.WindowsPrincipal -ArgumentList $identiteit
        $besturingssysteem = Get-CimInstance -ClassName Win32_OperatingSystem

        [PSCustomObject]@{
            ComputerName = $env:COMPUTERNAME
            Edition      = '{0} (build {1})' -f $besturingssysteem.Caption, $besturingssysteem.BuildNumber
            PSVersion    = $PSVersionTable.PSVersion.ToString()
            # Lid zijn van de groep Administrators is niet genoeg: zonder
            # LocalAccountTokenFilterPolicy geeft Windows een lokaal account via het netwerk
            # enkel een beperkt token, en is dit $false. $true bewijst dus dat de
            # instelling van Initialize-SpoorClient.ps1 werkt.
            IsAdmin      = $principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)
        }
    }

    foreach ($naam in $teTesten) {
        $resultaat = [PSCustomObject]@{
            ComputerName       = $naam
            PortOpen           = $false
            SessionOk          = $false
            RemoteComputerName = $null
            Edition            = $null
            PSVersion          = $null
            IsAdmin            = $null
            Status             = 'Fout'
            Message            = ''
        }
        $sessie = $null

        try {
            $registratie = Get-SpoorWorkgroupClientRegistration -Config $Config -ComputerName $naam
            if ($null -eq $registratie) {
                # De poort toch testen: dan weet de gebruiker meteen of de pc zelf klaar is
                $adres = $naam
                $poort = 5986
            } else {
                $poort = [int]$registratie.Port
                $adres = Resolve-SpoorWorkgroupAddress -ComputerName $naam -IPv4Address @($registratie.IPv4Addresses) -Port $poort
            }

            $resultaat.PortOpen = Test-SpoorTcpPort -ComputerName $adres -Port $poort -TimeoutMilliseconds 3000
            if ($null -eq $registratie) {
                throw "$naam is niet geregistreerd, voer Register-SpoorClient uit."
            }
            if (-not $resultaat.PortOpen) {
                # Geen sessie proberen: die kan niet lukken en zou enkel op haar timeout wachten
                throw "Poort $poort op $naam ($adres) is niet bereikbaar. Staat de pc aan, zit hij in hetzelfde netwerk, en laat de firewallregel op die pc het juiste IP-adres van de beheer-pc toe?"
            }

            # Hier ook een korte timeout per bewerking: de controle hieronder is klein, dus een pc
            # die daar lang over doet, heeft een probleem dat de test net moet tonen.
            $sessie = New-SpoorWorkgroupSession -Config $Config -ComputerName $naam -OperationTimeoutSeconds 15 -ErrorAction Stop
            $gegevens = Invoke-Command -Session $sessie -ScriptBlock $controle -ErrorAction Stop

            $resultaat.SessionOk = $true
            $resultaat.RemoteComputerName = $gegevens.ComputerName
            $resultaat.Edition = $gegevens.Edition
            $resultaat.PSVersion = $gegevens.PSVersion
            $resultaat.IsAdmin = $gegevens.IsAdmin

            if (-not $gegevens.IsAdmin) {
                throw "De verbinding met $naam werkt, maar het account heeft er geen adminrechten. Voer Initialize-SpoorClient.ps1 opnieuw uit op die pc (stap LocalAccountTokenFilterPolicy)."
            }

            $resultaat.Status = 'OK'
            $resultaat.Message = 'Verbinding en adminrechten in orde.'
            Write-SpoorLog -Message "Verbindingstest met $naam geslaagd." -Level Info -ComputerName $naam -Component $component
        } catch {
            $resultaat.Message = $_.Exception.Message
            Write-SpoorLog -Message "Verbindingstest met $naam mislukt: $($resultaat.Message)" -Level Warning -ComputerName $naam -Component $component
        } finally {
            # Altijd sluiten: een open sessie blijft anders geheugen en een verbinding innemen op de doel-pc
            if ($null -ne $sessie) {
                Remove-PSSession -Session $sessie -ErrorAction SilentlyContinue
            }
        }

        $resultaat
    }
}
