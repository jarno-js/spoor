function Show-SpoorConsole {
    <#
    .SYNOPSIS
        Opent de grafische beheerconsole van Spoor.

    .DESCRIPTION
        Een WPF-venster (XAML, zie Gui/SpoorConsole.xaml) bovenop de bestaande publieke
        functies van Spoor: de GUI roept enkel Test-SpoorPrerequisite, Invoke-SpoorCollection,
        Invoke-SpoorContainment, enzovoort aan, net zoals een gebruiker dat vanaf de
        opdrachtregel zou doen. Er zit geen eigen verzamel-/analyse-/isolatielogica in de GUI.

        CONFIGURATIE: zonder -ConfigPath geldt eerst $env:SPOOR_CONFIG, en anders
        'config\Spoor.config.psd1' naast de module (zie Resolve-SpoorGuiConfigPath hieronder).
        Nadien wordt $env:SPOOR_CONFIG op het GEVONDEN pad gezet VOOR er ook maar één Spoor-
        functie aangeroepen wordt: zo gebruiken alle tabbladen (en elke actie die zelf weer
        Get-SpoorConfig aanroept, bv. in een achtergrondtaak) gegarandeerd DEZELFDE configuratie
        als wat bovenaan het venster te zien is, ook al resolvet Get-SpoorConfig zijn eigen
        standaardpad anders (de HUIDIGE map, niet "naast de module").

        STA-RUNSPACE: WPF vereist een STA-thread (Single-Threaded Apartment: COM-onderdelen
        die WPF intern gebruikt - o.a. voor de klembordtoegang van TextBox en sommige
        besturingselementen - werken enkel zo). Windows PowerShell 5.1 start interactief
        standaard al in STA, maar PowerShell 7 (pwsh, hier de enige ondersteunde shell voor
        deze module) start STANDAARD in MTA (MultiThreaded Apartment), tenzij `pwsh -sta`
        expliciet gebruikt werd. Deze functie moet dus zelf controleren of de HUIDIGE thread
        al STA is; zo niet, dan start ze een VOLLEDIG NIEUWE, EIGEN runspace met
        ApartmentState = 'Sta', importeert Spoor daar opnieuw, en voert het venster DAAR uit
        (synchroon, .Invoke(), zodat deze functie pas teruggeeft als het venster weer sloot) -
        in plaats van de bestaande thread/runspace achteraf van apartment state te laten
        veranderen (dat kan niet meer nadat een thread al gestart is).

        Show-SpoorConsoleWindow (hieronder, in hetzelfde bestand) bevat de eigenlijke
        venster-logica, maar wordt NERGENS apart geëxporteerd (enkel de bestandsnaam
        'Show-SpoorConsole' staat in Spoor.psd1's FunctionsToExport): dat is bewust, net als
        ConvertTo-IsoDate binnen Collectors/Accounts/Collect.ps1 een interne hulpfunctie is.
        Een NIEUWE runspace (ook de STA-runspace hierboven) ziet die functie na Import-Module
        daardoor NOOIT rechtstreeks (private functies bestaan enkel in de sessiestatus van de
        module zelf, zie Invoke-SpoorParallelCollection.ps1 voor dezelfde beperking/oplossing):
        ze wordt daarom altijd via het moduleobject zelf aangeroepen (& $module { ... }), het
        exact mechanisme waarmee Pester's InModuleScope een private functie bereikt.

        WPF VROEG LADEN: Add-Type voor PresentationFramework/PresentationCore/WindowsBase
        gebeurt HIER, als allereerste stap, VOOR er ook maar iets van de module aangeroepen
        wordt. Reden: Initialize-SpoorGuiWindow (Private/Gui/Gui.Window.ps1) heeft een
        [OutputType(...)]-attribuut; zo'n attribuut wordt opgelost op het moment dat die functie
        voor het EERST aangeroepen wordt. In een VERS pwsh-proces (geen enkele eerdere WPF-
        aanroep in deze sessie) bestond het type System.Windows.Window dan nog nergens, wat
        "Unable to find type [System.Windows.Window]" gaf, gevolgd door "You cannot call a
        method on a null-valued expression" (het venster werd nooit teruggegeven). Dit werkte
        toevallig wel in testsessies, omdat andere tests WPF daar al eerder geladen hadden. Ook
        de STA-runspace hieronder laadt WPF daarom opnieuw zelf (een nieuwe runspace deelt verder
        niets, maar geladen .NET-assembly's zijn PROCESBREED: eenmaal geladen in één runspace
        blijven ze voor de rest van het proces beschikbaar - dit is dus puur een extra vangnet,
        voor het geval deze STA-runspace ooit zonder de hoofdthread opgestart zou worden).

    .PARAMETER ConfigPath
        Optioneel pad naar het .psd1-configuratiebestand. Zonder deze parameter: $env:SPOOR_CONFIG,
        en anders 'config\Spoor.config.psd1' naast de module.

    .EXAMPLE
        Show-SpoorConsole

        Opent de beheerconsole met de standaardconfiguratie.

    .EXAMPLE
        Show-SpoorConsole -ConfigPath 'C:\Spoor\config\Demo.psd1'

        Opent de beheerconsole met een specifiek configuratiebestand.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter()]
        [string]
        $ConfigPath
    )

    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms -ErrorAction Stop

    $opgelostPad = Resolve-SpoorGuiConfigPath -ConfigPath $ConfigPath
    $env:SPOOR_CONFIG = $opgelostPad

    $module = Get-Module -Name 'Spoor' | Select-Object -First 1

    if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -eq [System.Threading.ApartmentState]::STA) {
        & $module { param($Pad) Show-SpoorConsoleWindow -ConfigPath $Pad } $opgelostPad
        return
    }

    Write-Verbose 'Spoor: de huidige thread is geen STA; de GUI start in een eigen STA-runspace.'
    $manifestPad = $module.Path
    $staRunspace = [runspacefactory]::CreateRunspace()
    $staRunspace.ApartmentState = [System.Threading.ApartmentState]::STA
    $staRunspace.ThreadOptions = [System.Management.Automation.Runspaces.PSThreadOptions]::ReuseThread
    $staRunspace.Open()

    try {
        $ps = [powershell]::Create()
        $ps.Runspace = $staRunspace
        [void]$ps.AddScript({
                param($ManifestPad, $Pad)
                # Zie de WPF-VROEG-LADEN-uitleg hierboven: vóór Import-Module, vóór enige
                # WPF-type ergens in de module gebruikt wordt (ook al is dat normaal al gebeurd
                # in de hoofdthread - dit is een extra vangnet voor deze eigen runspace).
                Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms -ErrorAction Stop
                Import-Module -Name $ManifestPad -Force -ErrorAction Stop
                $module = Get-Module -Name 'Spoor' | Select-Object -First 1
                & $module { param($Pad) Show-SpoorConsoleWindow -ConfigPath $Pad } $Pad
            }).AddArgument($manifestPad).AddArgument($opgelostPad)

        # .Invoke() (synchroon): Show-SpoorConsole geeft pas terug als het venster weer sloot,
        # net als een normale ShowDialog()-aanroep vanuit de aanroepende shell zelf zou doen.
        $ps.Invoke() | Out-Null
        if ($ps.Streams.Error.Count -gt 0) {
            throw $ps.Streams.Error[0]
        }
    } finally {
        $ps.Dispose()
        $staRunspace.Close()
        $staRunspace.Dispose()
    }
}

