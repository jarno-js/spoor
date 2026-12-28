BeforeAll {
    # Standalone, dus net als Client/ en Collectors/*/Collect.ps1 (zie Accounts.Tests.ps1)
    # rechtstreeks als script aangeroepen, niet gedot-sourced: het bestand EINDIGT op een
    # dispatcher (switch ($Action) {...}) die bij het dot-sourcen zelf al zou uitvoeren.
    $script:Actie = Join-Path -Path $PSScriptRoot -ChildPath '..\..\..\..\src\Spoor\Environments\Workgroup\Remote\SpoorWorkgroupLoggingAction.ps1'

    function New-TestAuditSettings {
        param([bool]$ApplySubcats = $true, [bool]$ApplyCmdLine = $true, [bool]$ApplySbl = $true, [bool]$ApplyLogSize = $true, [int]$SecurityLogMaxSizeMB = 256)
        @{
            Subcategories           = @(
                @{ Guid = '{GUID-1}'; Name = 'Logon'; Success = $true; Failure = $true; Apply = $ApplySubcats }
                @{ Guid = '{GUID-2}'; Name = 'Process Creation'; Success = $true; Failure = $false; Apply = $ApplySubcats }
            )
            ApplyIncludeCommandLine = $ApplyCmdLine
            ApplyScriptBlockLogging = $ApplySbl
            SecurityLogMaxSizeMB    = $SecurityLogMaxSizeMB
            ApplyLogMaxSize         = $ApplyLogSize
        }
    }
}

AfterAll {
    Remove-Variable -Name AuditState, RegistryState, SecurityLogMaxSizeBytes, BackupCalls, RestoreCalls, SpoorStateExists -Scope Global -ErrorAction SilentlyContinue
}

