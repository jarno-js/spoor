function Register-SpoorClient {
    <#
    .SYNOPSIS
        Registreert doel-pc's op de beheer-pc, zodat Spoor ermee kan verbinden.

    .DESCRIPTION
        Generieke, omgeving-onafhankelijke functie. Haalt de configuratie op, zoekt via
        Get-SpoorEnvironmentCommand de functies van de geconfigureerde omgeving op en voert na
        elkaar uit: de kluis klaarmaken, de pc's registreren en de verbinding testen met de
        pc's die geregistreerd zijn. Elk resultaat krijgt het type 'Spoor.RegistrationResult'
        (zie Spoor.Format.ps1xml): een kale aanroep toont daardoor een nette tabel, zonder dat
        deze functie zelf iets naar het scherm moet schrijven (zie Fix 8).

    .PARAMETER ConfigPath
        Optioneel pad naar het configuratiebestand. Zie Get-SpoorConfig voor de zoekvolgorde.

    .PARAMETER RegistrationPath
        De map met de registraties, bv. 'E:\SpoorClient\Registrations' op de USB-stick.

    .PARAMETER ComputerName
        Enkel deze pc's registreren. Standaard alle pc's in RegistrationPath.

    .PARAMETER KeepCredentialFile
        Laat het versleutelde credentialbestand op de USB-stick staan.

    .PARAMETER SkipConnectionTest
        Test de verbinding niet na de registratie (bv. omdat de pc's nu niet bereikbaar zijn).

    .EXAMPLE
        Register-SpoorClient -RegistrationPath 'E:\SpoorClient\Registrations'

        Registreert alle pc's op de USB-stick en test daarna de verbinding.

    .EXAMPLE
        Register-SpoorClient -RegistrationPath 'E:\SpoorClient\Registrations' -ComputerName 'PC-01' -SkipConnectionTest

        Registreert enkel PC-01, zonder de verbinding te testen.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([PSCustomObject])]
    param(
        [Parameter()]
        [string]
        $ConfigPath,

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
        $KeepCredentialFile,

        [Parameter()]
        [switch]
        $SkipConnectionTest
    )

    # Enkel lokaal in deze functie, zodat de gebruiker de Info-berichten ziet
    $InformationPreference = 'Continue'

    $config = Get-SpoorConfig -Path $ConfigPath
    Initialize-SpoorLog -Path $config.Logging.Path -Level $config.Logging.Level -RetentionDays $config.Logging.RetentionDays

    $kluisCommand = Get-SpoorEnvironmentCommand -Environment $config.Environment -Operation 'InitializeVault'
    $registratieCommand = Get-SpoorEnvironmentCommand -Environment $config.Environment -Operation 'Register'

    if (-not $PSCmdlet.ShouldProcess($RegistrationPath, "Doel-pc's registreren")) {
        return
    }

    & $kluisCommand -Config $config -Confirm:$false | Out-Null

    $parameters = @{
        Config             = $config
        RegistrationPath   = $RegistrationPath
        KeepCredentialFile = $KeepCredentialFile
        Confirm            = $false
    }
    if ($ComputerName) {
        $parameters.ComputerName = $ComputerName
    }
    $resultaten = & $registratieCommand @parameters
    foreach ($resultaat in @($resultaten)) {
        $resultaat.PSObject.TypeNames.Insert(0, 'Spoor.RegistrationResult')
    }

    $geregistreerd = @($resultaten | Where-Object { $_.Status -eq 'Geregistreerd' } | ForEach-Object { $_.ComputerName })
    if ($geregistreerd.Count -gt 0 -and -not $SkipConnectionTest) {
        # Enkel uitvoeren (de verbinding loggen/testen); de uitvoer van DEZE functie bestaat
        # bewust uit één soort objecten (Spoor.RegistrationResult), niet uit een mix met
        # Test-SpoorConnection's eigen resultaten.
        Test-SpoorConnection -ConfigPath $ConfigPath -ComputerName $geregistreerd | Out-Null
    }

    $resultaten
}