function Resolve-SpoorGuiConfigPath {
    <#
    .SYNOPSIS
        Bepaalt welk configuratiebestand Show-SpoorConsole gebruikt.

    .DESCRIPTION
        Volgorde: -ConfigPath > $env:SPOOR_CONFIG > 'config\Spoor.config.psd1' naast de module
        (twee niveaus boven dit bestand: src\Spoor\Public\ -> src\Spoor\ -> de repo-/moduleroot).
        Dit is BEWUST ANDERS dan Get-SpoorConfig's eigen standaardpad (de HUIDIGE werkmap): een
        GUI heeft geen vaste, voorspelbare werkmap (ze kan vanaf eender waar gestart worden),
        dus "naast de module" is hier de enige stabiele standaardlocatie. Gooit een duidelijke
        fout als er, ook met deze regels, geen bestaand bestand gevonden wordt - vóór er ook
        maar iets van de GUI opgebouwd wordt.

    .PARAMETER ConfigPath
        De expliciet opgegeven -ConfigPath van Show-SpoorConsole, of $null/leeg.

    .EXAMPLE
        Resolve-SpoorGuiConfigPath -ConfigPath $null
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter()]
        [AllowNull()]
        [AllowEmptyString()]
        [string]
        $ConfigPath
    )

    $kandidaat = $ConfigPath
    if (-not $kandidaat) {
        $kandidaat = $env:SPOOR_CONFIG
    }
    if (-not $kandidaat) {
        # $PSScriptRoot is hier ...\src\Spoor\Public; drie niveaus omhoog is de repo-/
        # projectroot (...\), waar config\Spoor.config.psd1 naast src\ staat.
        $projectRoot = Split-Path -Path (Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent) -Parent
        $kandidaat = Join-Path -Path $projectRoot -ChildPath 'config\Spoor.config.psd1'
    }

    if (-not (Test-Path -LiteralPath $kandidaat -PathType Leaf)) {
        throw "Spoor: geen configuratiebestand gevonden op '$kandidaat'. Geef -ConfigPath op, zet `$env:SPOOR_CONFIG, of plaats config\Spoor.config.psd1 naast de module."
    }
    return (Resolve-Path -LiteralPath $kandidaat).ProviderPath
}

function Show-SpoorConsoleWindow {
    <#
    .SYNOPSIS
        Bouwt en toont het venster van Show-SpoorConsole. Interne functie, zie Show-SpoorConsole.

    .DESCRIPTION
        Het eigenlijke opbouwen van het venster (XAML, gedeelde venstertoestand, elk tabblad
        koppelen) staat in Initialize-SpoorGuiWindow (Private/Gui/Gui.Window.ps1): dat is
        losgetrokken van ShowDialog() zodat een test het venster kan opbouwen en knoppen kan
        laten "klikken" zonder het venster ooit echt te tonen (zie
        tests/Gui/ShowSpoorConsole.Clicks.Tests.ps1). Draait altijd al in een STA-thread (zie
        Show-SpoorConsole hierboven): deze functie controleert dat zelf niet nogmaals.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]
        [string]
        $ConfigPath
    )

    $venster = Initialize-SpoorGuiWindow -ConfigPath $ConfigPath
    [void]$venster.ShowDialog()
}
