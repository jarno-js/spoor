<#
    Integratietests: voeren de echte collectors uit op DEZE pc, zonder mocks. Dat is veilig,
    want collectors lezen enkel. Ze duren wel langer (alle processen worden gehasht), dus
    draaien ze enkel met: scripts/Invoke-SpoorTests.ps1 -IncludeIntegration
#>

BeforeDiscovery {
    $script:Heeft51 = $IsWindows -and $null -ne (Get-Command -Name 'powershell.exe' -ErrorAction SilentlyContinue)
}

BeforeAll {
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1') -Force

    function Test-ProcesData {
        param($Data, [string]$EigenProces)
        $Data.Count | Should -BeGreaterThan 10
        $Data[0].PSObject.Properties.Name -join ',' |
            Should -Be 'ProcessId,ParentProcessId,ParentName,Name,ExecutablePath,CommandLine,CreationDate,SessionId,Owner,Sha256,SignatureStatus,Signer,Error'
        # Ons eigen proces kunnen we ook zonder adminrechten volledig lezen
        $eigen = @($Data | Where-Object { $_.Name -eq $EigenProces -and $_.Sha256 })[0]
        $eigen.Sha256 | Should -Match '^[0-9A-F]{64}$'
        $eigen.SignatureStatus | Should -Be 'Valid'
        $eigen.Owner | Should -Match '\\'
        $eigen.CommandLine | Should -Not -BeNullOrEmpty
        $eigen.CreationDate | Should -Match '^\d{4}-\d{2}-\d{2}T.*Z$'
    }

    function Test-SysteemData {
        param($Data)
        $Data.Count | Should -Be 1
        $Data[0].ComputerName | Should -Be $env:COMPUTERNAME
        $Data[0].OSCaption | Should -Match 'Windows'
        $Data[0].MemoryGB | Should -BeGreaterThan 0
        $Data[0].TimeZoneId | Should -Not -BeNullOrEmpty
        $Data[0].CurrentTimeUtc | Should -Match 'Z$'
        $Data[0].Error | Should -BeNullOrEmpty
    }
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Collectors echt uitvoeren in PowerShell 7' -Tag 'Integration' -Skip:(-not $IsWindows) {
    It 'C1 geeft processen terug' {
        $data = InModuleScope -ModuleName Spoor { $c = Get-SpoorCollector -Name 'Processes'; @(& $c.ScriptBlock -Options $c.DefaultOptions) }
        Test-ProcesData -Data $data -EigenProces 'pwsh.exe'
    }

    It 'C6 geeft systeemgegevens terug' {
        Test-SysteemData -Data (InModuleScope -ModuleName Spoor { $c = Get-SpoorCollector -Name 'System'; @(& $c.ScriptBlock -Options @{}) })
    }
}

# New-PSSession -UseWindowsPowerShell opent een echte PSSession naar een lokaal powershell.exe
# (5.1). Het scriptblock gaat dus, net als bij een doel-pc, als tekst naar een ander proces en
# de objecten komen geserialiseerd terug. Enkel WinRM en het netwerk ontbreken.
Describe 'Collectors echt uitvoeren via een sessie in Windows PowerShell 5.1' -Tag 'Integration' -Skip:(-not $script:Heeft51) {
    BeforeAll {
        $script:Sessie = New-PSSession -UseWindowsPowerShell
        function Invoke-ViaSessie {
            param([string]$Naam)
            InModuleScope -ModuleName Spoor -Parameters @{ Naam = $Naam; Sessie = $script:Sessie } {
                param($Naam, $Sessie)
                $c = Get-SpoorCollector -Name $Naam
                Invoke-SpoorCollectorRun -Collector $c -Options $c.DefaultOptions -ComputerName $env:COMPUTERNAME -Session $Sessie
            }
        }
    }

    AfterAll {
        if ($script:Sessie) { Remove-PSSession -Session $script:Sessie }
    }

    It 'C1 geeft processen terug zonder remoting-eigenschappen' {
        $envelop = Invoke-ViaSessie -Naam 'Processes'
        $envelop.Status | Should -Be 'OK'
        Test-ProcesData -Data $envelop.Data -EigenProces 'powershell.exe'
    }

    It 'C6 geeft systeemgegevens terug, vanuit 5.1, met een klokafwijking van bijna nul' {
        $envelop = Invoke-ViaSessie -Naam 'System'
        $envelop.Status | Should -Be 'OK'
        Test-SysteemData -Data $envelop.Data
        $envelop.Data[0].PSVersion | Should -Match '^5\.1'
        # Zelfde pc, dus dezelfde klok
        [math]::Abs((InModuleScope -ModuleName Spoor -Parameters @{ E = $envelop } { param($E) Get-SpoorClockOffset -Envelope $E })) | Should -BeLessThan 2
    }
}
