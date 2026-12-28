function Undo-SpoorContainment {
    <#
    .SYNOPSIS
        Maakt de isolatie van Invoke-SpoorContainment ongedaan.

    .DESCRIPTION
        Generieke, omgeving-onafhankelijke functie: zoekt via Get-SpoorEnvironmentCommand de
        functie van de geconfigureerde omgeving op (operatie 'DisableIsolation') en voert die
        uit. Werkt de registratie in '<Output.Path>\Containment\<PC>.json' bij en voegt, als er
        een run van die pc bestaat, een regel toe aan de bewijsketen van de meest recente run.

        ConfirmImpact High: dit is één duidelijke alles-of-niets-bewerking per pc.

        Een fout bij één pc houdt de andere pc's niet tegen.

    .PARAMETER ConfigPath
        Optioneel pad naar het configuratiebestand. Zie Get-SpoorConfig voor de zoekvolgorde.

    .PARAMETER ComputerName
        De pc('s) waarvan de isolatie ongedaan gemaakt moet worden.

    .EXAMPLE
        Undo-SpoorContainment -ComputerName 'PC-01'

        Maakt de isolatie van PC-01 ongedaan (vraagt bevestiging).
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    [OutputType([PSCustomObject])]
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSShouldProcess', '', Justification = 'Pure doorgeef-functie; roept zelf geen systeemwijziging aan. De omgevingsfunctie die ze aanroept ondersteunt ShouldProcess wel degelijk.')]
    param(
        [Parameter()]
        [string]
        $ConfigPath,

        [Parameter(Mandatory)]
        [ValidatePattern('^[A-Za-z0-9-]{1,15}$')]
        [string[]]
        $ComputerName
    )

    $InformationPreference = 'Continue'
    $component = 'Containment'

    $config = Get-SpoorConfig -Path $ConfigPath
    Initialize-SpoorLog -Path $config.Logging.Path -Level $config.Logging.Level -RetentionDays $config.Logging.RetentionDays
    $command = Get-SpoorEnvironmentCommand -Environment $config.Environment -Operation 'DisableIsolation'

    $parameters = @{ Config = $config; ComputerName = $ComputerName }
    if ($PSBoundParameters.ContainsKey('WhatIf')) {
        $parameters.WhatIf = $WhatIfPreference
    }
    if ($PSBoundParameters.ContainsKey('Confirm')) {
        $parameters.Confirm = $ConfirmPreference
    }

    $resultaten = & $command @parameters

    foreach ($resultaat in @($resultaten)) {
        try {
            $registratiePad = Get-SpoorContainmentPath -Config $config -ComputerName $resultaat.ComputerName
            if (Test-Path -LiteralPath $registratiePad -PathType Leaf) {
                Remove-Item -LiteralPath $registratiePad -Force -ErrorAction Stop
            }

            $laatsteRun = Get-SpoorLatestRunPath -Config $config -ComputerName $resultaat.ComputerName
            if ($null -ne $laatsteRun) {
                Add-SpoorCustodyEntry -Path $laatsteRun -Action 'QuarantaineOngedaanGemaakt' -Comment "$($resultaat.ComputerName): $($resultaat.Status). $($resultaat.Message)"
            }
        } catch {
            Write-SpoorLog -Message "De quarantaineregistratie van $($resultaat.ComputerName) kon niet bijgewerkt worden: $($_.Exception.Message)" -Level Warning -ComputerName $resultaat.ComputerName -Component $component
        }

        $resultaat.PSObject.TypeNames.Insert(0, 'Spoor.ContainmentResult')
        $resultaat
    }
}
