<#
    Integratietests: voeren de echte collectors uit op DEZE pc, zonder mocks. Dat is veilig,
    want collectors lezen enkel. Ze duren wel langer (alle processen worden gehasht), dus
    draaien ze enkel met: scripts/Invoke-SpoorTests.ps1 -IncludeIntegration
#>

BeforeDiscovery {
    $script:IsAdmin = $IsWindows -and ([System.Security.Principal.WindowsPrincipal][System.Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)
    # Waar Install-SpoorTool de tool zet met de configuratie in config/
    $script:HeeftAutoruns = Test-Path -LiteralPath (Join-Path -Path $PSScriptRoot -ChildPath '..\..\config\Tools\autorunsc64.exe')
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

    $script:ToolMap = Join-Path -Path $PSScriptRoot -ChildPath '..\..\config\Tools'

    function Test-AutostartData {
        param($Envelop, [string]$Bron)
        $Envelop.Message | Should -BeNullOrEmpty
        $Envelop.Status | Should -Be 'OK'
        $Envelop.ItemCount | Should -BeGreaterThan 100
        $bronnen = @($Envelop.Data.Source | Sort-Object -Unique)
        if ($Bron -eq 'Autoruns') {
            # Mode Autoruns vult ALTIJD aan met de ingebouwde methode voor de Run/RunOnce-
            # sleutels en Startup-map van elke aangemelde gebruiker (zie Get-SpoorAutostart
            # Supplement in Collect.ps1, Fix 5): Autoruns zelf draait via remoting als het
            # Spoor-account en ziet de HKCU-hive van een ANDERE, echt aangemelde gebruiker
            # daardoor niet betrouwbaar. 'Builtin' komt dus TERECHT naast 'Autoruns' voor zodra
            # zo'n aanvullend item gevonden is (bv. een tweede aangemelde gebruiker op deze
            # testpc) - enkel een bron die geen van beide is, zou op een echte bug wijzen.
            $bronnen | Should -Contain 'Autoruns'
            $bronnen | Should -BeIn @('Autoruns', 'Builtin')
        } else {
            $bronnen | Should -Be $Bron
        }
        $dienst = @($Envelop.Data | Where-Object { $_.Category -eq 'Services' -and $_.Entry -eq 'EventLog' })[0]
        # Autoruns toont de DLL die in svchost.exe draait, de ingebouwde methode enkel svchost.exe
        $verwacht = @{ Autoruns = 'wevtsvc\.dll$'; Builtin = 'svchost\.exe$' }
        $dienst.ImagePath | Should -Match $verwacht[$Bron]
        $dienst.SignatureStatus | Should -Be 'Valid'
        $dienst.Sha256 | Should -Match '^[0-9A-F]{64}$'
        $dienst.Key | Should -Be 'services|hklm\system\currentcontrolset\services|eventlog'
        @($Envelop.Data | Where-Object Category -EQ 'ScheduledTasks').Count | Should -BeGreaterThan 10
    }

    function Test-AccountData {
        param($Envelop)
        $Envelop.Message | Should -BeNullOrEmpty
        $Envelop.Status | Should -Be 'OK'
        # Het ingebouwde admin-account (RID 500) bestaat altijd, hoe het ook heet
        $admin = @($Envelop.Data | Where-Object { $_.RecordType -eq 'Account' -and $_.Sid -like '*-500' })
        $admin.Count | Should -Be 1
        $admin[0].IsAdmin | Should -Be $true
        @($Envelop.Data | Where-Object { $_.RecordType -eq 'GroupMember' -and $_.GroupSid -eq 'S-1-5-32-544' }).Count | Should -BeGreaterThan 0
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

Describe 'C2 en C3 echt uitvoeren in PowerShell 7 (administrator)' -Tag 'Integration' -Skip:(-not $script:IsAdmin) {
    BeforeAll {
        function Invoke-Lokaal {
            param([string]$Naam, [hashtable]$Opties = @{})
            InModuleScope -ModuleName Spoor -Parameters @{ Naam = $Naam; Opties = $Opties; Map = $script:ToolMap } {
                param($Naam, $Opties, $Map)
                Invoke-SpoorCollectorRun -Collector (Get-SpoorCollector -Name $Naam) -Options $Opties -ComputerName $env:COMPUTERNAME -Local -ToolPath $Map
            }
        }
    }

    It 'C2 ingebouwd' {
        Test-AutostartData -Envelop (Invoke-Lokaal -Naam 'Autostarts' -Opties @{ Mode = 'Builtin' }) -Bron 'Builtin'
    }

    It 'C2 met Autoruns, zonder iets in het register achter te laten' -Skip:(-not $script:HeeftAutoruns) {
        $voor = Test-Path -LiteralPath 'HKCU:\Software\Sysinternals\Autoruns'
        $envelop = Invoke-Lokaal -Naam 'Autostarts' -Opties @{ Mode = 'Autoruns' }
        Test-AutostartData -Envelop $envelop -Bron 'Autoruns'
        $envelop.ToolsUsed[0].Name | Should -Be 'autorunsc64.exe'
        Test-Path -LiteralPath 'HKCU:\Software\Sysinternals\Autoruns' | Should -Be $voor
    }

    It 'C3' {
        Test-AccountData -Envelop (Invoke-Lokaal -Naam 'Accounts')
    }

    It 'C4 leest events, audit-status en loggegevens, zonder iets te wijzigen (enkel lezen)' {
        $envelop = Invoke-Lokaal -Naam 'Events'
        $envelop.Message | Should -BeNullOrEmpty
        $envelop.Status | Should -Be 'OK'
        # Op een gewone ontwikkel-pc is er zeker minstens één AuditStatus- en twee
        # LogInfo-records (Security, System); of er ook Event-records zijn hangt af van wat
        # er de laatste 7 dagen echt gebeurd is, dus dat testen we hier niet verplicht.
        @($envelop.Data | Where-Object RecordType -EQ 'AuditStatus').Count | Should -BeGreaterThan 0
        $logs = @($envelop.Data | Where-Object RecordType -EQ 'LogInfo')
        $logs.LogName | Sort-Object | Should -Be @('Security', 'System')
        @($envelop.Data | Where-Object RecordType -EQ 'CollectionSummary').Count | Should -Be 1
    }

    It 'C5 geeft echte netwerkverbindingen terug, gekoppeld aan een proces' {
        $envelop = Invoke-Lokaal -Naam 'Network'
        $envelop.Message | Should -BeNullOrEmpty
        $envelop.Status | Should -Be 'OK'
        $envelop.Data.Count | Should -BeGreaterThan 0
        # Op een gewone ontwikkel-pc luistert er altijd wel iets (minstens de eigen WinRM-poort
        # tijdens deze testrun, of een andere Windows-dienst)
        @($envelop.Data | Where-Object Direction -EQ 'Listen').Count | Should -BeGreaterThan 0
        @($envelop.Data | Where-Object { $_.ProcessName }).Count | Should -BeGreaterThan 0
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

    It 'C2 ingebouwd, vanuit 5.1' -Skip:(-not $script:IsAdmin) {
        $envelop = InModuleScope -ModuleName Spoor -Parameters @{ S = $script:Sessie } { param($S) Invoke-SpoorCollectorRun -Collector (Get-SpoorCollector -Name 'Autostarts') -Options @{ Mode = 'Builtin' } -ComputerName 'PC' -Session $S }
        Test-AutostartData -Envelop $envelop -Bron 'Builtin'
    }

    It 'C2 met Autoruns, vanuit 5.1: kopieert de tool echt via de sessie en ruimt de map op' -Skip:(-not ($script:IsAdmin -and $script:HeeftAutoruns)) {
        $runId = [guid]::NewGuid().ToString()
        $envelop = InModuleScope -ModuleName Spoor -Parameters @{ S = $script:Sessie; Map = $script:ToolMap; Run = $runId } { param($S, $Map, $Run) Invoke-SpoorCollectorRun -Collector (Get-SpoorCollector -Name 'Autostarts') -Options @{ Mode = 'Autoruns' } -ComputerName 'PC' -Session $S -ToolPath $Map -RunId $Run }
        Test-AutostartData -Envelop $envelop -Bron 'Autoruns'
        Test-Path -LiteralPath (Join-Path -Path $env:TEMP -ChildPath "Spoor-$runId") | Should -Be $false
    }

    It 'C3, vanuit 5.1' -Skip:(-not $script:IsAdmin) {
        Test-AccountData -Envelop (Invoke-ViaSessie -Naam 'Accounts')
    }

    It 'C4, vanuit 5.1' -Skip:(-not $script:IsAdmin) {
        $envelop = Invoke-ViaSessie -Naam 'Events'
        $envelop.Status | Should -Be 'OK'
        @($envelop.Data | Where-Object RecordType -EQ 'AuditStatus').Count | Should -BeGreaterThan 0
        @($envelop.Data | Where-Object RecordType -EQ 'LogInfo').Count | Should -Be 2
    }

    It 'C5, vanuit 5.1' -Skip:(-not $script:IsAdmin) {
        $envelop = Invoke-ViaSessie -Naam 'Network'
        $envelop.Status | Should -Be 'OK'
        $envelop.Data.Count | Should -BeGreaterThan 0
        @($envelop.Data | Where-Object { $_.ProcessName }).Count | Should -BeGreaterThan 0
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
