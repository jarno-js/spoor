BeforeAll {
    $script:ModulePath = Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1'
    Import-Module -Name $script:ModulePath -Force
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Initialize-SpoorLog' {
    BeforeEach {
        $script:LogMap = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString())
        InModuleScope -ModuleName Spoor {
            $script:SpoorLogState.Path = $null
            $script:SpoorLogState.Level = 'Info'
            $script:SpoorLogState.RunId = $null
            $script:SpoorLogState.WriteFailureWarned = $false
        }
    }

    It 'plant een nieuw tijdgestempeld logbestand de eerste keer, en maakt de map aan' {
        $pad = InModuleScope -ModuleName Spoor -Parameters @{ Pad = $script:LogMap } {
            param($Pad)
            Initialize-SpoorLog -Path $Pad -Level 'Info' -RetentionDays 30
            $script:SpoorLogState.Path
        }
        (Split-Path -Path $pad -Leaf) | Should -Match '^Spoor_\d{8}_\d{6}\.log$'
        Split-Path -Path $pad -Parent | Should -Be $script:LogMap
        Test-Path -LiteralPath $script:LogMap -PathType Container | Should -Be $true
    }

    It 'HERGEBRUIKT hetzelfde pad bij een tweede aanroep voor dezelfde map (punt 3)' {
        # REGRESSIETEST voor punt 3: elke achtergrondactie in de GUI die zelf ook een publieke
        # functie aanroept die Initialize-SpoorLog aanroept (Test-SpoorConnection, Invoke-
        # SpoorCollection, ...) maakte voorheen een EIGEN, nieuw tijdgestempeld bestand, ook al
        # wees het logpad van de GUI-sessie al naar dezelfde map - tientallen bestanden per
        # sessie tot gevolg.
        $eerstePad = InModuleScope -ModuleName Spoor -Parameters @{ Pad = $script:LogMap } {
            param($Pad)
            Initialize-SpoorLog -Path $Pad -Level 'Info' -RetentionDays 30
            # Write-SpoorLog maakt het bestand pas ECHT aan op schijf (Initialize-SpoorLog zelf
            # plant enkel het pad) - net als in de echte GUI, waar Write-SpoorGuiLog meteen na
            # Initialize-SpoorLog al een regel wegschrijft (zie Gui.Window.ps1).
            Write-SpoorLog -Message 'eerste-regel' -Level 'Info' -Component 'Test' -InformationAction SilentlyContinue
            $script:SpoorLogState.Path
        }
        Start-Sleep -Milliseconds 1100 # andere seconde: zou anders toevallig dezelfde tijdstempel geven
        $tweedePad = InModuleScope -ModuleName Spoor -Parameters @{ Pad = $script:LogMap } {
            param($Pad)
            Initialize-SpoorLog -Path $Pad -Level 'Info' -RetentionDays 30
            $script:SpoorLogState.Path
        }

        $tweedePad | Should -Be $eerstePad
    }

    It 'plant WEL een nieuw bestand voor een ANDERE map' {
        $andereMap = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString())
        $eerstePad = InModuleScope -ModuleName Spoor -Parameters @{ Pad = $script:LogMap } {
            param($Pad)
            Initialize-SpoorLog -Path $Pad -Level 'Info' -RetentionDays 30
            $script:SpoorLogState.Path
        }
        $tweedePad = InModuleScope -ModuleName Spoor -Parameters @{ Pad = $andereMap } {
            param($Pad)
            Initialize-SpoorLog -Path $Pad -Level 'Info' -RetentionDays 30
            $script:SpoorLogState.Path
        }
        $tweedePad | Should -Not -Be $eerstePad
        Split-Path -Path $tweedePad -Parent | Should -Be $andereMap
    }

    It 'geeft bij hergebruik van het pad TOCH telkens een NIEUWE RunId (anders botsende run-mapnamen bij Invoke-SpoorCollection)' {
        $eersteRunId = InModuleScope -ModuleName Spoor -Parameters @{ Pad = $script:LogMap } {
            param($Pad)
            Initialize-SpoorLog -Path $Pad -Level 'Info' -RetentionDays 30
            $script:SpoorLogState.RunId
        }
        $tweedeRunId = InModuleScope -ModuleName Spoor -Parameters @{ Pad = $script:LogMap } {
            param($Pad)
            Initialize-SpoorLog -Path $Pad -Level 'Info' -RetentionDays 30
            $script:SpoorLogState.RunId
        }
        $tweedeRunId | Should -Not -Be $eersteRunId
        $eersteRunId | Should -Not -BeNullOrEmpty
        $tweedeRunId | Should -Not -BeNullOrEmpty
    }

    It 'logregels van beide aanroepen komen in hetzelfde, hergebruikte bestand terecht' {
        InModuleScope -ModuleName Spoor -Parameters @{ Pad = $script:LogMap } {
            param($Pad)
            Initialize-SpoorLog -Path $Pad -Level 'Info' -RetentionDays 30
            Write-SpoorLog -Message 'eerste-regel' -Level 'Info' -Component 'Test' -InformationAction SilentlyContinue
            Initialize-SpoorLog -Path $Pad -Level 'Info' -RetentionDays 30
            Write-SpoorLog -Message 'tweede-regel' -Level 'Info' -Component 'Test' -InformationAction SilentlyContinue
        }
        $bestanden = @(Get-ChildItem -LiteralPath $script:LogMap -Filter 'Spoor_*.log')
        $bestanden.Count | Should -Be 1
        $inhoud = Get-Content -LiteralPath $bestanden[0].FullName -Raw
        $inhoud | Should -Match 'eerste-regel'
        $inhoud | Should -Match 'tweede-regel'
    }
}
