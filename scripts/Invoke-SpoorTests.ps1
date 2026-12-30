<#
.SYNOPSIS
    Draait PSScriptAnalyzer en Pester voor het Spoor-project en geeft een samenvatting.

.DESCRIPTION
    Analyseert alle code in src/ met PSScriptAnalyzer (volgens PSScriptAnalyzerSettings.psd1)
    en draait daarna alle Pester-tests in tests/. Sluit af met exitcode 1 zodra er
    PSScriptAnalyzer-meldingen zijn of Pester-tests falen, zodat dit script later
    bruikbaar is in een CI-pijplijn.

.PARAMETER IncludeIntegration
    Draait ook de integratietests (tag 'Integration'). Die voeren de collectors echt uit op
    deze pc. Dat wijzigt niets, maar duurt enkele minuten; daarom standaard uit.

.EXAMPLE
    pwsh -NoProfile -File scripts/Invoke-SpoorTests.ps1

    Draait de kwaliteitscontrole (zonder integratietests) en toont een samenvatting.

.EXAMPLE
    pwsh -NoProfile -File scripts/Invoke-SpoorTests.ps1 -IncludeIntegration

    Draait de volledige kwaliteitscontrole, met de integratietests.
#>
[CmdletBinding()]
param(
    [Parameter()]
    [switch]
    $IncludeIntegration
)

Set-StrictMode -Version Latest

# Pester 6 is VEREIST, niet enkel "aanbevolen": Pester 5 en ouder vallen bij een gemockte
# cmdlet die geen enkele -ParameterFilter matcht STILZWIJGEND terug op de ECHTE cmdlet (Pester 6
# geeft dan een duidelijke fout, zie memory/Pester 6-mock-gotchas); met Pester 5 zouden tests
# dus OF per ongeluk echte systeemaanroepen doen, OF stilzwijgend verkeerde/groene resultaten
# geven in plaats van eerlijk te falen. Elk Windows-account heeft zijn EIGEN modulemap (zie
# $env:PSModulePath), dus "op deze pc" betekent niet automatisch "voor elk account hier".
try {
    Import-Module -Name Pester -MinimumVersion 6.0 -ErrorAction Stop
} catch {
    $geinstalleerd = Get-Module -Name Pester -ListAvailable -ErrorAction SilentlyContinue | Sort-Object -Property Version -Descending | Select-Object -First 1
    $gevonden = if ($geinstalleerd) { "enkel Pester $($geinstalleerd.Version)" } else { 'helemaal geen Pester' }
    Write-Information "Spoor: Pester 6 of hoger is vereist, maar dit account (modulemap: $($env:PSModulePath)) heeft $gevonden beschikbaar. Installeer Pester 6 voor dit account met: Install-Module -Name Pester -MinimumVersion 6.0 -Scope CurrentUser -Force -SkipPublisherCheck" -InformationAction Continue
    exit 1
}

$projectRoot = Split-Path -Path $PSScriptRoot -Parent
$srcPath = Join-Path -Path $projectRoot -ChildPath 'src'
$testsPath = Join-Path -Path $projectRoot -ChildPath 'tests'
$settingsPath = Join-Path -Path $projectRoot -ChildPath 'PSScriptAnalyzerSettings.psd1'

Write-Information "Spoor: PSScriptAnalyzer draait op '$srcPath'..." -InformationAction Continue
$analyzerResultaten = @(Invoke-ScriptAnalyzer -Path $srcPath -Settings $settingsPath -Recurse)

if ($analyzerResultaten) {
    $analyzerResultaten | Format-Table -AutoSize | Out-String | Write-Information -InformationAction Continue
}

Write-Information "Spoor: Pester-tests draaien op '$testsPath'..." -InformationAction Continue
$pesterConfiguratie = New-PesterConfiguration
$pesterConfiguratie.Run.Path = $testsPath
$pesterConfiguratie.Run.PassThru = $true
$pesterConfiguratie.Output.Verbosity = 'Detailed'
if (-not $IncludeIntegration) {
    $pesterConfiguratie.Filter.ExcludeTag = 'Integration'
}

$pesterResultaten = Invoke-Pester -Configuration $pesterConfiguratie

Write-Information '--- Samenvatting ---' -InformationAction Continue
Write-Information "PSScriptAnalyzer: $($analyzerResultaten.Count) melding(en)" -InformationAction Continue
Write-Information "Pester: $($pesterResultaten.PassedCount) geslaagd, $($pesterResultaten.FailedCount) gefaald, $($pesterResultaten.SkippedCount) overgeslagen" -InformationAction Continue

if ($analyzerResultaten.Count -gt 0 -or $pesterResultaten.FailedCount -gt 0) {
    Write-Information 'Spoor: kwaliteitscontrole FAALT.' -InformationAction Continue
    exit 1
}

Write-Information 'Spoor: kwaliteitscontrole geslaagd.' -InformationAction Continue
exit 0
