#Requires -Version 5.1

<#
.SYNOPSIS
    Zet logging aan/uit, of leest de status, via LOKAAL beleid (auditpol, register, wevtutil).

.DESCRIPTION
    Draait op de DOEL-pc: via de sessie (Invoke-Command, Enable-SpoorWorkgroupLogging.ps1 e.a.)
    of lokaal (-Local, via Get-SpoorLoggingStatus/Enable-SpoorLogging/Disable-SpoorLogging),
    altijd in Windows PowerShell 5.1. Daarom staat dit bestand hier, NIET rechtstreeks in
    Environments/Workgroup/: Spoor.psm1 laadt Environments/<Omgeving>/*.ps1 met -Depth 1 (zie
    Spoor.psm1), dus een bestand in de submap Remote/ (zoals Client/) wordt NOOIT door de
    module zelf ingelezen. De module stuurt in plaats daarvan de TEKST van dit bestand als
    scriptblock naar de doel-pc (of voert ze lokaal uit), net zoals Get-SpoorCollector dat met
    Collect.ps1 doet. Standalone: geen functies van Spoor, geen $PSScriptRoot (dit bestand
    staat niet op de doel-pc), geen PowerShell 7-syntax (??, ?., ternary, ...).

    WAAROM dit LOKAAL beleid is (en dus ook op Windows Home werkt): auditpol.exe wijzigt
    rechtstreeks de audit-instellingen die secpol.msc (Local Security Policy) op een Pro/
    Enterprise-editie ook zou wegschrijven, en de twee registersleutels hieronder zijn exact
    wat gpedit.msc (Local Group Policy) voor "Opdrachtregel in gebeurtenis voor het maken van
    processen" en "PowerShell-scriptblokregistratie inschakelen" zou instellen. Windows Home
    heeft geen secpol.msc/gpedit.msc, maar de onderliggende mechanismes (auditpol, het
    register) bestaan daar wél en werken identiek: dit script gebruikt dus nergens groepsbeleid
    (dat is iets voor een omgeving 'Domain', later), enkel wat ELKE Windows-editie al kan.

.PARAMETER Action
    'Enable', 'Disable' of 'GetStatus'.

.PARAMETER AuditSettings
    De gewenste instellingen (zie Logging.Audit in de configuratie en
    Private/Get-SpoorAuditSetting.ps1). Bij 'Enable' heeft elk onderdeel ook een Apply-vlag:
    de aanroeper heeft via ShouldProcess PER INSTELLING al beslist welke onderdelen effectief
    gewijzigd mogen worden (zie Enable-SpoorWorkgroupLogging.ps1); onderdelen zonder Apply = $true
    worden hier enkel gerapporteerd (Voor), nooit gewijzigd.

.EXAMPLE
    .\SpoorWorkgroupLoggingAction.ps1 -Action GetStatus -AuditSettings $instellingen
#>
[CmdletBinding()]
param(
    [string]
    $Action,

    [hashtable]
    $AuditSettings
)

$spoorBackupMap = 'C:\ProgramData\Spoor'
$spoorBackupBestand = Join-Path -Path $spoorBackupMap -ChildPath 'auditpol-backup.csv'
$spoorStatePad = 'HKLM:\SOFTWARE\Spoor\Logging'
$auditRegisterPad = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System\Audit'
$scriptBlockRegisterPad = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell\ScriptBlockLogging'
$beveiligingsLog = 'Security'

# ---------------------------------------------------------------- Wrapperfuncties
# Eén plaats die auditpol.exe/wevtutil.exe aanroept, met gewone PowerShell-parameters in
# plaats van ruwe tekstargumenten: makkelijker te lezen, en in de tests te mocken op naam
# (auditpol/wevtutil zelf; Pester kan ook een extern programma mocken) in plaats van op een
# exacte tekenreeks vol accolades en dubbele punten.

function Get-SpoorAuditSubcategorySetting {
    <#
    .SYNOPSIS
        Leest of Success/Failure van één audit-subcategorie aanstaan.
    #>
    param([string]$Guid)

    $regels = @(auditpol /get /subcategory:"$Guid" /r 2>&1)
    if ($LASTEXITCODE -ne 0 -or $regels.Count -lt 2) {
        return [PSCustomObject]@{ Success = $null; Failure = $null; Error = ($regels -join ' ').Trim() }
    }

    # auditpol /r geeft CSV met kolom "Inclusion Setting": 'No Auditing', 'Success',
    # 'Failure' of 'Success and Failure'. Die tekst zelf is NIET vertaald.
    $rij = $regels | ConvertFrom-Csv | Select-Object -First 1
    $instelling = "$($rij.'Inclusion Setting')"
    return [PSCustomObject]@{
        Success = ($instelling -match 'Success')
        Failure = ($instelling -match 'Failure')
        Error   = $null
    }
}

function Set-SpoorAuditSubcategorySetting {
    <#
    .SYNOPSIS
        Zet Success/Failure van één audit-subcategorie.
    #>
    # De aanroeper (Enable-SpoorLoggingResult, via het Apply-vlag) besliste al PER INSTELLING of
    # dit mag gebeuren: dat is waar ShouldProcess voor deze wijziging hoort (zie
    # Enable-SpoorWorkgroupLogging.ps1, dat wél SupportsShouldProcess heeft); dit is enkel de
    # uitvoering zelf.
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'De aanroeper (Enable-SpoorWorkgroupLogging, via het Apply-vlag) heeft al per instelling ShouldProcess aangeroepen; dit is enkel de uitvoering.')]
    param([string]$Guid, [bool]$Success, [bool]$Failure)

    $succesWaarde = 'disable'
    if ($Success) { $succesWaarde = 'enable' }
    $faalWaarde = 'disable'
    if ($Failure) { $faalWaarde = 'enable' }

    auditpol /set /subcategory:"$Guid" /success:$succesWaarde /failure:$faalWaarde | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw "auditpol /set voor subcategorie $Guid is mislukt (exitcode $LASTEXITCODE)."
    }
}

function Backup-SpoorAuditPolicy {
    param([string]$Path)

    $map = Split-Path -Path $Path -Parent
    if (-not (Test-Path -LiteralPath $map)) {
        New-Item -ItemType Directory -Path $map -Force | Out-Null
    }
    auditpol /backup /file:"$Path" | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw "auditpol /backup is mislukt (exitcode $LASTEXITCODE). Er is NIETS gewijzigd."
    }
}

function Restore-SpoorAuditPolicy {
    param([string]$Path)

    auditpol /restore /file:"$Path" | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw "auditpol /restore is mislukt (exitcode $LASTEXITCODE)."
    }
}

function Get-SpoorRegistryDword {
    param([string]$Path, [string]$Name)

    $waarde = Get-ItemProperty -Path $Path -Name $Name -ErrorAction SilentlyContinue
    if ($null -eq $waarde -or $null -eq $waarde.$Name) {
        return $null
    }
    return [int]$waarde.$Name
}

function Set-SpoorRegistryDword {
    # Zie de uitleg bij Set-SpoorAuditSubcategorySetting hierboven: de aanroeper besliste al
    # (via Apply/ShouldProcess) of dit mag gebeuren.
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'De aanroeper (Enable-SpoorWorkgroupLogging, via het Apply-vlag) heeft al per instelling ShouldProcess aangeroepen; dit is enkel de uitvoering.')]
    param([string]$Path, [string]$Name, [int]$Value)

    if (-not (Test-Path -Path $Path)) {
        New-Item -Path $Path -Force | Out-Null
    }
    New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType DWord -Force | Out-Null
}

function Get-SpoorSecurityLogMaxSize {
    $regels = @(wevtutil gl $beveiligingsLog 2>&1)
    $regel = @($regels | Where-Object { $_ -match '^\s*maxSize:\s*(\d+)' } | Select-Object -First 1)
    if ($regel.Count -eq 0) {
        return $null
    }
    # Een NIEUWE -match (niet die van Where-Object hierboven, dat is een andere scope) vult
    # $Matches in de HUIDIGE scope.
    if ($regel[0] -match '^\s*maxSize:\s*(\d+)') {
        return [long]$Matches[1]
    }
    return $null
}

function Set-SpoorSecurityLogMaxSize {
    # Zie de uitleg bij Set-SpoorAuditSubcategorySetting hierboven.
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'De aanroeper (Enable-SpoorWorkgroupLogging, via het Apply-vlag) heeft al per instelling ShouldProcess aangeroepen; dit is enkel de uitvoering.')]
    param([long]$Bytes)

    wevtutil sl $beveiligingsLog "/ms:$Bytes" | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw "wevtutil sl $beveiligingsLog /ms:$Bytes is mislukt (exitcode $LASTEXITCODE)."
    }
}

# ---------------------------------------------------------------- Back-up (enkel de eerste keer)

function Backup-SpoorLoggingStateIfNeeded {
    <#
    .DESCRIPTION
        Zoals Set-SpoorClientTokenPolicy in Client/SpoorClient.Functions.ps1 (deel 2): de
        oorspronkelijke staat wordt ENKEL bij de EERSTE uitvoering bewaard. Een tweede
        Enable-aanroep (bv. om een bijkomende instelling aan te zetten) zou anders de AL
        GEWIJZIGDE staat als "oorspronkelijk" bewaren, waardoor Disable niet meer exact kan
        terugzetten.
    #>
    if (Test-Path -Path $spoorStatePad) {
        return
    }

    # EERST de auditpolicy back-uppen: gaat dat mis, dan is er hieronder nog niets gewijzigd.
    Backup-SpoorAuditPolicy -Path $spoorBackupBestand

    $teBewarenCmdLine = 'BestondNiet'
    $huidigeCmdLine = Get-SpoorRegistryDword -Path $auditRegisterPad -Name 'ProcessCreationIncludeCmdLine_Enabled'
    if ($null -ne $huidigeCmdLine) {
        $teBewarenCmdLine = [string]$huidigeCmdLine
    }

    $teBewarenSbl = 'BestondNiet'
    $huidigeSbl = Get-SpoorRegistryDword -Path $scriptBlockRegisterPad -Name 'EnableScriptBlockLogging'
    if ($null -ne $huidigeSbl) {
        $teBewarenSbl = [string]$huidigeSbl
    }

    $teBewarenLogSize = 'BestondNiet'
    $huidigeLogSize = Get-SpoorSecurityLogMaxSize
    if ($null -ne $huidigeLogSize) {
        $teBewarenLogSize = [string]$huidigeLogSize
    }

    New-Item -Path $spoorStatePad -Force | Out-Null
    New-ItemProperty -Path $spoorStatePad -Name 'PreviousProcessCreationIncludeCmdLine' -Value $teBewarenCmdLine -PropertyType String -Force | Out-Null
    New-ItemProperty -Path $spoorStatePad -Name 'PreviousEnableScriptBlockLogging' -Value $teBewarenSbl -PropertyType String -Force | Out-Null
    New-ItemProperty -Path $spoorStatePad -Name 'PreviousSecurityLogMaxSizeBytes' -Value $teBewarenLogSize -PropertyType String -Force | Out-Null
}

# ---------------------------------------------------------------- GetStatus

function Get-SpoorLoggingStatusResult {
    param($AuditSettings)

    $items = New-Object -TypeName 'System.Collections.Generic.List[PSCustomObject]'

    foreach ($subcat in $AuditSettings.Subcategories) {
        $huidig = Get-SpoorAuditSubcategorySetting -Guid $subcat.Guid
        $huidigTekst = "Success=$($huidig.Success), Failure=$($huidig.Failure)"
        $isOk = ($huidig.Success -eq $subcat.Success) -and ($huidig.Failure -eq $subcat.Failure)
        if ($huidig.Error) {
            $huidigTekst = "onbekend ($($huidig.Error))"
            $isOk = $false
        }
        $items.Add([PSCustomObject]@{
                Key     = "Audit:$($subcat.Guid)"
                Name    = "Audit '$($subcat.Name)'"
                Desired = "Success=$($subcat.Success), Failure=$($subcat.Failure)"
                Current = $huidigTekst
                IsOk    = $isOk
            })
    }

    $cmdLine = Get-SpoorRegistryDword -Path $auditRegisterPad -Name 'ProcessCreationIncludeCmdLine_Enabled'
    $items.Add([PSCustomObject]@{
            Key     = 'Registry:ProcessCreationIncludeCmdLine'
            Name    = 'Opdrachtregel in 4688 (ProcessCreationIncludeCmdLine_Enabled)'
            Desired = '1'
            Current = "$cmdLine"
            IsOk    = ($cmdLine -eq 1)
        })

    $sbl = Get-SpoorRegistryDword -Path $scriptBlockRegisterPad -Name 'EnableScriptBlockLogging'
    $items.Add([PSCustomObject]@{
            Key     = 'Registry:ScriptBlockLogging'
            Name    = 'PowerShell Script Block Logging'
            Desired = '1'
            Current = "$sbl"
            IsOk    = ($sbl -eq 1)
        })

    $gewensteBytes = [long]$AuditSettings.SecurityLogMaxSizeMB * 1MB
    $huidigeBytes = Get-SpoorSecurityLogMaxSize
    $huidigeBytesTekst = 'onbekend'
    if ($null -ne $huidigeBytes) {
        $huidigeBytesTekst = "$([math]::Round($huidigeBytes / 1MB)) MB"
    }
    $items.Add([PSCustomObject]@{
            Key     = 'SecurityLogMaxSize'
            Name    = 'Maximale grootte van het Security-logboek'
            Desired = "$($AuditSettings.SecurityLogMaxSizeMB) MB"
            Current = $huidigeBytesTekst
            IsOk    = ($null -ne $huidigeBytes -and $huidigeBytes -ge $gewensteBytes)
        })

    return [PSCustomObject]@{
        ComputerName = $env:COMPUTERNAME
        Items        = $items.ToArray()
    }
}

# ---------------------------------------------------------------- Enable

function Enable-SpoorLoggingResult {
    param($AuditSettings)

    # ALTIJD eerst back-uppen, ook als bij DEZE aanroep toevallig niets effectief wijzigt
    # (bv. enkel instellingen die al goed stonden werden goedgekeurd): de back-up moet er
    # staan VOOR de eerste echte wijziging, niet pas nadat er iets misliep.
    Backup-SpoorLoggingStateIfNeeded

    $items = New-Object -TypeName 'System.Collections.Generic.List[PSCustomObject]'

    foreach ($subcat in $AuditSettings.Subcategories) {
        $voor = Get-SpoorAuditSubcategorySetting -Guid $subcat.Guid
        $voorTekst = "Success=$($voor.Success), Failure=$($voor.Failure)"
        if ($voor.Error) {
            $voorTekst = "onbekend ($($voor.Error))"
        }
        $gewijzigd = $false
        if ($subcat.Apply -and (($voor.Success -ne $subcat.Success) -or ($voor.Failure -ne $subcat.Failure))) {
            Set-SpoorAuditSubcategorySetting -Guid $subcat.Guid -Success $subcat.Success -Failure $subcat.Failure
            $gewijzigd = $true
        }
        $items.Add([PSCustomObject]@{
                Key       = "Audit:$($subcat.Guid)"
                Name      = "Audit '$($subcat.Name)'"
                Voor      = $voorTekst
                Na        = "Success=$($subcat.Success), Failure=$($subcat.Failure)"
                Gewijzigd = $gewijzigd
            })
    }

    $voorCmdLine = Get-SpoorRegistryDword -Path $auditRegisterPad -Name 'ProcessCreationIncludeCmdLine_Enabled'
    $gewijzigdCmdLine = $false
    if ($AuditSettings.ApplyIncludeCommandLine -and $voorCmdLine -ne 1) {
        Set-SpoorRegistryDword -Path $auditRegisterPad -Name 'ProcessCreationIncludeCmdLine_Enabled' -Value 1
        $gewijzigdCmdLine = $true
    }
    $items.Add([PSCustomObject]@{
            Key       = 'Registry:ProcessCreationIncludeCmdLine'
            Name      = 'Opdrachtregel in 4688 (ProcessCreationIncludeCmdLine_Enabled)'
            Voor      = "$voorCmdLine"
            Na        = '1'
            Gewijzigd = $gewijzigdCmdLine
        })

    $voorSbl = Get-SpoorRegistryDword -Path $scriptBlockRegisterPad -Name 'EnableScriptBlockLogging'
    $gewijzigdSbl = $false
    if ($AuditSettings.ApplyScriptBlockLogging -and $voorSbl -ne 1) {
        Set-SpoorRegistryDword -Path $scriptBlockRegisterPad -Name 'EnableScriptBlockLogging' -Value 1
        $gewijzigdSbl = $true
    }
    $items.Add([PSCustomObject]@{
            Key       = 'Registry:ScriptBlockLogging'
            Name      = 'PowerShell Script Block Logging'
            Voor      = "$voorSbl"
            Na        = '1'
            Gewijzigd = $gewijzigdSbl
        })

    $voorBytes = Get-SpoorSecurityLogMaxSize
    $voorBytesTekst = 'onbekend'
    if ($null -ne $voorBytes) {
        $voorBytesTekst = "$([math]::Round($voorBytes / 1MB)) MB"
    }
    $gewensteBytes = [long]$AuditSettings.SecurityLogMaxSizeMB * 1MB
    $gewijzigdLog = $false
    # NOOIT verkleinen: staat de huidige grootte al boven het gewenste minimum, dan blijft ze zo.
    if ($AuditSettings.ApplyLogMaxSize -and ($null -eq $voorBytes -or $voorBytes -lt $gewensteBytes)) {
        Set-SpoorSecurityLogMaxSize -Bytes $gewensteBytes
        $gewijzigdLog = $true
    }
    $items.Add([PSCustomObject]@{
            Key       = 'SecurityLogMaxSize'
            Name      = 'Maximale grootte van het Security-logboek'
            Voor      = $voorBytesTekst
            Na        = "$($AuditSettings.SecurityLogMaxSizeMB) MB"
            Gewijzigd = $gewijzigdLog
        })

    return [PSCustomObject]@{
        ComputerName = $env:COMPUTERNAME
        Items        = $items.ToArray()
    }
}

# ---------------------------------------------------------------- Disable

function Disable-SpoorLoggingResult {
    if (-not (Test-Path -Path $spoorStatePad)) {
        throw "Spoor: er is op deze pc geen bewaarde oorspronkelijke staat ($spoorStatePad); Enable-SpoorLogging is hier nooit (succesvol) uitgevoerd."
    }
    if (-not (Test-Path -LiteralPath $spoorBackupBestand)) {
        throw "Spoor: de back-up '$spoorBackupBestand' ontbreekt; de audit-instellingen kunnen niet automatisch teruggezet worden. Zet ze met de hand terug en verwijder dan $spoorStatePad."
    }

    $bewaard = Get-ItemProperty -Path $spoorStatePad -ErrorAction Stop

    # EERST de audit-subcategorieën (via de back-up), DAARNA pas de twee aparte
    # registersleutels: zo blijft bij een fout halverwege duidelijk wat nog niet teruggezet is.
    Restore-SpoorAuditPolicy -Path $spoorBackupBestand

    if ($bewaard.PreviousProcessCreationIncludeCmdLine -eq 'BestondNiet') {
        Remove-ItemProperty -Path $auditRegisterPad -Name 'ProcessCreationIncludeCmdLine_Enabled' -ErrorAction SilentlyContinue
    } else {
        Set-SpoorRegistryDword -Path $auditRegisterPad -Name 'ProcessCreationIncludeCmdLine_Enabled' -Value ([int]$bewaard.PreviousProcessCreationIncludeCmdLine)
    }

    if ($bewaard.PreviousEnableScriptBlockLogging -eq 'BestondNiet') {
        Remove-ItemProperty -Path $scriptBlockRegisterPad -Name 'EnableScriptBlockLogging' -ErrorAction SilentlyContinue
    } else {
        Set-SpoorRegistryDword -Path $scriptBlockRegisterPad -Name 'EnableScriptBlockLogging' -Value ([int]$bewaard.PreviousEnableScriptBlockLogging)
    }

    # De loggrootte zelf NOOIT verkleinen (zie Enable): bij het terugdraaien geldt dat niet
    # langer, want dan willen we net terug naar de oorspronkelijke (kleinere) waarde.
    if ($bewaard.PreviousSecurityLogMaxSizeBytes -ne 'BestondNiet') {
        Set-SpoorSecurityLogMaxSize -Bytes ([long]$bewaard.PreviousSecurityLogMaxSizeBytes)
    }

    Remove-Item -LiteralPath $spoorBackupBestand -Force -ErrorAction SilentlyContinue
    Remove-Item -Path $spoorStatePad -Recurse -Force -ErrorAction SilentlyContinue

    return [PSCustomObject]@{
        ComputerName = $env:COMPUTERNAME
        Items        = @()
    }
}

# ---------------------------------------------------------------- Uitvoeren

switch ($Action) {
    'Enable' { Enable-SpoorLoggingResult -AuditSettings $AuditSettings }
    'Disable' { Disable-SpoorLoggingResult }
    'GetStatus' { Get-SpoorLoggingStatusResult -AuditSettings $AuditSettings }
    default { throw "Spoor: onbekende Action '$Action' voor SpoorWorkgroupLoggingAction. Verwacht: Enable, Disable of GetStatus." }
}
