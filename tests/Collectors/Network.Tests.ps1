BeforeAll {
    $script:Collect = Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Collectors\Network\Collect.ps1'

    function New-TestProcess {
        param([int]$Id, [string]$Name = 'test.exe', [string]$Path = 'C:\App\test.exe', [datetime]$Created = (Get-Date))
        [PSCustomObject]@{ ProcessId = $Id; Name = $Name; ExecutablePath = $Path; CreationDate = $Created }
    }

    function New-TestProcessInfo {
        # Simuleert wat Get-Process teruggeeft: enkel .Path telt hier, net als in Collect.ps1.
        param([string]$Path = $null)
        [PSCustomObject]@{ Path = $Path }
    }

    function New-TestTcp {
        param([string]$State, [string]$LocalAddress = '192.168.1.50', [int]$LocalPort = 50000, [string]$RemoteAddress = '192.168.1.10', [int]$RemotePort = 443, [int]$OwningProcess = 1000)
        [PSCustomObject]@{ State = $State; LocalAddress = $LocalAddress; LocalPort = $LocalPort; RemoteAddress = $RemoteAddress; RemotePort = $RemotePort; OwningProcess = $OwningProcess }
    }

    function New-TestUdp {
        param([string]$LocalAddress = '0.0.0.0', [int]$LocalPort = 500, [int]$OwningProcess = 1000)
        [PSCustomObject]@{ LocalAddress = $LocalAddress; LocalPort = $LocalPort; OwningProcess = $OwningProcess }
    }
}

