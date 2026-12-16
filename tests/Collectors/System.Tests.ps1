BeforeAll {
    $script:Collect = Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Collectors\System\Collect.ps1'
}

Describe 'Collector C6 - System' {
    BeforeEach {
        Mock -CommandName Get-CimInstance -ParameterFilter { $ClassName -eq 'Win32_OperatingSystem' } -MockWith {
            [PSCustomObject]@{
                Caption = 'Microsoft Windows 11 Pro'; Version = '10.0.26100'; BuildNumber = '26100'
                InstallDate = [datetime]'2025-01-01T12:00:00'; LastBootUpTime = (Get-Date).AddHours(-5)
            }
        }
        Mock -CommandName Get-CimInstance -ParameterFilter { $ClassName -eq 'Win32_ComputerSystem' } -MockWith {
            [PSCustomObject]@{ PartOfDomain = $false; Domain = 'WORKGROUP'; Workgroup = 'WORKGROUP'; Manufacturer = 'HP'; Model = 'Test'; TotalPhysicalMemory = 16GB }
        }
        Mock -CommandName Get-CimInstance -ParameterFilter { $ClassName -eq 'Win32_Processor' } -MockWith { [PSCustomObject]@{ Name = 'CPU X  ' } }
        Mock -CommandName Get-TimeZone -MockWith { [System.TimeZoneInfo]::CreateCustomTimeZone('Test', [timespan]'-03:30', 'Test', 'Test') }
    }

    It 'geeft een object met alle gegevens' {
        $resultaat = @(& $script:Collect -Options @{})
        $resultaat.Count | Should -Be 1
        $systeem = $resultaat[0]
        $systeem.ComputerName | Should -Be $env:COMPUTERNAME
        $systeem.PartOfDomain | Should -Be $false
        $systeem.Workgroup | Should -Be 'WORKGROUP'
        $systeem.Domain | Should -BeNullOrEmpty
        $systeem.OSCaption | Should -Be 'Microsoft Windows 11 Pro'
        $systeem.OSEdition | Should -Be 'Pro'
        $systeem.OSVersion | Should -Be '10.0.26100'
        $systeem.OSBuild | Should -Be 26100
        $systeem.InstallDate | Should -Match 'Z$'
        $systeem.LastBootUpTime | Should -Match 'Z$'
        $systeem.UptimeHours | Should -Be 5
        $systeem.TimeZoneId | Should -Be 'Test'
        $systeem.UtcOffset | Should -Be '-03:30'
        $systeem.Manufacturer | Should -Be 'HP'
        $systeem.Processor | Should -Be 'CPU X'
        $systeem.MemoryGB | Should -Be 16
        $systeem.PSVersion | Should -Not -BeNullOrEmpty
        $systeem.CurrentTimeUtc | Should -Match '^\d{4}-\d{2}-\d{2}T.*Z$'
        $systeem.Error | Should -BeNullOrEmpty
    }

    It 'vult enkel de andere velden in als een bron faalt' {
        Mock -CommandName Get-CimInstance -ParameterFilter { $ClassName -eq 'Win32_OperatingSystem' } -MockWith { throw 'WMI stuk' }
        $systeem = & $script:Collect -Options @{}
        $systeem.OSCaption | Should -BeNullOrEmpty
        $systeem.Manufacturer | Should -Be 'HP'
        $systeem.Error | Should -Be 'Besturingssysteem: WMI stuk'
        $systeem.CurrentTimeUtc | Should -Not -BeNullOrEmpty
    }
}
