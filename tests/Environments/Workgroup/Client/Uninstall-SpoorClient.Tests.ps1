BeforeAll {
    $script:ScriptPad = Join-Path -Path $PSScriptRoot -ChildPath '..\..\..\..\src\Spoor\Environments\Workgroup\Client\Uninstall-SpoorClient.ps1'

    # Cmdlets die hier niet bestaan krijgen een lege stub, zodat Pester ze kan mocken.
    # GEEN ENKELE test hieronder mag deze echt aanroepen: alles wat het systeem zou
    # kunnen wijzigen, wordt gemockt.
    $script:TeMockenCmdlets = @(
        'Get-NetFirewallRule', 'Remove-NetFirewallRule',
        'Get-LocalUser', 'Remove-LocalUser'
    )
    foreach ($cmdletNaam in $script:TeMockenCmdlets) {
        if (-not (Get-Command -Name $cmdletNaam -ErrorAction SilentlyContinue)) {
            New-Item -Path "function:script:$cmdletNaam" -Value { } -Force | Out-Null
        }
    }
}

Describe 'Uninstall-SpoorClient' {
    BeforeEach {
        # Alles wat het systeem zou kunnen wijzigen, wordt gemockt: dit script mag op
        # deze testmachine niets echt aanraken (geen account, firewall, certificaat of
        # register).
        Mock -CommandName Get-NetFirewallRule -ParameterFilter { $Group -eq 'Spoor' } -MockWith { @() }
        Mock -CommandName Get-NetFirewallRule -ParameterFilter { $Name -eq 'WINRM-HTTP-In-TCP*' } -MockWith {
            @([PSCustomObject]@{ Name = 'WINRM-HTTP-In-TCP' })
        }
        Mock -CommandName Remove-NetFirewallRule
        Mock -CommandName Get-ChildItem -ParameterFilter { $Path -eq 'WSMan:\localhost\Listener' } -MockWith { @() }
        Mock -CommandName Get-ChildItem -ParameterFilter { $Path -eq 'Cert:\LocalMachine\My' } -MockWith { @() }
        Mock -CommandName Get-ItemProperty -ParameterFilter { $Name -eq 'PreviousLocalAccountTokenFilterPolicy' } -MockWith { $null }
        Mock -CommandName Get-LocalUser -MockWith { $null }
        Mock -CommandName Remove-LocalUser
        Mock -CommandName Test-Path -ParameterFilter { $Path -eq 'HKLM:\SOFTWARE\Spoor' } -MockWith { $false }
    }

    It "schakelt de ingebouwde WinRM HTTP-firewallregels NIET opnieuw in, en meldt dat ze uitgeschakeld blijven" {
        $uitvoer = & $script:ScriptPad -Confirm:$false 6>&1 | Out-String

        Should -Invoke -CommandName Remove-NetFirewallRule -Times 0
        $uitvoer | Should -Match 'Firewallregels WinRM HTTP \(ingebouwd\)'
        $uitvoer | Should -Match 'Overgeslagen'
        $uitvoer | Should -Match 'Enable-PSRemoting -Force'
    }

    It 'toont de correcte slotmelding: geen listener meer, met Enable-PSRemoting en Disable-PSRemoting' {
        $uitvoer = & $script:ScriptPad -Confirm:$false 6>&1 | Out-String

        $uitvoer | Should -Match 'PowerShell Remoting heeft nu geen listener meer'
        $uitvoer | Should -Match 'Enable-PSRemoting -Force'
        $uitvoer | Should -Match 'Disable-PSRemoting -Force'
        $uitvoer | Should -Not -Match 'NIET uitgeschakeld: andere software'
    }
}
