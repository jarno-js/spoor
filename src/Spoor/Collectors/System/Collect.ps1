<#
.SYNOPSIS
    Collector C6: algemene gegevens van de pc.

.DESCRIPTION
    Draait op de doel-pc in Windows PowerShell 5.1, standalone, en leest enkel. Geeft één
    object terug. Kan één bron niet gelezen worden, dan blijven enkel die velden leeg en
    staat de reden in Error.

.PARAMETER Options
    Deze collector heeft geen opties; de parameter hoort bij het collectorcontract.

.EXAMPLE
    .\Collect.ps1 -Options @{}
#>
[CmdletBinding()]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'Options', Justification = 'Verplicht volgens het collectorcontract; deze collector heeft geen opties.')]
param(
    [hashtable]
    $Options
)

$resultaat = [ordered]@{
    ComputerName   = $env:COMPUTERNAME
    PartOfDomain   = $null
    Domain         = $null
    Workgroup      = $null
    OSCaption      = $null
    OSEdition      = $null
    OSVersion      = $null
    OSBuild        = $null
    InstallDate    = $null
    LastBootUpTime = $null
    UptimeHours    = $null
    TimeZoneId     = $null
    UtcOffset      = $null
    Manufacturer   = $null
    Model          = $null
    Processor      = $null
    MemoryGB       = $null
    PSVersion      = $PSVersionTable.PSVersion.ToString()
    CurrentTimeUtc = $null
    Error          = $null
}
$fouten = @()

try {
    $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
    $resultaat.OSCaption = $os.Caption
    # 'Microsoft Windows 11 Pro' -> 'Pro'
    $resultaat.OSEdition = ($os.Caption -replace '^Microsoft Windows \d+\s*', '').Trim()
    $resultaat.OSVersion = $os.Version
    $resultaat.OSBuild = [int]$os.BuildNumber
    $resultaat.InstallDate = $os.InstallDate.ToUniversalTime().ToString('o')
    $resultaat.LastBootUpTime = $os.LastBootUpTime.ToUniversalTime().ToString('o')
    $resultaat.UptimeHours = [math]::Round(((Get-Date) - $os.LastBootUpTime).TotalHours, 1)
} catch {
    $fouten += "Besturingssysteem: $($_.Exception.Message)"
}

try {
    $computer = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop
    $resultaat.PartOfDomain = [bool]$computer.PartOfDomain
    # Windows zet in een werkgroep de naam van de werkgroep OOK in Domain; dat zou misleiden
    if ($computer.PartOfDomain) {
        $resultaat.Domain = $computer.Domain
    } else {
        $resultaat.Workgroup = $computer.Workgroup
    }
    $resultaat.Manufacturer = $computer.Manufacturer
    $resultaat.Model = $computer.Model
    $resultaat.MemoryGB = [math]::Round($computer.TotalPhysicalMemory / 1GB, 1)
} catch {
    $fouten += "Computer: $($_.Exception.Message)"
}

try {
    # Een pc kan meerdere fysieke processoren hebben
    $processors = @(Get-CimInstance -ClassName Win32_Processor -ErrorAction Stop)
    $resultaat.Processor = @($processors | ForEach-Object { "$($_.Name)".Trim() }) -join ', '
} catch {
    $fouten += "Processor: $($_.Exception.Message)"
}

try {
    $tijdzone = Get-TimeZone -ErrorAction Stop
    $resultaat.TimeZoneId = $tijdzone.Id
    # GetUtcOffset en niet BaseUtcOffset: die laatste houdt geen rekening met de zomertijd
    $verschil = $tijdzone.GetUtcOffset((Get-Date))
    $teken = '+'
    if ($verschil -lt [timespan]::Zero) {
        $teken = '-'
    }
    $resultaat.UtcOffset = '{0}{1:hh\:mm}' -f $teken, $verschil
} catch {
    $fouten += "Tijdzone: $($_.Exception.Message)"
}

if ($fouten.Count -gt 0) {
    $resultaat.Error = $fouten -join '; '
}

# Bewust als allerlaatste: de beheer-pc vergelijkt deze tijd met het moment waarop het
# resultaat aankomt. De duur van de CIM-opvragingen hierboven zou anders meetellen als
# klokafwijking.
$resultaat.CurrentTimeUtc = (Get-Date).ToUniversalTime().ToString('o')

[PSCustomObject]$resultaat
