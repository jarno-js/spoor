function global:New-SpoorTestStubFunctions {
    <#
        Nepversies van de ScheduledTasks-cmdlets, los getypeerd (de echte Register-ScheduledTask
        verwacht -Action als CimInstance[], wat elke mock-body al zou laten vastlopen tijdens het
        binden van de parameters, nog VOOR die mock-body ooit draait), en van Get-/Remove-
        NetFirewallRule (elk met meerdere, onderling exclusieve parametersets: ByName, ByGroup,
        via -InputObject als CimInstance, ...; het mocken van de ECHTE cmdlets en dan Get's
        uitvoer rechtstreeks naar Remove pipen laat PowerShell's parameterset-resolutie vastlopen
        op "Parameter set cannot be resolved" nog voor een van beide mock-bodies draait, omdat
        onze eenvoudige PSCustomObject-nepregels geen van beide echte parametersets eenduidig
        matchen). Zelfde reden als de stub-functies voor SecretManagement in SpoorTestHelpers.ps1.

        ALS FUNCTIE (niet enkel in BeforeAll): het importeren van de echte NetSecurity/
        ScheduledTasks-module (getriggerd zodra een ANDER deel van de test de ECHTE cmdlets
        mockt, bv. New-NetFirewallRule) kan deze stubs overschrijven; opnieuw aanroepen in elke
        BeforeEach herstelt ze dan weer, vlak voor Mock ze nodig heeft.
    #>
    function global:New-ScheduledTaskAction { param($Execute, $Argument) }
    function global:New-ScheduledTaskTrigger { param([switch]$Once, $At) }
    function global:New-ScheduledTaskPrincipal { param($UserId, $LogonType, $RunLevel) }
    function global:Register-ScheduledTask { param($TaskName, $Action, $Trigger, $Principal, $Description, [switch]$Force) }
    function global:Unregister-ScheduledTask { param($TaskName, [switch]$Confirm) }
    function global:Get-ScheduledTask { param($TaskName) }
    function global:Get-NetFirewallRule { param($Group, $Name) }
    function global:Remove-NetFirewallRule {
        [CmdletBinding()]
        param([Parameter(ValueFromPipeline)]$InputObject)
        process { $InputObject }
    }
}

BeforeAll {
    # Standalone, net als SpoorWorkgroupLoggingAction.Tests.ps1: rechtstreeks als script
    # aangeroepen (dit bestand eindigt op een dispatcher die bij dot-sourcen al zou uitvoeren).
    $script:Actie = Join-Path -Path $PSScriptRoot -ChildPath '..\..\..\..\src\Spoor\Environments\Workgroup\Remote\SpoorWorkgroupIsolationAction.ps1'
    $script:Bereiken = @('0.0.0.0-192.168.0.209', '192.168.0.211-255.255.255.255')
}

AfterAll {
    Remove-Variable -Name FirewallProfiles, FirewallRules, ScheduledTasks, RegistryState -Scope Global -ErrorAction SilentlyContinue
    foreach ($naam in 'New-ScheduledTaskAction', 'New-ScheduledTaskTrigger', 'New-ScheduledTaskPrincipal', 'Register-ScheduledTask', 'Unregister-ScheduledTask', 'Get-ScheduledTask', 'Get-NetFirewallRule', 'Remove-NetFirewallRule', 'New-SpoorTestStubFunctions') {
        Remove-Item -LiteralPath "Function:\$naam" -ErrorAction SilentlyContinue
    }
}

