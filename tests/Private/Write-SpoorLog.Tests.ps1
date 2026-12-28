BeforeAll {
    $script:ModulePath = Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1'
    Import-Module -Name $script:ModulePath -Force
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Write-SpoorLog' {
    BeforeEach {
        $script:LogBestand = Join-Path -Path $TestDrive -ChildPath "$([guid]::NewGuid()).log"
    }

    It 'schrijft geldige JSON Lines naar het logbestand' {
        InModuleScope -ModuleName Spoor -Parameters @{ LogBestand = $script:LogBestand } {
            param($LogBestand)
            $script:SpoorLogState.Path = $LogBestand
            $script:SpoorLogState.Level = 'Info'
            $script:SpoorLogState.RunId = 'test-run-id'

            Write-SpoorLog -Message 'Testbericht' -Level Info -Component 'Test' -InformationAction SilentlyContinue
            Write-SpoorLog -Message 'Nog een testbericht' -Level Warning -Component 'Test' -WarningAction SilentlyContinue
        }

        $regels = @(Get-Content -Path $script:LogBestand)
        $regels.Count | Should -Be 2

        $eersteRegel = $regels[0] | ConvertFrom-Json
        $eersteRegel.Message | Should -Be 'Testbericht'
        $eersteRegel.Level | Should -Be 'Info'
        $eersteRegel.RunId | Should -Be 'test-run-id'
        $eersteRegel.Component | Should -Be 'Test'
        # Op de ruwe JSON-tekst controleren: ConvertFrom-Json zet de tijd om naar een DateTime,
        # en die via tekst opnieuw parsen hangt af van de landinstelling (faalt in nl-BE vanaf
        # de 13e van de maand, omdat dag en maand dan omgewisseld worden).
        $regels[0] | Should -Match '"Timestamp":"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{7}[+-]\d{2}:\d{2}"'
    }

    It 'schrijft geen regels onder het ingestelde niveau' {
        InModuleScope -ModuleName Spoor -Parameters @{ LogBestand = $script:LogBestand } {
            param($LogBestand)
            $script:SpoorLogState.Path = $LogBestand
            $script:SpoorLogState.Level = 'Warning'
            $script:SpoorLogState.RunId = 'test-run-id'

            Write-SpoorLog -Message 'Dit mag niet verschijnen' -Level Info -InformationAction SilentlyContinue
            Write-SpoorLog -Message 'Dit moet verschijnen' -Level Warning -WarningAction SilentlyContinue
        }

        $regels = @(Get-Content -Path $script:LogBestand)
        $regels.Count | Should -Be 1
        ($regels[0] | ConvertFrom-Json).Message | Should -Be 'Dit moet verschijnen'
    }

    It 'werkt zonder dat Initialize-SpoorLog aangeroepen is (enkel console)' {
        InModuleScope -ModuleName Spoor {
            $script:SpoorLogState.Path = $null
            $script:SpoorLogState.Level = 'Info'

            { Write-SpoorLog -Message 'Enkel console' -Level Info -InformationAction SilentlyContinue } | Should -Not -Throw
        }
    }

    It 'forceert geen -InformationAction op de console; die volgt de normale voorkeur van de aanroeper' {
        InModuleScope -ModuleName Spoor {
            Mock -CommandName Write-Information -ParameterFilter { -not $PSBoundParameters.ContainsKey('InformationAction') }
            $script:SpoorLogState.Path = $null
            $script:SpoorLogState.Level = 'Info'

            Write-SpoorLog -Message 'Console volgt voorkeur' -Level Info -InformationAction SilentlyContinue

            Should -Invoke -CommandName Write-Information -Times 1 -Exactly
        }
    }

    It 'verliest of vermengt geen regels onder gelijktijdige schrijvers (deel 9: parallel verzamelen)' {
        # Elke thread job importeert de module opnieuw (net als bij echt parallel verzamelen):
        # een gewone $script:-mutex zou dus NIET gedeeld zijn, enkel een BENOEMDE mutex werkt
        # hier (zie Write-SpoorLog.ps1).
        $jobs = 1..8 | ForEach-Object {
            $i = $_
            Start-ThreadJob -ScriptBlock {
                param($ManifestPath, $LogBestand, $I)
                Import-Module -Name $ManifestPath -Force -ErrorAction Stop
                InModuleScope -ModuleName Spoor -Parameters @{ L = $LogBestand } {
                    param($L)
                    $script:SpoorLogState.Path = $L
                    $script:SpoorLogState.Level = 'Debug'
                }
                for ($n = 0; $n -lt 25; $n++) {
                    InModuleScope -ModuleName Spoor -Parameters @{ I = $I; N = $n } {
                        param($I, $N)
                        Write-SpoorLog -Message "thread $I regel $N" -Level Info -Component 'Test' -InformationAction SilentlyContinue
                    }
                }
            } -ArgumentList $script:ModulePath, $script:LogBestand, $i
        }
        $jobs | Wait-Job | Out-Null
        $jobs | Receive-Job -ErrorAction Stop | Out-Null
        $jobs | Remove-Job -Force

        $regels = @(Get-Content -Path $script:LogBestand)
        $regels.Count | Should -Be 200

        $ongeldig = 0
        $gezien = [System.Collections.Generic.HashSet[string]]::new()
        foreach ($regel in $regels) {
            try {
                $object = $regel | ConvertFrom-Json -ErrorAction Stop
                # Een regel die twee geschreven regels vermengt, zou geen van beide
                # verwachte berichten geven, of een duplicaat (dubbel geschreven/overschreven)
                $gezien.Add($object.Message) | Out-Null
            } catch {
                $ongeldig++
            }
        }
        $ongeldig | Should -Be 0
        $gezien.Count | Should -Be 200
    }

    It 'crasht niet als het logbestand niet schrijfbaar is' {
        InModuleScope -ModuleName Spoor -Parameters @{ TestDrivePad = $TestDrive } {
            param($TestDrivePad)
            $script:SpoorLogState.Path = Join-Path -Path $TestDrivePad -ChildPath 'map-die-niet-bestaat\onbestaand.log'
            $script:SpoorLogState.Level = 'Info'
            $script:SpoorLogState.WriteFailureWarned = $false

            { Write-SpoorLog -Message 'Dit faalt stil' -Level Info -InformationAction SilentlyContinue -WarningAction SilentlyContinue } | Should -Not -Throw
        }
    }
}
