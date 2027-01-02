function New-SpoorWorkgroupSession {
    <#
    .SYNOPSIS
        Opent een PowerShell-sessie via HTTPS naar één of meerdere doel-pc's.

    .DESCRIPTION
        Haalt per pc de credential uit de kluis en de poort en IP-adressen uit de registratie,
        en opent een sessie op naam (of op IP-adres als de naam niet gevonden wordt). Een pc
        die niet lukt, geeft een niet-stoppende fout met een duidelijke melding, zodat de
        andere pc's gewoon doorgaan.

    .PARAMETER Config
        De Spoor-configuratie (hashtable), bv. via Get-SpoorConfig.

    .PARAMETER ComputerName
        Eén of meerdere namen van geregistreerde doel-pc's.

    .PARAMETER OpenTimeoutSeconds
        Hoe lang er maximaal gewacht wordt op het openen van de sessie. Zonder deze parameter
        geldt Connection.OpenTimeoutSeconds uit de configuratie, en anders 15.

    .PARAMETER OperationTimeoutSeconds
        Hoe lang een bewerking in de sessie maximaal mag duren. Zonder deze parameter geldt
        Connection.OperationTimeoutSeconds uit de configuratie, en anders 600.

    .PARAMETER Credential
        Optioneel: de credential al meegeven in plaats van ze hier uit de kluis te halen (zie
        Get-SpoorWorkgroupCredential). Nodig bij parallel verzamelen (deel 9): een thread mag
        NOOIT zelf Get-Secret aanroepen (een prompt van SecretStore in een achtergrondthread
        hangt, zonder dat de gebruiker ooit een prompt te zien krijgt om op te antwoorden).
        Enkel zinvol met ÉÉN naam in -ComputerName.

    .EXAMPLE
        New-SpoorWorkgroupSession -Config $config -ComputerName 'PC-01', 'PC-02'

        Geeft de geopende PSSession-objecten terug.
    #>
    [CmdletBinding()]
    [OutputType([System.Management.Automation.Runspaces.PSSession])]
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Een sessie openen wijzigt niets blijvend, net zoals New-PSSession zelf geen -WhatIf kent.')]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $Config,

        [Parameter(Mandatory)]
        [ValidatePattern('^[A-Za-z0-9-]{1,15}$')]
        [string[]]
        $ComputerName,

        [Parameter()]
        [ValidateRange(1, 3600)]
        [int]
        $OpenTimeoutSeconds = 15,

        [Parameter()]
        [ValidateRange(1, 3600)]
        [int]
        $OperationTimeoutSeconds = 600,

        [Parameter()]
        [AllowNull()]
        [pscredential]
        $Credential
    )

    # WAAROM twee timeouts? Openen moet snel falen: een pc die uit staat, zou anders het hele
    # onderzoek ophouden. Verzamelen mag net lang duren: honderden programma's hashen kost
    # tijd, en met dezelfde korte timeout zou een goed werkende collector afgebroken worden.
    # Een expliciete parameter gaat voor op de configuratie.
    if ($Config.Contains('Connection')) {
        if (-not $PSBoundParameters.ContainsKey('OpenTimeoutSeconds') -and $Config.Connection.Contains('OpenTimeoutSeconds')) {
            $OpenTimeoutSeconds = $Config.Connection.OpenTimeoutSeconds
        }
        if (-not $PSBoundParameters.ContainsKey('OperationTimeoutSeconds') -and $Config.Connection.Contains('OperationTimeoutSeconds')) {
            $OperationTimeoutSeconds = $Config.Connection.OperationTimeoutSeconds
        }
    }

    $component = 'Environment:Workgroup'
    $kluisNaam = Get-SpoorWorkgroupVaultName -Config $Config

    foreach ($naam in $ComputerName) {
        $credentialTeGebruiken = $null
        try {
            $registratie = Get-SpoorWorkgroupClientRegistration -Config $Config -ComputerName $naam
            if ($null -eq $registratie) {
                throw "$naam is niet geregistreerd, voer Register-SpoorClient uit."
            }

            if ($PSBoundParameters.ContainsKey('Credential')) {
                # De aanroeper (bv. een thread bij parallel verzamelen) heeft de credential al
                # uit de kluis gehaald: hier NOOIT zelf Get-Secret/Test-SpoorWorkgroupSecret
                # aanroepen, ook niet om te "controleren" of de pc geregistreerd is.
                if ($null -eq $Credential) {
                    throw "$naam heeft geen credential meegekregen (niet geregistreerd, of de kluis kon niet geraadpleegd worden)."
                }
                $credentialTeGebruiken = $Credential
            } else {
                if (-not (Test-SpoorWorkgroupSecret -VaultName $kluisNaam -ComputerName $naam)) {
                    throw "$naam is niet geregistreerd, voer Register-SpoorClient uit."
                }
                $credentialTeGebruiken = Get-Secret -Name "Spoor-$naam" -Vault $kluisNaam -ErrorAction Stop
            }

            # NOOIT -SkipCACheck of -SkipCNCheck toevoegen, ook niet "om even te testen".
            # HTTPS doet twee dingen: versleutelen EN bewijzen met wie je praat. -SkipCACheck
            # aanvaardt een certificaat van eender wie, -SkipCNCheck een certificaat van een
            # andere pc. Een aanvaller in het netwerk kan zich dan voordoen als de doel-pc: de
            # verbinding is nog versleuteld, maar met de aanvaller, die zo de aanmelding van een
            # admin-account te pakken krijgt en valse resultaten kan teruggeven.
            # Een certificaatfout los je op door de pc opnieuw te registreren.
            $poort = [int]$registratie.Port
            $sessieParameters = @{
                ComputerName  = Resolve-SpoorWorkgroupAddress -ComputerName $naam -IPv4Address @($registratie.IPv4Addresses) -Port $poort
                Port          = $poort
                UseSSL        = $true
                Credential    = $credentialTeGebruiken
                SessionOption = New-PSSessionOption -OpenTimeout ($OpenTimeoutSeconds * 1000) -OperationTimeout ($OperationTimeoutSeconds * 1000)
                ErrorAction   = 'Stop'
            }

            try {
                $sessie = New-PSSession @sessieParameters
            } catch {
                # Eén nieuwe poging met een korte pauze: bij PARALLEL werken (bv. een baseline
                # nemen voor meerdere pc's tegelijk, zie Invoke-SpoorParallelCollection) bleek het
                # openen van een sessie soms sporadisch mislukken/uitlopen terwijl dezelfde pc
                # vlak ervoor en erna met Test-SpoorConnection gewoon OK gaf - vermoedelijk omdat
                # meerdere threads tegelijk de module herimporteren (Import-Module -Force, zie
                # ook de WAAROM-uitleg in Invoke-SpoorParallelCollection.ps1) en zo elkaars
                # tijdsbudget voor het openen van de sessie opeten. Een ECHTE fout (een verkeerd
                # wachtwoord, een niet-geregistreerde pc, ...) faalt bij de tweede poging gewoon
                # opnieuw en wordt dan alsnog normaal vertaald; dit verbergt dus geen echt
                # probleem, enkel een voorbijgaande hik.
                #
                # -Level Warning (niet Verbose zoals voorheen) EN het .NET-TYPE van de
                # uitzondering erbij (niet enkel FullyQualifiedErrorId/Message): Verbose haalt de
                # standaard-drempel van het logbestand (Info) niet, dus deze technische details
                # kwamen voorheen NOOIT in het logbestand terecht, enkel de VERTAALDE melding
                # (via de buitenste catch hieronder) - vandaar de bugmelding "de melding staat
                # enkel in de GUI".
                Write-SpoorLog -Message "Technische fout bij verbinden met ${naam} (poging 1/2): $($_.Exception.GetType().FullName) - $($_.FullyQualifiedErrorId) - $($_.Exception.Message)" -Level Warning -ComputerName $naam -Component $component
                Start-Sleep -Seconds 2
                try {
                    $sessie = New-PSSession @sessieParameters
                } catch {
                    Write-SpoorLog -Message "Technische fout bij verbinden met ${naam} (poging 2/2): $($_.Exception.GetType().FullName) - $($_.FullyQualifiedErrorId) - $($_.Exception.Message)" -Level Warning -ComputerName $naam -Component $component
                    throw (ConvertTo-SpoorWorkgroupConnectionError -ErrorRecord $_ -ComputerName $naam)
                }
            }

            Write-SpoorLog -Message "Sessie met $naam geopend via $($sessieParameters.ComputerName):$($sessieParameters.Port)." -Level Info -ComputerName $naam -Component $component
            $sessie
        } catch {
            $melding = $_.Exception.Message
            # Enkel naar het logbestand: Write-Error hieronder toont de melding al op de console
            Write-SpoorLog -Message $melding -Level Warning -ComputerName $naam -Component $component -WarningAction SilentlyContinue
            Write-Error -Message $melding -TargetObject $naam -Category ConnectionError
        } finally {
            $credentialTeGebruiken = $null
        }
    }
}