Describe 'Collector C5 - Network' {
    BeforeEach {
        Mock -CommandName Get-NetUDPEndpoint -MockWith { @() }
    }

    It 'koppelt OwningProcess aan de naam en het pad via Win32_Process' {
        Mock -CommandName Get-CimInstance -MockWith { New-TestProcess -Id 1000 -Name 'chrome.exe' -Path 'C:\Program Files\chrome.exe' }
        Mock -CommandName Get-NetTCPConnection -MockWith { New-TestTcp -State 'Established' -OwningProcess 1000 }

        $item = @(& $script:Collect -Options @{})[0]
        $item.ProcessName | Should -Be 'chrome.exe'
        $item.ProcessPath | Should -Be 'C:\Program Files\chrome.exe'
        $item.ProcessCreated | Should -Not -BeNullOrEmpty
    }

    It 'laat ProcessName/-Path leeg als het proces niet (meer) gevonden wordt (PID-hergebruik/gestopt)' {
        Mock -CommandName Get-CimInstance -MockWith { New-TestProcess -Id 2000 -Name 'ander.exe' }
        Mock -CommandName Get-NetTCPConnection -MockWith { New-TestTcp -State 'Established' -OwningProcess 1000 }

        $item = @(& $script:Collect -Options @{})[0]
        $item.ProcessName | Should -BeNullOrEmpty
        $item.ProcessPath | Should -BeNullOrEmpty
        $item.PathSource | Should -Be 'Onbekend'
    }

    It 'markeert een pad uit Win32_Process als PathSource WMI' {
        Mock -CommandName Get-CimInstance -MockWith { New-TestProcess -Id 1000 -Path 'C:\Program Files\chrome.exe' }
        Mock -CommandName Get-NetTCPConnection -MockWith { New-TestTcp -State 'Established' -OwningProcess 1000 }

        $item = @(& $script:Collect -Options @{})[0]
        $item.ProcessPath | Should -Be 'C:\Program Files\chrome.exe'
        $item.PathSource | Should -Be 'WMI'
    }

    It 'valt terug op Get-Process.Path als Win32_Process.ExecutablePath leeg is (beveiligd proces, bv. lsass.exe)' {
        # WMI (Win32_Process.ExecutablePath) geeft GEEN pad voor beveiligde (PPL-)processen:
        # Get-Process.Path gebruikt QueryFullProcessImageName, dat ook met beperkte rechten werkt.
        Mock -CommandName Get-CimInstance -MockWith { New-TestProcess -Id 1000 -Name 'lsass.exe' -Path '' }
        Mock -CommandName Get-NetTCPConnection -MockWith { New-TestTcp -State 'Established' -OwningProcess 1000 }
        Mock -CommandName Get-Process -MockWith { New-TestProcessInfo -Path 'C:\Windows\System32\lsass.exe' }

        $item = @(& $script:Collect -Options @{})[0]
        $item.ProcessPath | Should -Be 'C:\Windows\System32\lsass.exe'
        $item.PathSource | Should -Be 'Proces'
        Should -Invoke -CommandName Get-Process -Times 1 -Exactly
    }

    It 'laat het pad leeg (PathSource Onbekend) als ook Get-Process geen pad geeft' {
        Mock -CommandName Get-CimInstance -MockWith { New-TestProcess -Id 1000 -Name 'lsass.exe' -Path '' }
        Mock -CommandName Get-NetTCPConnection -MockWith { New-TestTcp -State 'Established' -OwningProcess 1000 }
        Mock -CommandName Get-Process -MockWith { New-TestProcessInfo -Path '' }

        $item = @(& $script:Collect -Options @{})[0]
        $item.ProcessPath | Should -BeNullOrEmpty
        $item.PathSource | Should -Be 'Onbekend'
    }

    It 'vraagt Get-Process maar ÉÉN keer per uniek PID, ook met meerdere verbindingen van hetzelfde (beveiligde) proces' {
        Mock -CommandName Get-CimInstance -MockWith { New-TestProcess -Id 1000 -Name 'svchost.exe' -Path '' }
        Mock -CommandName Get-NetTCPConnection -MockWith {
            New-TestTcp -State 'Established' -OwningProcess 1000 -RemotePort 443
            New-TestTcp -State 'Established' -OwningProcess 1000 -RemotePort 8080
        }
        Mock -CommandName Get-Process -MockWith { New-TestProcessInfo -Path 'C:\Windows\System32\svchost.exe' }

        @(& $script:Collect -Options @{}) | ForEach-Object { $_.ProcessPath | Should -Be 'C:\Windows\System32\svchost.exe' }
        Should -Invoke -CommandName Get-Process -Times 1 -Exactly
    }

    It 'herkent een privaat en een publiek extern adres' {
        Mock -CommandName Get-CimInstance -MockWith { New-TestProcess -Id 1000 }
        Mock -CommandName Get-NetTCPConnection -MockWith {
            New-TestTcp -State 'Established' -RemoteAddress '192.168.1.10'
            New-TestTcp -State 'Established' -RemoteAddress '8.8.8.8'
            New-TestTcp -State 'Established' -RemoteAddress '169.254.1.1'
        }

        $items = @(& $script:Collect -Options @{})
        ($items | Where-Object RemoteAddress -EQ '192.168.1.10').IsPrivateRemote | Should -Be $true
        ($items | Where-Object RemoteAddress -EQ '8.8.8.8').IsPrivateRemote | Should -Be $false
        ($items | Where-Object RemoteAddress -EQ '169.254.1.1').IsPrivateRemote | Should -Be $true
    }

    It 'herkent een IPv6 ULA (fc00::/7) als privaat' {
        Mock -CommandName Get-CimInstance -MockWith { New-TestProcess -Id 1000 }
        Mock -CommandName Get-NetTCPConnection -MockWith { New-TestTcp -State 'Established' -RemoteAddress 'fd12:3456:789a::1' }

        (@(& $script:Collect -Options @{})[0]).IsPrivateRemote | Should -Be $true
    }

    It 'markeert een Listen-verbinding als Direction Listen' {
        Mock -CommandName Get-CimInstance -MockWith { New-TestProcess -Id 1000 }
        Mock -CommandName Get-NetTCPConnection -MockWith { New-TestTcp -State 'Listen' -LocalPort 443 -RemoteAddress '0.0.0.0' -RemotePort 0 }

        (@(& $script:Collect -Options @{})[0]).Direction | Should -Be 'Listen'
    }

    It 'markeert een Established-verbinding op een luisterende poort als Inbound' {
        Mock -CommandName Get-CimInstance -MockWith { New-TestProcess -Id 1000 }
        Mock -CommandName Get-NetTCPConnection -MockWith {
            New-TestTcp -State 'Listen' -LocalPort 443 -RemoteAddress '0.0.0.0' -RemotePort 0
            New-TestTcp -State 'Established' -LocalPort 443 -RemoteAddress '192.168.1.10' -RemotePort 51000
        }

        $established = @(& $script:Collect -Options @{} | Where-Object State -EQ 'Established')
        $established[0].Direction | Should -Be 'Inbound'
    }

    It 'markeert een Established-verbinding op een gewone (niet-luisterende) poort als Outbound' {
        Mock -CommandName Get-CimInstance -MockWith { New-TestProcess -Id 1000 }
        Mock -CommandName Get-NetTCPConnection -MockWith { New-TestTcp -State 'Established' -LocalPort 51000 -RemoteAddress '192.168.1.10' -RemotePort 443 }

        (@(& $script:Collect -Options @{})[0]).Direction | Should -Be 'Outbound'
    }

    It 'markeert SynSent altijd als Outbound' {
        Mock -CommandName Get-CimInstance -MockWith { New-TestProcess -Id 1000 }
        Mock -CommandName Get-NetTCPConnection -MockWith { New-TestTcp -State 'SynSent' -LocalPort 51000 -RemoteAddress '192.168.1.10' -RemotePort 443 }

        (@(& $script:Collect -Options @{})[0]).Direction | Should -Be 'Outbound'
    }

    It 'markeert Spoor''s eigen WinRM-verbinding naar de beheer-pc als IsSpoorFootprint' {
        Mock -CommandName Get-CimInstance -MockWith { New-TestProcess -Id 1000 -Name 'wsmprovhost.exe' }
        Mock -CommandName Get-NetTCPConnection -MockWith {
            New-TestTcp -State 'Established' -LocalPort 5986 -RemoteAddress '192.168.1.10' -RemotePort 51000
            New-TestTcp -State 'Established' -LocalPort 443 -RemoteAddress '192.168.1.10' -RemotePort 51001
        }

        $items = @(& $script:Collect -Options @{ ManagementHostIPAddress = '192.168.1.10' })
        ($items | Where-Object LocalPort -EQ 5986).IsSpoorFootprint | Should -Be $true
        ($items | Where-Object LocalPort -EQ 443).IsSpoorFootprint | Should -Be $false
    }

    It 'laat een niet-luisterende/verbonden state (bv. Closed) weg' {
        Mock -CommandName Get-CimInstance -MockWith { New-TestProcess -Id 1000 }
        Mock -CommandName Get-NetTCPConnection -MockWith { New-TestTcp -State 'Closed' }

        @(& $script:Collect -Options @{}) | Should -BeNullOrEmpty
    }

    It 'laat Listen weg met -IncludeListening:$false' {
        Mock -CommandName Get-CimInstance -MockWith { New-TestProcess -Id 1000 }
        Mock -CommandName Get-NetTCPConnection -MockWith { New-TestTcp -State 'Listen' -RemoteAddress '0.0.0.0' -RemotePort 0 }

        @(& $script:Collect -Options @{ IncludeListening = $false }) | Should -BeNullOrEmpty
    }

    It 'neemt UDP-eindpunten mee als Direction Listen, zonder -IncludeUdp:$false' {
        Mock -CommandName Get-CimInstance -MockWith { New-TestProcess -Id 1000 }
        Mock -CommandName Get-NetTCPConnection -MockWith { @() }
        Mock -CommandName Get-NetUDPEndpoint -MockWith { New-TestUdp -LocalPort 500 }

        $item = @(& $script:Collect -Options @{})[0]
        $item.Protocol | Should -Be 'UDP'
        $item.Direction | Should -Be 'Listen'
    }

    It 'laat UDP weg met -IncludeUdp:$false' {
        Mock -CommandName Get-CimInstance -MockWith { New-TestProcess -Id 1000 }
        Mock -CommandName Get-NetTCPConnection -MockWith { @() }
        Mock -CommandName Get-NetUDPEndpoint -MockWith { New-TestUdp }

        @(& $script:Collect -Options @{ IncludeUdp = $false }) | Should -BeNullOrEmpty
        Should -Invoke -CommandName Get-NetUDPEndpoint -Times 0
    }

    It 'herkent loopback op zowel IPv4 als IPv6' {
        Mock -CommandName Get-CimInstance -MockWith { New-TestProcess -Id 1000 }
        Mock -CommandName Get-NetTCPConnection -MockWith {
            New-TestTcp -State 'Established' -LocalAddress '127.0.0.1' -RemoteAddress '127.0.0.1'
            New-TestTcp -State 'Established' -LocalAddress '::1' -RemoteAddress '::1'
        }

        @(& $script:Collect -Options @{}) | ForEach-Object { $_.IsLoopback | Should -Be $true }
    }
}