Describe 'SpoorWorkgroupLoggingAction' {
    BeforeEach {
        # Gedeelde, in-memory "systeemstaat": elke mock leest/schrijft hier, zodat Get na Set
        # ook echt het net gezette terugleest (zoals op een echte pc).
        $global:AuditState = @{ '{GUID-1}' = @{ Success = $false; Failure = $false }; '{GUID-2}' = @{ Success = $false; Failure = $false } }
        $global:RegistryState = @{}
        $global:SecurityLogMaxSizeBytes = 20MB
        $global:BackupCalls = 0
        $global:RestoreCalls = 0

        Mock -CommandName auditpol -MockWith {
            $commandLine = $args -join ' '
            if ($commandLine -match '/get /subcategory:([^ ]+) /r') {
                $guid = $Matches[1]
                $staat = $global:AuditState[$guid]
                if (-not $staat) { $staat = @{ Success = $false; Failure = $false } }
                $inclusie = 'No Auditing'
                if ($staat.Success -and $staat.Failure) { $inclusie = 'Success and Failure' } elseif ($staat.Success) { $inclusie = 'Success' } elseif ($staat.Failure) { $inclusie = 'Failure' }
                $global:LASTEXITCODE = 0
                'Machine Name,Policy Target,Subcategory,Subcategory GUID,Inclusion Setting,Exclusion Setting'
                "PC01,System,Test,$guid,$inclusie,"
            } elseif ($commandLine -match '/set /subcategory:([^ ]+) /success:(\w+) /failure:(\w+)') {
                $global:AuditState[$Matches[1]] = @{ Success = ($Matches[2] -eq 'enable'); Failure = ($Matches[3] -eq 'enable') }
                $global:LASTEXITCODE = 0
            } elseif ($commandLine -match '^/backup') {
                $global:BackupCalls++
                $global:LASTEXITCODE = 0
            } elseif ($commandLine -match '^/restore') {
                $global:RestoreCalls++
                $global:LASTEXITCODE = 0
            } elseif ($commandLine -match '/get /category:\*') {
                $global:LASTEXITCODE = 0
                'Machine Name,Policy Target,Subcategory,Subcategory GUID,Inclusion Setting,Exclusion Setting'
                foreach ($guid in $global:AuditState.Keys) {
                    $staat = $global:AuditState[$guid]
                    $inclusie = 'No Auditing'
                    if ($staat.Success -and $staat.Failure) { $inclusie = 'Success and Failure' } elseif ($staat.Success) { $inclusie = 'Success' } elseif ($staat.Failure) { $inclusie = 'Failure' }
                    "PC01,System,Test,$guid,$inclusie,"
                }
            } else {
                $global:LASTEXITCODE = 1
            }
        }

        Mock -CommandName wevtutil -MockWith {
            $commandLine = $args -join ' '
            if ($commandLine -match '^gl Security') {
                $global:LASTEXITCODE = 0
                "maxSize: $($global:SecurityLogMaxSizeBytes)"
            } elseif ($commandLine -match '^sl Security /ms:(\d+)') {
                $global:SecurityLogMaxSizeBytes = [long]$Matches[1]
                $global:LASTEXITCODE = 0
            } else {
                $global:LASTEXITCODE = 1
            }
        }

        Mock -CommandName Get-ItemProperty -MockWith {
            # Get-ItemProperty's -Name is [string[]]: ook bij één waarde komt $Name hier als
            # array binnen. "$Name" (stringinterpolatie) geeft de waarde zelf terug (via $OFS),
            # maar als hashtable-SLEUTEL (@{ $Name = ... }) wordt .ToString() op de ARRAY
            # aangeroepen (niet de interpolatie): expliciet naar [string] casten is dus nodig.
            if ($Name) {
                $naam = [string]$Name
                $waarde = $global:RegistryState["$Path|$naam"]
                if ($null -eq $waarde) {
                    return $null
                }
                return [PSCustomObject]@{ $naam = $waarde }
            }
            # Geen -Name: alle sleutels onder dit pad in ÉÉN object, zoals de echte cmdlet
            $object = [PSCustomObject]@{}
            foreach ($sleutel in @($global:RegistryState.Keys)) {
                $delen = $sleutel -split '\|', 2
                if ($delen[0] -eq $Path) {
                    $object | Add-Member -NotePropertyName $delen[1] -NotePropertyValue $global:RegistryState[$sleutel]
                }
            }
            return $object
        }
        Mock -CommandName New-ItemProperty -MockWith { $global:RegistryState["$Path|$Name"] = $Value }
        Mock -CommandName Remove-ItemProperty -MockWith { $global:RegistryState.Remove("$Path|$Name") | Out-Null }
        Mock -CommandName New-Item
        Mock -CommandName Remove-Item
        # $spoorStatePad bestaat pas na de eerste back-up: dat simuleren we met een eenvoudige vlag.
        $global:SpoorStateExists = $false
        Mock -CommandName Test-Path -MockWith {
            if ("$Path" -like '*Spoor\Logging') { return $global:SpoorStateExists }
            if ("$LiteralPath" -like '*auditpol-backup.csv') { return $global:SpoorStateExists }
            return $false
        }
    }

    Context 'GetStatus' {
        It 'meldt IsOk = $false als een subcategorie niet overeenkomt met de gewenste staat' {
            $instellingen = @{
                Subcategories           = @(@{ Guid = '{GUID-1}'; Name = 'Logon'; Success = $true; Failure = $true })
                ApplyIncludeCommandLine = $true
                ApplyScriptBlockLogging = $true
                SecurityLogMaxSizeMB    = 256
            }
            $resultaat = & $script:Actie -Action GetStatus -AuditSettings $instellingen
            $item = $resultaat.Items | Where-Object Key -EQ 'Audit:{GUID-1}'
            $item.IsOk | Should -Be $false
        }

        It 'meldt IsOk = $true als alles al goed staat' {
            $global:AuditState['{GUID-1}'] = @{ Success = $true; Failure = $true }
            $global:RegistryState['HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System\Audit|ProcessCreationIncludeCmdLine_Enabled'] = 1
            $global:RegistryState['HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell\ScriptBlockLogging|EnableScriptBlockLogging'] = 1
            $global:SecurityLogMaxSizeBytes = 256MB
            $instellingen = @{
                Subcategories           = @(@{ Guid = '{GUID-1}'; Name = 'Logon'; Success = $true; Failure = $true })
                ApplyIncludeCommandLine = $true
                ApplyScriptBlockLogging = $true
                SecurityLogMaxSizeMB    = 256
            }
            $resultaat = & $script:Actie -Action GetStatus -AuditSettings $instellingen
            ($resultaat.Items | Where-Object IsOk -EQ $false) | Should -BeNullOrEmpty
        }
    }

    Context 'Enable' {
        It 'back-upt enkel bij de EERSTE uitvoering' {
            & $script:Actie -Action Enable -AuditSettings (New-TestAuditSettings) | Out-Null
            $global:BackupCalls | Should -Be 1

            $global:SpoorStateExists = $true
            & $script:Actie -Action Enable -AuditSettings (New-TestAuditSettings) | Out-Null
            $global:BackupCalls | Should -Be 1
        }

        It 'past enkel subcategorieën toe met Apply = $true' {
            $instellingen = New-TestAuditSettings -ApplySubcats $false -ApplyCmdLine $false -ApplySbl $false -ApplyLogSize $false
            $resultaat = & $script:Actie -Action Enable -AuditSettings $instellingen
            ($resultaat.Items | Where-Object Gewijzigd -EQ $true) | Should -BeNullOrEmpty
            $global:AuditState['{GUID-1}'].Success | Should -Be $false
        }

        It 'wijzigt een subcategorie die nog niet overeenkomt, met Apply = $true' {
            $resultaat = & $script:Actie -Action Enable -AuditSettings (New-TestAuditSettings)
            $global:AuditState['{GUID-1}'].Success | Should -Be $true
            $global:AuditState['{GUID-1}'].Failure | Should -Be $true
            ($resultaat.Items | Where-Object Key -EQ 'Audit:{GUID-1}').Gewijzigd | Should -Be $true
        }

        It 'verkleint het Security-logboek NOOIT' {
            $global:SecurityLogMaxSizeBytes = 512MB
            $resultaat = & $script:Actie -Action Enable -AuditSettings (New-TestAuditSettings -SecurityLogMaxSizeMB 256)
            $global:SecurityLogMaxSizeBytes | Should -Be 512MB
            ($resultaat.Items | Where-Object Key -EQ 'SecurityLogMaxSize').Gewijzigd | Should -Be $false
        }

        It 'vergroot het Security-logboek wel als het kleiner is dan gewenst' {
            $global:SecurityLogMaxSizeBytes = 20MB
            & $script:Actie -Action Enable -AuditSettings (New-TestAuditSettings -SecurityLogMaxSizeMB 256) | Out-Null
            $global:SecurityLogMaxSizeBytes | Should -Be (256MB)
        }
    }

    Context 'Disable' {
        BeforeEach {
            $global:SpoorStateExists = $true
        }

        It 'gooit een duidelijke fout als Enable hier nooit gedraaid heeft' {
            $global:SpoorStateExists = $false
            { & $script:Actie -Action Disable -AuditSettings $null } | Should -Throw -ExpectedMessage '*nooit*uitgevoerd*'
        }

        It 'herstelt de audit-policy via de back-up (restore), niet via /set' {
            # Alle drie de 'Previous...'-sleutels zetten: zonder StrictMode geeft een
            # ontbrekende eigenschap gewoon $null, maar met StrictMode (kan aanstaan door een
            # andere testfile eerder in dezelfde Pester-run) gooit dat een fout.
            $global:RegistryState['HKLM:\SOFTWARE\Spoor\Logging|PreviousProcessCreationIncludeCmdLine'] = 'BestondNiet'
            $global:RegistryState['HKLM:\SOFTWARE\Spoor\Logging|PreviousEnableScriptBlockLogging'] = 'BestondNiet'
            $global:RegistryState['HKLM:\SOFTWARE\Spoor\Logging|PreviousSecurityLogMaxSizeBytes'] = 'BestondNiet'

            & $script:Actie -Action Disable -AuditSettings $null | Out-Null
            $global:RestoreCalls | Should -Be 1
        }

        It 'zet een registersleutel die ervoor BestondNiet terug weg (Remove-ItemProperty)' {
            $global:RegistryState['HKLM:\SOFTWARE\Spoor\Logging|PreviousProcessCreationIncludeCmdLine'] = 'BestondNiet'
            $global:RegistryState['HKLM:\SOFTWARE\Spoor\Logging|PreviousEnableScriptBlockLogging'] = 'BestondNiet'
            $global:RegistryState['HKLM:\SOFTWARE\Spoor\Logging|PreviousSecurityLogMaxSizeBytes'] = 'BestondNiet'
            $global:RegistryState['HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System\Audit|ProcessCreationIncludeCmdLine_Enabled'] = 1

            & $script:Actie -Action Disable -AuditSettings $null | Out-Null

            $global:RegistryState.ContainsKey('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System\Audit|ProcessCreationIncludeCmdLine_Enabled') | Should -Be $false
        }

        It 'zet een registersleutel die een waarde had terug op die exacte waarde' {
            $global:RegistryState['HKLM:\SOFTWARE\Spoor\Logging|PreviousProcessCreationIncludeCmdLine'] = '0'
            $global:RegistryState['HKLM:\SOFTWARE\Spoor\Logging|PreviousEnableScriptBlockLogging'] = 'BestondNiet'
            $global:RegistryState['HKLM:\SOFTWARE\Spoor\Logging|PreviousSecurityLogMaxSizeBytes'] = 'BestondNiet'

            & $script:Actie -Action Disable -AuditSettings $null | Out-Null

            $global:RegistryState['HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System\Audit|ProcessCreationIncludeCmdLine_Enabled'] | Should -Be 0
        }

        It 'zet de loggrootte terug op de bewaarde waarde (ook al is dat kleiner)' {
            $global:RegistryState['HKLM:\SOFTWARE\Spoor\Logging|PreviousProcessCreationIncludeCmdLine'] = 'BestondNiet'
            $global:RegistryState['HKLM:\SOFTWARE\Spoor\Logging|PreviousEnableScriptBlockLogging'] = 'BestondNiet'
            $global:RegistryState['HKLM:\SOFTWARE\Spoor\Logging|PreviousSecurityLogMaxSizeBytes'] = "$(20MB)"
            $global:SecurityLogMaxSizeBytes = 256MB

            & $script:Actie -Action Disable -AuditSettings $null | Out-Null

            $global:SecurityLogMaxSizeBytes | Should -Be (20MB)
        }
    }
}
