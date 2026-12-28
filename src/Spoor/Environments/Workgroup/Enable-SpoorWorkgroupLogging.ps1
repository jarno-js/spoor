function Enable-SpoorWorkgroupLogging {
    <#
    .SYNOPSIS
        Zet logging aan op doel-pc's (of lokaal), via LOKAAL beleid (auditpol, register, loggrootte).

    .DESCRIPTION
        Standaard staan belangrijke audits uit (o.a. procesaanmaak, geplande taken): zonder
        logging is er bij een incident geen bewijs. Deze functie zet, per pc, EERST een back-up
        (auditpol /backup en de oorspronkelijke registerwaarden/loggrootte in
        HKLM:\SOFTWARE\Spoor\Logging, enkel bij de EERSTE uitvoering, zoals
        Set-SpoorClientTokenPolicy in deel 2), en wijzigt dan de instellingen uit
        Get-SpoorAuditSetting (Logging.Audit in de configuratie, aangevuld met
        standaardwaarden). Disable-SpoorWorkgroupLogging zet alles weer exact terug.

        De eigenlijke wijziging (auditpol, register, wevtutil) gebeurt ALTIJD in Windows
        PowerShell 5.1: via de sessie naar een doel-pc, of lokaal met -Local op deze pc (dan
        rechtstreeks, zonder sessie). Zie Remote/SpoorWorkgroupLoggingAction.ps1 voor waarom dat
        bestand apart staat, en voor de uitleg waarom dit LOKAAL beleid is (en dus ook op
        Windows Home werkt, zonder secpol.msc/gpedit.msc).

        SupportsShouldProcess PER INSTELLING: -WhatIf of -Confirm toont/vraagt voor elke
        audit-subcategorie, de opdrachtregel-instelling, Script Block Logging en de loggrootte
        apart, zodat je precies ziet wat er op elke pc zou wijzigen.

        Een fout bij één pc (bv. niet bereikbaar) houdt de andere pc's niet tegen.

    .PARAMETER Config
        De Spoor-configuratie (hashtable), bv. via Get-SpoorConfig.

    .PARAMETER ComputerName
        Enkel deze pc's. Standaard alle pc's uit de configuratie.

    .PARAMETER Local
        Zet logging aan op DEZE pc, zonder sessie.

    .EXAMPLE
        Enable-SpoorWorkgroupLogging -Config $config

        Zet logging aan op alle pc's uit de configuratie.

    .EXAMPLE
        Enable-SpoorWorkgroupLogging -Config $config -Local

        Zet logging aan op deze (beheer-)pc zelf.
    #>
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Remote')]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $Config,

        [Parameter(ParameterSetName = 'Remote')]
        [ValidatePattern('^[A-Za-z0-9-]{1,15}$')]
        [string[]]
        $ComputerName,

        [Parameter(Mandatory, ParameterSetName = 'Local')]
        [switch]
        $Local
    )

    $component = 'Environment:Workgroup'
    if ($Local) {
        $teDoen = @($env:COMPUTERNAME)
    } else {
        $teDoen = @($ComputerName | Where-Object { $_ })
        if ($teDoen.Count -eq 0) {
            $teDoen = @($Config.Computers | ForEach-Object { $_.Name })
        }
    }

    # De TEKST van het bestand wordt als scriptblock naar elke doel-pc gestuurd (net als een
    # collector), of hier lokaal uitgevoerd (zie Remote/SpoorWorkgroupLoggingAction.ps1 voor
    # waarom dit bestand daar en niet rechtstreeks in Environments/Workgroup/ staat).
    $actieScript = [scriptblock]::Create((Get-Content -LiteralPath (Join-Path -Path $PSScriptRoot -ChildPath 'Remote\SpoorWorkgroupLoggingAction.ps1') -Raw))
    $basisInstellingen = Get-SpoorAuditSetting -Config $Config

    foreach ($naam in $teDoen) {
        $status = 'Fout'
        $melding = ''
        $items = @()
        $sessie = $null

        try {
            # Per instelling een eigen ShouldProcess: de gebruiker ziet (of bevestigt) exact wat
            # er op DEZE pc zou wijzigen. Staat een instelling in de configuratie al uit (bv.
            # EnableScriptBlockLogging = $false), dan wordt er niet eens gevraagd: er is dan
            # niets om toe te passen.
            $instellingen = @{
                Subcategories           = @($basisInstellingen.Subcategories | ForEach-Object {
                        $subcat = @{ Guid = $_.Guid; Name = $_.Name; Success = $_.Success; Failure = $_.Failure }
                        $subcat.Apply = $PSCmdlet.ShouldProcess($naam, "Audit '$($subcat.Name)' instellen (Success=$($subcat.Success), Failure=$($subcat.Failure))")
                        $subcat
                    })
                ApplyIncludeCommandLine = $basisInstellingen.IncludeCommandLineInProcessCreation -and $PSCmdlet.ShouldProcess($naam, 'Opdrachtregel opnemen in procesaanmaak-gebeurtenissen (4688)')
                ApplyScriptBlockLogging = $basisInstellingen.EnableScriptBlockLogging -and $PSCmdlet.ShouldProcess($naam, 'PowerShell Script Block Logging inschakelen')
                SecurityLogMaxSizeMB    = $basisInstellingen.SecurityLogMaxSizeMB
                ApplyLogMaxSize         = $PSCmdlet.ShouldProcess($naam, "Maximale grootte van het Security-logboek naar minstens $($basisInstellingen.SecurityLogMaxSizeMB) MB brengen")
            }

            if ($WhatIfPreference) {
                # Niets echt uitvoeren: zelfs de back-up (hieronder, in de remote actie) is een
                # ECHTE wijziging op de doel-pc, en -WhatIf belooft dat er niets gebeurt.
                $status = 'Overgeslagen'
                $melding = 'Niet uitgevoerd (-WhatIf): toont enkel wat gewijzigd zou worden.'
                continue
            }

            if ($Local) {
                $antwoord = & $actieScript -Action 'Enable' -AuditSettings $instellingen
            } else {
                $sessie = New-SpoorWorkgroupSession -Config $Config -ComputerName $naam -ErrorAction Stop
                $antwoord = Invoke-Command -Session $sessie -ScriptBlock $actieScript -ArgumentList 'Enable', $instellingen -ErrorAction Stop
            }

            $items = @($antwoord.Items)
            $aantalGewijzigd = @($items | Where-Object Gewijzigd).Count
            $status = 'OK'
            $melding = "$aantalGewijzigd instelling(en) gewijzigd."
            Write-SpoorLog -Message "Logging aangezet op $naam ($aantalGewijzigd instelling(en) gewijzigd)." -Level Info -ComputerName $naam -Component $component
        } catch {
            $melding = $_.Exception.Message
            Write-SpoorLog -Message "Logging aanzetten op $naam mislukt: $melding" -Level Warning -ComputerName $naam -Component $component
        } finally {
            # Altijd sluiten: een open sessie blijft anders geheugen en een verbinding innemen
            if ($null -ne $sessie) {
                Remove-PSSession -Session $sessie -ErrorAction SilentlyContinue
            }
            [PSCustomObject]@{
                ComputerName = $naam
                Items        = $items
                Status       = $status
                Message      = $melding
            }
        }
    }
}
