<#
    Regressietest (tag 'Gui', enkel Windows) voor de bug: Show-SpoorConsole faalde in een VERS
    pwsh-proces (geen enkele voorgaande WPF-aanroep in die sessie) met "Unable to find type
    [System.Windows.Window]" gevolgd door "You cannot call a method on a null-valued expression".

    Oorzaak: Initialize-SpoorGuiWindow had [OutputType([System.Windows.Window])] - een
    TYPELITERAL die wordt opgelost op het moment dat de functie voor het EERST aangeroepen wordt,
    dus VOOR de Add-Type (die toen pas verderop IN diezelfde functie stond) ooit gedraaid had.
    Dit werkte toevallig wel in een sessie waar WPF al eerder geladen was (bv. een testrun waar
    een andere test al Add-Type voor PresentationFramework aanriep) - vandaar dat het in de
    normale testsuite niet opviel.

    Deze test moet in een ECHT NIEUW pwsh-proces draaien (niet InModuleScope/Import-Module in
    DEZE testsessie, die WPF allang geladen heeft via de andere Gui-tests): enkel zo'n vers
    proces reproduceert de oorspronkelijke bug. Show-SpoorConsole zelf blokkeert op ShowDialog();
    "zonder tonen testen" betekent hier dus: het kindproces LATEN DRAAIEN (het venster is dan
    gewoon zichtbaar aan het wachten) en controleren dat het NIET binnen enkele seconden
    gecrasht/afgesloten is, plus dat de foutstroom de bekende foutmeldingen niet bevat.
#>

BeforeDiscovery {
    $script:KanWpf = $IsWindows
}

Describe 'Show-SpoorConsole in een vers proces' -Tag 'Gui' -Skip:(-not $script:KanWpf) {
    BeforeAll {
        $script:ManifestPad = (Resolve-Path -LiteralPath (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psd1')).ProviderPath

        $script:OutputPath = Join-Path -Path $TestDrive -ChildPath 'Output'
        New-Item -ItemType Directory -Path $script:OutputPath -Force | Out-Null
        $script:ConfigPath = Join-Path -Path $TestDrive -ChildPath 'Spoor.config.psd1'
        @"
@{
    Environment    = 'Workgroup'
    ManagementHost = @{ IPAddress = '192.168.1.10' }
    Computers      = @(@{ Name = 'PC-01'; Role = 'Demo' })
    Collectors     = @{ Enabled = @('System') }
    Rules          = @{ Enabled = @() }
    Logging        = @{ Level = 'Debug'; Path = '.\Logs'; RetentionDays = 30 }
    Output         = @{ Path = '$($script:OutputPath)' }
    Secrets        = @{ VaultName = 'Spoor' }
    VirusTotal     = @{ Enabled = `$false; ApiKeyEnvVar = 'SPOOR_VT_APIKEY' }
}
"@ | Set-Content -Path $script:ConfigPath
    }

    It 'start zonder "Unable to find type"/"null-valued expression" in een vers proces (geen WPF vooraf geladen)' {
        $foutPad = Join-Path -Path $TestDrive -ChildPath 'fresh-process-stderr.txt'
        $uitPad = Join-Path -Path $TestDrive -ChildPath 'fresh-process-stdout.txt'

        # GEEN Add-Type en GEEN eerdere WPF-aanroep in dit opdrachtregeltje: dat is precies het
        # verse-proces-scenario uit het bugrapport. Show-SpoorConsole moet dat zelf oplossen.
        $opdracht = "Import-Module -Name '$script:ManifestPad' -Force -ErrorAction Stop; Show-SpoorConsole -ConfigPath '$script:ConfigPath'"
        $proces = Start-Process -FilePath 'pwsh.exe' -ArgumentList @('-NoProfile', '-Command', $opdracht) `
            -PassThru -RedirectStandardError $foutPad -RedirectStandardOutput $uitPad -WindowStyle Hidden

        try {
            # Show-SpoorConsole blokkeert op ShowDialog(): een CORRECTE start blijft dus gewoon
            # draaien (het venster staat te wachten). Een proces dat binnen enkele seconden
            # vanzelf stopt, is gecrasht - exact het bugrapport.
            Start-Sleep -Seconds 4
            $proces.HasExited | Should -Be $false -Because 'Show-SpoorConsole blokkeert normaal op ShowDialog() en zou dus nog moeten draaien; een vroegtijdig gestopt proces wijst op een crash bij het opstarten'

            $foutInhoud = if (Test-Path -LiteralPath $foutPad) { Get-Content -LiteralPath $foutPad -Raw } else { '' }
            $foutInhoud | Should -Not -Match 'Unable to find type'
            $foutInhoud | Should -Not -Match 'null-valued expression'
        } finally {
            if (-not $proces.HasExited) {
                $proces.Kill()
            }
            # WaitForExit: .Kill() vraagt enkel om te stoppen, maar geeft geen garantie dat het
            # bestandshandvat op $foutPad/$uitPad (RedirectStandardError/-Output) al vrijgegeven
            # is op het moment dat deze aanroep teruggeeft. Zonder deze wacht faalde Pester's
            # eigen opruiming van $TestDrive af en toe (enkel zichtbaar bij de VOLLEDIGE testsuite,
            # nooit bij dit bestand alleen): "The process cannot access the file ... because it is
            # being used by another process."
            $proces.WaitForExit(5000) | Out-Null
        }
    }
}