Describe 'SpoorWorkgroupIsolationAction' {
    BeforeEach {
        New-SpoorTestStubFunctions

        $global:FirewallProfiles = @{
            Domain  = @{ Enabled = $true; DefaultInboundAction = 'Block'; DefaultOutboundAction = 'Allow' }
            Private = @{ Enabled = $true; DefaultInboundAction = 'Block'; DefaultOutboundAction = 'Allow' }
            Public  = @{ Enabled = $false; DefaultInboundAction = 'Block'; DefaultOutboundAction = 'Allow' }
        }
        $global:FirewallRules = [System.Collections.Generic.List[PSCustomObject]]::new()
        $global:ScheduledTasks = @{}
        $global:RegistryState = @{}

        # Let op: Get-/Set-NetFirewallProfile hebben GEEN eigen parameter 'Profile': dat is enkel
        # een ALIAS voor het echte, canonieke 'Name' (zie (Get-Command Set-NetFirewallProfile).
        # Parameters['Name'].Aliases). Pester bindt een -MockWith-scriptblock op de canonieke
        # naam, dus hier moet de param() ook $Name heten, anders blijft die altijd $null.
        Mock -CommandName Get-NetFirewallProfile -MockWith {
            param($Name)
            foreach ($naam in $Name) {
                [PSCustomObject]@{
                    Name = $naam; Enabled = $global:FirewallProfiles[$naam].Enabled
                    DefaultInboundAction = $global:FirewallProfiles[$naam].DefaultInboundAction
                    DefaultOutboundAction = $global:FirewallProfiles[$naam].DefaultOutboundAction
                }
            }
        }
        Mock -CommandName Set-NetFirewallProfile -MockWith {
            param($Name, $Enabled, $DefaultInboundAction, $DefaultOutboundAction)
            foreach ($naam in $Name) {
                $global:FirewallProfiles[$naam].Enabled = ("$Enabled" -eq 'True')
                if ("$DefaultInboundAction") { $global:FirewallProfiles[$naam].DefaultInboundAction = "$DefaultInboundAction" }
                if ("$DefaultOutboundAction") { $global:FirewallProfiles[$naam].DefaultOutboundAction = "$DefaultOutboundAction" }
            }
        }

        Mock -CommandName Get-NetFirewallRule -MockWith {
            param($Group, $Name)
            $resultaat = @($global:FirewallRules)
            if ($Group) { $resultaat = @($resultaat | Where-Object { $_.Group -eq $Group }) }
            if ($Name) { $resultaat = @($resultaat | Where-Object { $_.Name -like $Name }) }
            $resultaat
        }
        Mock -CommandName New-NetFirewallRule -MockWith {
            param($Name, $DisplayName, $Group, $Direction, $Protocol, $RemoteAddress, $LocalPort, $IcmpType, $Action, $Profile, $Enabled)
            $global:FirewallRules.Add([PSCustomObject]@{
                    Name = $Name; DisplayName = $DisplayName; Group = $Group; Direction = $Direction; Protocol = $Protocol
                    RemoteAddress = $RemoteAddress; LocalPort = $LocalPort; IcmpType = $IcmpType; Action = $Action
                })
        }
        Mock -CommandName Remove-NetFirewallRule -MockWith {
            param($InputObject)
            @($global:FirewallRules | Where-Object { $_.Name -eq $InputObject.Name }) | ForEach-Object { $global:FirewallRules.Remove($_) | Out-Null }
        }

        Mock -CommandName New-ScheduledTaskAction -MockWith { param($Execute, $Argument) [PSCustomObject]@{ Execute = $Execute; Argument = $Argument } }
        Mock -CommandName New-ScheduledTaskTrigger -MockWith { param($Once, $At) [PSCustomObject]@{ At = $At } }
        Mock -CommandName New-ScheduledTaskPrincipal -MockWith { param($UserId, $LogonType, $RunLevel) [PSCustomObject]@{ UserId = $UserId } }
        Mock -CommandName Register-ScheduledTask -MockWith {
            param($TaskName, $Action, $Trigger, $Principal, $Description, $Force)
            $global:ScheduledTasks[$TaskName] = [PSCustomObject]@{ TaskName = $TaskName; Action = $Action }
        }
        Mock -CommandName Unregister-ScheduledTask -MockWith { param($TaskName) $global:ScheduledTasks.Remove($TaskName) }
        Mock -CommandName Get-ScheduledTask -MockWith { param($TaskName) $global:ScheduledTasks[$TaskName] }

        Mock -CommandName Get-ItemProperty -MockWith {
            if ($Name) {
                $naam = [string]$Name
                $waarde = $global:RegistryState["$Path|$naam"]
                if ($null -eq $waarde) { return $null }
                return [PSCustomObject]@{ $naam = $waarde }
            }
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
        Mock -CommandName New-Item
        Mock -CommandName Remove-Item
        Mock -CommandName Set-Content
        Mock -CommandName Test-Path -MockWith {
            # Weerspiegelt echt of er al back-up-eigenschappen onder dit pad bewaard zijn
            # (in plaats van een apart, met de hand bij te houden vlag): zo blijft dit kloppen
            # ongeacht welke test(s) hiervoor al Enable aanriepen.
            if ("$Path" -like '*Spoor\Isolation') {
                return (@($global:RegistryState.Keys | Where-Object { $_ -like "$Path|*" })).Count -gt 0
            }
            return $false
        }
    }

    Context 'Enable' {
        It 'back-upt de firewallprofielen enkel bij de EERSTE uitvoering' {
            & $script:Actie -Action Enable -ManagementHostIPv4 '192.168.0.210' -BlockedIPv4Ranges $script:Bereiken -AllowDhcp $true -ConfirmSeconds 120 -Examiner 'BEHEER\jan' -Reason 'Test' -ScriptText 'x' | Out-Null
            Should -Invoke -CommandName Get-NetFirewallProfile -Times 3 -Exactly
            $global:RegistryState['HKLM:\SOFTWARE\Spoor\Isolation|Domain_Enabled'] | Should -Be 1

            & $script:Actie -Action Enable -ManagementHostIPv4 '192.168.0.210' -BlockedIPv4Ranges $script:Bereiken -AllowDhcp $true -ConfirmSeconds 120 -Examiner 'BEHEER\jan' -Reason 'Test' -ScriptText 'x' | Out-Null
            Should -Invoke -CommandName Get-NetFirewallProfile -Times 3 -Exactly
        }

        It 'bewaart wie en waarom' {
            & $script:Actie -Action Enable -ManagementHostIPv4 '192.168.0.210' -BlockedIPv4Ranges $script:Bereiken -AllowDhcp $true -ConfirmSeconds 120 -Examiner 'BEHEER\jan' -Reason 'Verdachte C2' -ScriptText 'x' | Out-Null
            $global:RegistryState['HKLM:\SOFTWARE\Spoor\Isolation|Examiner'] | Should -Be 'BEHEER\jan'
            $global:RegistryState['HKLM:\SOFTWARE\Spoor\Isolation|Reason'] | Should -Be 'Verdachte C2'
        }

        It 'zet de firewall op alle drie de profielen AAN, ook als die al uit stond' {
            & $script:Actie -Action Enable -ManagementHostIPv4 '192.168.0.210' -BlockedIPv4Ranges $script:Bereiken -AllowDhcp $true -ConfirmSeconds 120 -Examiner 'x' -Reason 'x' -ScriptText 'x' | Out-Null
            $global:FirewallProfiles.Domain.Enabled | Should -Be $true
            $global:FirewallProfiles.Private.Enabled | Should -Be $true
            $global:FirewallProfiles.Public.Enabled | Should -Be $true
        }

        It 'maakt blokkeerregels inkomend EN uitgaand, met de juiste IPv4-bereiken en alle IPv6' {
            & $script:Actie -Action Enable -ManagementHostIPv4 '192.168.0.210' -BlockedIPv4Ranges $script:Bereiken -AllowDhcp $true -ConfirmSeconds 120 -Examiner 'x' -Reason 'x' -ScriptText 'x' | Out-Null

            $regels = @($global:FirewallRules | Where-Object { $_.Group -eq 'Spoor Isolatie' })
            $regels.Count | Should -BeGreaterThan 0
            @($regels | Where-Object Direction -EQ 'Inbound').Count | Should -BeGreaterThan 0
            @($regels | Where-Object Direction -EQ 'Outbound').Count | Should -BeGreaterThan 0
            foreach ($regel in $regels) {
                $regel.Action | Should -Be 'Block'
                $regel.RemoteAddress | Should -Contain '0.0.0.0-192.168.0.209'
                $regel.RemoteAddress | Should -Contain '192.168.0.211-255.255.255.255'
                # '::/0' is ONGELDIG voor Windows Firewall (bevestigd op een echt toestel, zie
                # BUG 5): '::/1' + '8000::/1' dekken samen dezelfde volledige IPv6-ruimte.
                $regel.RemoteAddress | Should -Contain '::/1'
                $regel.RemoteAddress | Should -Contain '8000::/1'
            }
        }

        It 'sluit UDP-poorten 67 en 68 (DHCP) uit van de blokkade als AllowDhcp' {
            & $script:Actie -Action Enable -ManagementHostIPv4 '192.168.0.210' -BlockedIPv4Ranges $script:Bereiken -AllowDhcp $true -ConfirmSeconds 120 -Examiner 'x' -Reason 'x' -ScriptText 'x' | Out-Null

            $udpRegels = @($global:FirewallRules | Where-Object { $_.Group -eq 'Spoor Isolatie' -and $_.Protocol -eq 'UDP' })
            $udpRegels.Count | Should -Be 2
            foreach ($regel in $udpRegels) {
                $regel.LocalPort | Should -Not -Contain '67'
                $regel.LocalPort | Should -Not -Contain '68'
                ($regel.LocalPort -join ',') | Should -Not -Match '(^|,)67(,|-|$)'
                ($regel.LocalPort -join ',') | Should -Not -Match '(^|,)68(,|-|$)'
            }
            # TCP wordt wel over ALLE poorten geblokkeerd (DHCP gebruikt geen TCP)
            $tcpRegels = @($global:FirewallRules | Where-Object { $_.Group -eq 'Spoor Isolatie' -and $_.Protocol -eq 'TCP' })
            $tcpRegels.Count | Should -Be 2
        }

        It 'blokkeert zonder uitzondering (Protocol Any) als AllowDhcp $false staat' {
            & $script:Actie -Action Enable -ManagementHostIPv4 '192.168.0.210' -BlockedIPv4Ranges $script:Bereiken -AllowDhcp $false -ConfirmSeconds 120 -Examiner 'x' -Reason 'x' -ScriptText 'x' | Out-Null

            $regels = @($global:FirewallRules | Where-Object { $_.Group -eq 'Spoor Isolatie' })
            $regels.Count | Should -Be 2
            $regels.Protocol | Should -Be @('Any', 'Any')
        }

        It 'verwijdert een bestaande (verouderde) regelgroep eerst, idempotent' {
            $global:FirewallRules.Add([PSCustomObject]@{ Name = 'Oud-Overblijfsel'; Group = 'Spoor Isolatie'; Direction = 'Inbound'; Protocol = 'Any'; RemoteAddress = @('1.2.3.4'); LocalPort = $null; Action = 'Block' })
            & $script:Actie -Action Enable -ManagementHostIPv4 '192.168.0.210' -BlockedIPv4Ranges $script:Bereiken -AllowDhcp $true -ConfirmSeconds 120 -Examiner 'x' -Reason 'x' -ScriptText 'x' | Out-Null

            @($global:FirewallRules | Where-Object Name -EQ 'Oud-Overblijfsel') | Should -BeNullOrEmpty
        }

        It 'maakt een eenmalige geplande taak die Disable aanroept (het veiligheidsnet)' {
            & $script:Actie -Action Enable -ManagementHostIPv4 '192.168.0.210' -BlockedIPv4Ranges $script:Bereiken -AllowDhcp $true -ConfirmSeconds 120 -Examiner 'x' -Reason 'x' -ScriptText 'x' | Out-Null

            $global:ScheduledTasks.ContainsKey('Spoor Isolatie Veiligheidsnet') | Should -Be $true
            $global:ScheduledTasks['Spoor Isolatie Veiligheidsnet'].Action.Argument | Should -Match '-Action Disable'
        }

        It 'gooit een duidelijke fout zonder BlockedIPv4Ranges, zonder iets te wijzigen' {
            { & $script:Actie -Action Enable -ManagementHostIPv4 '192.168.0.210' -BlockedIPv4Ranges @() -AllowDhcp $true -ConfirmSeconds 120 -Examiner 'x' -Reason 'x' -ScriptText 'x' } | Should -Throw -ExpectedMessage '*ALLES*'
            $global:FirewallRules.Count | Should -Be 0
        }

        It 'geeft het aantal regels terug (TCP, UDP, ICMPv4, ICMPv6: elk in+uit = 8)' {
            $resultaat = & $script:Actie -Action Enable -ManagementHostIPv4 '192.168.0.210' -BlockedIPv4Ranges $script:Bereiken -AllowDhcp $true -ConfirmSeconds 120 -Examiner 'x' -Reason 'x' -ScriptText 'x'
            $resultaat.RuleCount | Should -Be 8
        }

        It 'blokkeert ICMPv4 volledig, en ICMPv6 enkel Echo Request/Reply (Neighbor Discovery blijft open)' {
            & $script:Actie -Action Enable -ManagementHostIPv4 '192.168.0.210' -BlockedIPv4Ranges $script:Bereiken -AllowDhcp $true -ConfirmSeconds 120 -Examiner 'x' -Reason 'x' -ScriptText 'x' | Out-Null

            $icmp4Regels = @($global:FirewallRules | Where-Object { $_.Group -eq 'Spoor Isolatie' -and $_.Protocol -eq 'ICMPv4' })
            $icmp4Regels.Count | Should -Be 2
            @($icmp4Regels | Where-Object Direction -EQ 'Inbound').Count | Should -Be 1
            @($icmp4Regels | Where-Object Direction -EQ 'Outbound').Count | Should -Be 1

            $icmp6Regels = @($global:FirewallRules | Where-Object { $_.Group -eq 'Spoor Isolatie' -and $_.Protocol -eq 'ICMPv6' })
            $icmp6Regels.Count | Should -Be 2
            foreach ($regel in $icmp6Regels) {
                $regel.RemoteAddress | Should -Contain '::/1'
                $regel.RemoteAddress | Should -Contain '8000::/1'
                # 128/129 = Echo Request/Reply (ping); 133-137 (Neighbor Discovery) staan er NIET
                # bij, en worden dus niet geblokkeerd (zie de WHY bovenaan het actiescript).
                $regel.IcmpType | Should -Be @('128', '129')
            }
        }

        It 'registreert het veiligheidsnet VOOR de eerste firewallregel gemaakt wordt' {
            # Globaal (niet $script:): Register-ScheduledTask is hier een gemockte STUB-functie
            # (zie New-SpoorTestStubFunctions), New-NetFirewallRule een gemockte ECHTE cmdlet; die
            # twee lossen "$script:" niet noodzakelijk op naar dezelfde scope, $global: wel altijd.
            $global:Volgorde = [System.Collections.Generic.List[string]]::new()
            Mock -CommandName Register-ScheduledTask -MockWith {
                param($TaskName, $Action, $Trigger, $Principal, $Description, [switch]$Force)
                $global:Volgorde.Add('Register-ScheduledTask')
                $global:ScheduledTasks[$TaskName] = [PSCustomObject]@{ TaskName = $TaskName; Action = $Action }
            }
            Mock -CommandName New-NetFirewallRule -MockWith {
                param($Name, $DisplayName, $Group, $Direction, $Protocol, $RemoteAddress, $LocalPort, $Action, $Profile, $Enabled)
                $global:Volgorde.Add('New-NetFirewallRule')
                $global:FirewallRules.Add([PSCustomObject]@{
                        Name = $Name; DisplayName = $DisplayName; Group = $Group; Direction = $Direction; Protocol = $Protocol
                        RemoteAddress = $RemoteAddress; LocalPort = $LocalPort; Action = $Action
                    })
            }

            & $script:Actie -Action Enable -ManagementHostIPv4 '192.168.0.210' -BlockedIPv4Ranges $script:Bereiken -AllowDhcp $true -ConfirmSeconds 120 -Examiner 'x' -Reason 'x' -ScriptText 'x' | Out-Null

            $global:Volgorde | Should -Contain 'Register-ScheduledTask'
            $global:Volgorde | Should -Contain 'New-NetFirewallRule'
            $global:Volgorde.IndexOf('Register-ScheduledTask') | Should -BeLessThan $global:Volgorde.IndexOf('New-NetFirewallRule')

            Remove-Variable -Name Volgorde -Scope Global -ErrorAction SilentlyContinue
        }

        It 'maakt GEEN ENKELE firewallregel als de veiligheidsnet-taak niet geregistreerd kan worden' {
            Mock -CommandName Register-ScheduledTask -MockWith { throw 'geplande taak kon niet aangemaakt worden' }

            { & $script:Actie -Action Enable -ManagementHostIPv4 '192.168.0.210' -BlockedIPv4Ranges $script:Bereiken -AllowDhcp $true -ConfirmSeconds 120 -Examiner 'x' -Reason 'x' -ScriptText 'x' } | Should -Throw
            $global:FirewallRules.Count | Should -Be 0
            Should -Invoke -CommandName New-NetFirewallRule -Times 0 -Exactly
        }

        It 'maakt GEEN ENKELE firewallregel als de taak na het registreren niet terug te vinden is (verificatie)' {
            Mock -CommandName Get-ScheduledTask -MockWith { $null }

            { & $script:Actie -Action Enable -ManagementHostIPv4 '192.168.0.210' -BlockedIPv4Ranges $script:Bereiken -AllowDhcp $true -ConfirmSeconds 120 -Examiner 'x' -Reason 'x' -ScriptText 'x' } | Should -Throw -ExpectedMessage '*veiligheidsnet-taak*'
            $global:FirewallRules.Count | Should -Be 0
            Should -Invoke -CommandName New-NetFirewallRule -Times 0 -Exactly
        }

        It 'draait de isolatie zelf terug (Disable) als het maken van de regels halverwege mislukt' {
            # $global: (niet $script:): zie de WHY bij de vorige test over scope en gemockte
            # stub- versus echte cmdlets.
            $global:AantalNieuweRegels = 0
            Mock -CommandName New-NetFirewallRule -MockWith {
                param($Name, $DisplayName, $Group, $Direction, $Protocol, $RemoteAddress, $LocalPort, $Action, $Profile, $Enabled)
                $global:AantalNieuweRegels++
                if ($global:AantalNieuweRegels -eq 2) {
                    throw 'kon de tweede regel niet aanmaken'
                }
                $global:FirewallRules.Add([PSCustomObject]@{
                        Name = $Name; DisplayName = $DisplayName; Group = $Group; Direction = $Direction; Protocol = $Protocol
                        RemoteAddress = $RemoteAddress; LocalPort = $LocalPort; Action = $Action
                    })
            }

            { & $script:Actie -Action Enable -ManagementHostIPv4 '192.168.0.210' -BlockedIPv4Ranges $script:Bereiken -AllowDhcp $true -ConfirmSeconds 120 -Examiner 'x' -Reason 'x' -ScriptText 'x' } |
                Should -Throw -ExpectedMessage '*tweede regel*'

            # Disable-SpoorIsolationResult is effectief uitgevoerd: alles weer terug zoals voor Enable
            $global:FirewallProfiles.Public.Enabled | Should -Be $false
            @($global:FirewallRules | Where-Object Group -EQ 'Spoor Isolatie') | Should -BeNullOrEmpty
            $global:ScheduledTasks.ContainsKey('Spoor Isolatie Veiligheidsnet') | Should -Be $false

            Remove-Variable -Name AantalNieuweRegels -Scope Global -ErrorAction SilentlyContinue
        }

        It 'draait de isolatie ook terug bij een NIET-stoppende fout van New-NetFirewallRule (zoals de echte cmdlet geeft, geen throw)' {
            # De vorige test ('...als het maken van de regels halverwege mislukt') mockt de fout
            # met 'throw', wat in PowerShell ALTIJD stopt - ook zonder -ErrorAction Stop op de
            # aanroep. Dat bewijst dus niet dat -ErrorAction Stop op de New-NetFirewallRule-
            # aanroep zelf iets uitmaakt. De ECHTE New-NetFirewallRule geeft bij een ongeldige
            # parameter (bv. een niet-toegelaten RemoteAddress) standaard een NIET-stoppende fout
            # (Write-Error): die stopt de aanroepende code enkel als -ErrorAction Stop expliciet
            # meegegeven is. Deze mock simuleert dat exact (Write-Error, geen throw), zodat deze
            # test ECHT aantoont dat het actiescript die -Stop meegeeft (en dus de isolatie zelf
            # terugdraait in plaats van gewoon door te lopen met een halve, inconsistente set
            # regels, zie de WHY in SpoorWorkgroupIsolationAction.ps1).
            $global:AantalNieuweRegels2 = 0
            Mock -CommandName New-NetFirewallRule -MockWith {
                param($Name, $DisplayName, $Group, $Direction, $Protocol, $RemoteAddress, $LocalPort, $Action, $Profile, $Enabled)
                $global:AantalNieuweRegels2++
                if ($global:AantalNieuweRegels2 -eq 2) {
                    Write-Error 'kon de tweede regel niet aanmaken (niet-stoppende fout)'
                    return
                }
                $global:FirewallRules.Add([PSCustomObject]@{
                        Name = $Name; DisplayName = $DisplayName; Group = $Group; Direction = $Direction; Protocol = $Protocol
                        RemoteAddress = $RemoteAddress; LocalPort = $LocalPort; Action = $Action
                    })
            }

            { & $script:Actie -Action Enable -ManagementHostIPv4 '192.168.0.210' -BlockedIPv4Ranges $script:Bereiken -AllowDhcp $true -ConfirmSeconds 120 -Examiner 'x' -Reason 'x' -ScriptText 'x' } |
                Should -Throw -ExpectedMessage '*tweede regel*'

            # Disable-SpoorIsolationResult is effectief uitgevoerd: alles weer terug zoals voor Enable
            $global:FirewallProfiles.Public.Enabled | Should -Be $false
            @($global:FirewallRules | Where-Object Group -EQ 'Spoor Isolatie') | Should -BeNullOrEmpty
            $global:ScheduledTasks.ContainsKey('Spoor Isolatie Veiligheidsnet') | Should -Be $false

            Remove-Variable -Name AantalNieuweRegels2 -Scope Global -ErrorAction SilentlyContinue
        }
    }

    Context 'Confirm' {
        It 'verwijdert de geplande taak (de isolatie zelf blijft staan)' {
            & $script:Actie -Action Enable -ManagementHostIPv4 '192.168.0.210' -BlockedIPv4Ranges $script:Bereiken -AllowDhcp $true -ConfirmSeconds 120 -Examiner 'x' -Reason 'x' -ScriptText 'x' | Out-Null
            $global:ScheduledTasks.ContainsKey('Spoor Isolatie Veiligheidsnet') | Should -Be $true

            & $script:Actie -Action Confirm | Out-Null

            $global:ScheduledTasks.ContainsKey('Spoor Isolatie Veiligheidsnet') | Should -Be $false
            @($global:FirewallRules | Where-Object Group -EQ 'Spoor Isolatie').Count | Should -BeGreaterThan 0
        }
    }

    Context 'Disable' {
        It 'zet de firewallprofielen exact terug naar de staat van voor Enable' {
            & $script:Actie -Action Enable -ManagementHostIPv4 '192.168.0.210' -BlockedIPv4Ranges $script:Bereiken -AllowDhcp $true -ConfirmSeconds 120 -Examiner 'x' -Reason 'x' -ScriptText 'x' | Out-Null
            # Public stond origineel UIT; Enable zet alles AAN. Disable moet Public terug UIT zetten.
            $global:FirewallProfiles.Public.Enabled | Should -Be $true

            & $script:Actie -Action Disable | Out-Null

            $global:FirewallProfiles.Domain.Enabled | Should -Be $true
            $global:FirewallProfiles.Private.Enabled | Should -Be $true
            $global:FirewallProfiles.Public.Enabled | Should -Be $false
            $global:FirewallProfiles.Domain.DefaultInboundAction | Should -Be 'Block'
        }

        It 'verwijdert de regelgroep en een eventuele geplande taak' {
            & $script:Actie -Action Enable -ManagementHostIPv4 '192.168.0.210' -BlockedIPv4Ranges $script:Bereiken -AllowDhcp $true -ConfirmSeconds 120 -Examiner 'x' -Reason 'x' -ScriptText 'x' | Out-Null
            & $script:Actie -Action Disable | Out-Null

            @($global:FirewallRules | Where-Object Group -EQ 'Spoor Isolatie') | Should -BeNullOrEmpty
            $global:ScheduledTasks.ContainsKey('Spoor Isolatie Veiligheidsnet') | Should -Be $false
        }

        It 'gooit een duidelijke fout als Enable hier nooit gedraaid heeft' {
            { & $script:Actie -Action Disable } | Should -Throw -ExpectedMessage '*nooit*uitgevoerd*'
        }
    }

    Context 'GetStatus' {
        It 'meldt IsIsolated $false zonder regels' {
            $resultaat = & $script:Actie -Action GetStatus
            $resultaat.IsIsolated | Should -Be $false
            $resultaat.RuleCount | Should -Be 0
        }

        It 'meldt IsIsolated $true met de bewaarde Examiner/Reason, en of het veiligheidsnet er nog staat' {
            & $script:Actie -Action Enable -ManagementHostIPv4 '192.168.0.210' -BlockedIPv4Ranges $script:Bereiken -AllowDhcp $true -ConfirmSeconds 120 -Examiner 'BEHEER\jan' -Reason 'Verdachte C2' -ScriptText 'x' | Out-Null

            $resultaat = & $script:Actie -Action GetStatus
            $resultaat.IsIsolated | Should -Be $true
            $resultaat.IsolatedBy | Should -Be 'BEHEER\jan'
            $resultaat.Reason | Should -Be 'Verdachte C2'
            $resultaat.RuleCount | Should -Be 8
            $resultaat.SafetyTaskPresent | Should -Be $true

            & $script:Actie -Action Confirm | Out-Null
            (& $script:Actie -Action GetStatus).SafetyTaskPresent | Should -Be $false
        }
    }
}
