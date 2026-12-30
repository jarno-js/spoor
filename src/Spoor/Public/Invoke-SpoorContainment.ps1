function Invoke-SpoorContainment {
    <#
    .SYNOPSIS
        Isoleert een of meerdere pc's van het netwerk: enkel de beheer-pc blijft erbij kunnen.

    .DESCRIPTION
        Generieke, omgeving-onafhankelijke functie: zoekt via Get-SpoorEnvironmentCommand de
        functie van de geconfigureerde omgeving op (operatie 'EnableIsolation') en voert die uit.
        Zie Environments/Workgroup/Enable-SpoorWorkgroupIsolation.ps1 voor de volledige uitleg
        van het veiligheidsnet (een geplande taak op de doel-pc draait de isolatie automatisch
        terug als de beheer-pc ze niet op tijd kan bevestigen).

        Schrijft, per pc, een registratie weg in '<Output.Path>\Containment\<PC>.json' (wie,
        wanneer, waarom, en de status) en — als er al een verzamelrun van die pc bestaat — een
        regel in de bewijsketen (custody.jsonl) van de MEEST RECENTE run: een isolatie tijdens of
        na een onderzoek is zelf een onderdeel van dat onderzoek en hoort dus in de bewijsketen.
        Een pc zonder eigen run (nog nooit verzameld) wordt gewoon overgeslagen, zonder fout.

        ConfirmImpact High: dit onderbreekt de normale netwerkwerking van de doel-pc.

        Een fout bij één pc houdt de andere pc's niet tegen.

    .PARAMETER ConfigPath
        Optioneel pad naar het configuratiebestand. Zie Get-SpoorConfig voor de zoekvolgorde.

    .PARAMETER ComputerName
        De pc('s) om te isoleren.

    .PARAMETER Isolate
        Verplicht (toekomstige uitbreidingen kunnen hier later andere acties aanbieden): voert de
        isolatie uit.

    .PARAMETER Reason
        Waarom deze pc('s) geïsoleerd worden. Komt in de registratie en op de doel-pc zelf (zie
        Get-SpoorContainmentStatus).

    .EXAMPLE
        Invoke-SpoorContainment -ComputerName 'PC-01' -Isolate -Reason 'Verdachte C2-verbinding'

        Isoleert PC-01 van het netwerk (vraagt bevestiging).

    .EXAMPLE
        Invoke-SpoorContainment -ComputerName 'PC-01' -Isolate -WhatIf

        Toont wat er zou wijzigen, zonder iets aan te passen.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    [OutputType([PSCustomObject])]
    # Pure doorgeef-functie; de echte ShouldProcess zit in de omgevingsfunctie
    # (Enable-SpoorWorkgroupIsolation), die -WhatIf/-Confirm hieronder doorgegeven krijgt.
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSShouldProcess', '', Justification = 'Pure doorgeef-functie; roept zelf geen systeemwijziging aan. De omgevingsfunctie die ze aanroept ondersteunt ShouldProcess wel degelijk.')]
    param(
        [Parameter()]
        [string]
        $ConfigPath,

        [Parameter(Mandatory)]
        [ValidatePattern('^[A-Za-z0-9-]{1,15}$')]
        [string[]]
        $ComputerName,

        [Parameter(Mandatory)]
        [switch]
        $Isolate,

        [Parameter()]
        [string]
        $Reason = 'Niet opgegeven.'
    )

    $InformationPreference = 'Continue'
    $component = 'Containment'

    $config = Get-SpoorConfig -Path $ConfigPath
    Initialize-SpoorLog -Path $config.Logging.Path -Level $config.Logging.Level -RetentionDays $config.Logging.RetentionDays
    $command = Get-SpoorEnvironmentCommand -Environment $config.Environment -Operation 'EnableIsolation'

    $parameters = @{ Config = $config; ComputerName = $ComputerName; Reason = $Reason }
    if ($PSBoundParameters.ContainsKey('WhatIf')) {
        $parameters.WhatIf = $WhatIfPreference
    }
    if ($PSBoundParameters.ContainsKey('Confirm')) {
        $parameters.Confirm = $ConfirmPreference
    }

    $resultaten = & $command @parameters

    foreach ($resultaat in @($resultaten)) {
        try {
            # IsolatedAtUtc betekent "sinds wanneer actief geïsoleerd": enkel bij Status 'OK'
            # (toegepast ÉN bevestigd, zie Enable-SpoorWorkgroupIsolation) is dat ook echt zo. Bij
            # 'Fout' (bv. ongeldige firewallregels) of 'Teruggedraaid' (het veiligheidsnet heeft
            # het zelf al ongedaan gemaakt) is deze pc NIET geïsoleerd, en zou een tijdstip hier
            # dat net ten onrechte laten lijken (zie Get-SpoorContainmentStatus/het rapport).
            $isolatedAtUtc = $null
            if ("$($resultaat.Status)" -eq 'OK') {
                $isolatedAtUtc = [datetime]::UtcNow.ToString('o')
            }
            $registratie = [PSCustomObject]@{
                ComputerName  = $resultaat.ComputerName
                Status        = $resultaat.Status
                Reason        = $Reason
                Examiner      = Get-SpoorExaminer
                IsolatedAtUtc = $isolatedAtUtc
                Message       = $resultaat.Message
            }
            $registratiePad = Get-SpoorContainmentPath -Config $config -ComputerName $resultaat.ComputerName
            $registratieMap = Split-Path -Path $registratiePad -Parent
            New-Item -ItemType Directory -Path $registratieMap -Force -ErrorAction Stop | Out-Null
            $registratie | ConvertTo-Json | Set-Content -LiteralPath $registratiePad -Encoding utf8 -ErrorAction Stop

            $laatsteRun = Get-SpoorLatestRunPath -Config $config -ComputerName $resultaat.ComputerName
            if ($null -ne $laatsteRun) {
                Add-SpoorCustodyEntry -Path $laatsteRun -Action 'Quarantaine' -Comment "$($resultaat.ComputerName): $($resultaat.Status). $($resultaat.Message)"
            }
        } catch {
            Write-SpoorLog -Message "De quarantaineregistratie van $($resultaat.ComputerName) kon niet weggeschreven worden: $($_.Exception.Message)" -Level Warning -ComputerName $resultaat.ComputerName -Component $component
        }

        $resultaat.PSObject.TypeNames.Insert(0, 'Spoor.ContainmentResult')
        $resultaat
    }
}
