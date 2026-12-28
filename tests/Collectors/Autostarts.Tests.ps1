BeforeAll {
    $script:Collect = Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Collectors\Autostarts\Collect.ps1'
    $script:Csv = Join-Path -Path $PSScriptRoot -ChildPath '..\Testdata\autorunsc-utf16.csv'
    $script:Velden = 'Source,Category,Location,Entry,Enabled,ImagePath,LaunchString,Description,Publisher,SignatureStatus,Signer,Sha256,LastModified,Key,Error'

    # Een nep-autorunsc: kopieert een voorbeeldbestand naar wat na -o staat
    function New-NepAutoruns {
        param([string]$Bron, [int]$ExitCode = 0)
        $map = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString())
        New-Item -ItemType Directory -Path $map | Out-Null
        $pad = Join-Path -Path $map -ChildPath 'autorunsc64.ps1'
        @"
`$args -join ' ' | Set-Content -LiteralPath '$map\argumenten.txt'
if ('$Bron') { Copy-Item -LiteralPath '$Bron' -Destination `$args[[array]::IndexOf(`$args, '-o') + 1] }
exit $ExitCode
"@ | Set-Content -LiteralPath $pad
        $pad
    }
    function Invoke-Autoruns {
        param([string]$Programma, [string]$Mode = 'Autoruns')
        @(& $script:Collect -Options @{ Mode = $Mode; ToolPaths = @{ 'autorunsc64.exe' = $Programma } })
    }
}

Describe 'Collector C2 - Autoruns' {
    BeforeAll {
        # De aanvulling (Fix 5) mag deze bestaande, volledig gecontroleerde tests niet laten
        # afhangen van wie er op DEZE (test-)pc toevallig aangemeld is of een Startup-map heeft;
        # 'niemand gevonden' houdt het resultaat gelijk aan vroeger. Het samenvoegen zelf en de
        # Metadata-telling staan apart getest in 'Collector C2 - aanvulling op Autoruns (Fix 5)'.
        # Standaardmock (zonder filter): deze tests roepen Get-ChildItem ook rechtstreeks aan
        # (bv. om het csv-bestand te controleren); zonder vangnet gooit Pester 6 daar een fout.
        # $PSBoundParameters staat in de mock-scriptblock LEEG (Pester zet enkel de gewone
        # variabelen); daarom hieronder met de hand samengesteld. Get-Variable in plaats van
        # rechtstreeks $Filter/$Directory/... lezen: anders onder Set-StrictMode een fout als
        # die parameter niet meegegeven is (ook gezien in een volledige testrun, waar Strict-
        # Mode van een andere test bleef hangen).
        $echteGetChildItem = Get-Command -Name Get-ChildItem -CommandType Cmdlet
        Mock -CommandName Get-ChildItem -MockWith {
            $splat = @{ LiteralPath = $LiteralPath }
            $filterWaarde = Get-Variable -Name Filter -ErrorAction SilentlyContinue -ValueOnly
            if ($filterWaarde) { $splat.Filter = $filterWaarde }
            if ((Get-Variable -Name Directory -ErrorAction SilentlyContinue -ValueOnly)) { $splat.Directory = $true }
            if ((Get-Variable -Name File -ErrorAction SilentlyContinue -ValueOnly)) { $splat.File = $true }
            if ((Get-Variable -Name Force -ErrorAction SilentlyContinue -ValueOnly)) { $splat.Force = $true }
            & $echteGetChildItem @splat
        }
        Mock -CommandName Get-ChildItem -ParameterFilter { "$LiteralPath" -eq 'Registry::HKEY_USERS' } -MockWith { }
        Mock -CommandName Get-ChildItem -ParameterFilter { "$LiteralPath" -like '*\Users' } -MockWith { }

        $script:Tool = New-NepAutoruns -Bron $script:Csv
        $script:Items = Invoke-Autoruns -Programma $script:Tool
    }

    It 'leest het UTF-16-bestand en slaat tussentitels over' {
        $bytes = [System.IO.File]::ReadAllBytes($script:Csv)
        $bytes[0], $bytes[1] | Should -Be @(0xFF, 0xFE)
        $script:Items.Count | Should -Be 6
        $script:Items[0].PSObject.Properties.Name -join ',' | Should -Be $script:Velden
    }

    It 'zet een item om naar het genormaliseerde formaat' {
        $item = $script:Items | Where-Object Entry -EQ 'Geluid'
        $item.Source | Should -Be 'Autoruns'
        $item.Category | Should -Be 'Logon'
        $item.Enabled | Should -Be $true
        $item.ImagePath | Should -Be 'C:\Apps\geluid.exe'
        $item.LaunchString | Should -Be '"C:\Apps\geluid.exe" -stil'
        $item.Description | Should -Be "Caf$([char]0xE9) $([char]0xAE) geluid"
        $item.SignatureStatus | Should -Be 'Valid'
        $item.Signer | Should -Be 'Geluid BV'
        $item.Publisher | Should -Be 'Geluid BV'
        $item.LastModified | Should -Be '2026-11-16T16:16:35.0000000Z'
        $item.Key | Should -Be 'logon|hklm\software\microsoft\windows\currentversion\run|geluid'
    }

    It 'zet de SID in de plaats bij een item van een gebruiker, zodat gebruikers niet door elkaar lopen' {
        # SYSTEM bestaat op elke Windows-pc
        ($script:Items | Where-Object Entry -EQ 'VanGebruiker').Location | Should -Be 'HKU\S-1-5-18\Software\Microsoft\Windows\CurrentVersion\Run'
    }

    It 'splitst een geplande taak in map en naam' {
        $item = $script:Items | Where-Object Category -EQ 'ScheduledTasks'
        $item.Location | Should -Be '\Firma\'
        $item.Entry | Should -Be 'Update'
        $item.Enabled | Should -Be $false
    }

    It 'herkent een ontbrekend bestand en een onbewezen uitgever' {
        $weg = $script:Items | Where-Object Entry -EQ 'Weg'
        $weg.ImagePath | Should -Be 'C:\Apps\weg.exe'
        $weg.Error | Should -Match 'bestaat niet'
        $weg.SignatureStatus | Should -BeNullOrEmpty

        $onbewezen = $script:Items | Where-Object Entry -EQ 'Onbewezen'
        $onbewezen.SignatureStatus | Should -Be 'NotVerified'
        $onbewezen.Signer | Should -BeNullOrEmpty
        $onbewezen.Publisher | Should -Be 'Iemand'
    }

    It 'houdt de sleutel van een dienst per gebruiker stabiel na een nieuwe aanmelding' {
        $item = $script:Items | Where-Object Category -EQ 'Services'
        $item.Entry | Should -Be 'CDPUserSvc_107fc0'
        $item.Key | Should -BeLike '*|cdpusersvc_`*'
    }

    It 'leest ook ANSI, zoals autorunsc 14.31 met -o echt schrijft' {
        $ansi = Join-Path -Path $TestDrive -ChildPath 'ansi.csv'
        [System.IO.File]::WriteAllText($ansi, [System.IO.File]::ReadAllText($script:Csv), [System.Text.Encoding]::GetEncoding(0))
        $items = Invoke-Autoruns -Programma (New-NepAutoruns -Bron $ansi)
        ($items | ConvertTo-Json) | Should -Be ($script:Items | ConvertTo-Json)
    }

    It 'vraagt alle gebruikers en UTC-tijden, en laat het csv-bestand niet achter' {
        $map = Split-Path -Path $script:Tool -Parent
        Get-Content -LiteralPath (Join-Path -Path $map -ChildPath 'argumenten.txt') | Should -Match '^-accepteula -nobanner -a \* -c -h -s -t -o .*\.csv \*$'
        @(Get-ChildItem -LiteralPath $map -Filter '*.csv').Count | Should -Be 0
    }

    It 'geeft een fout als autorunsc mislukt met Mode Autoruns' {
        { Invoke-Autoruns -Programma (New-NepAutoruns -ExitCode 5) } | Should -Throw -ExpectedMessage '*code 5*'
    }

    It 'geeft een fout bij Mode Autoruns zonder tool, en bij een onbekende Mode' {
        { & $script:Collect -Options @{ Mode = 'Autoruns'; ToolPaths = @{} } } | Should -Throw -ExpectedMessage '*Install-SpoorTool*'
        { & $script:Collect -Options @{ Mode = 'Iets' } } | Should -Throw -ExpectedMessage "*Onbekende Mode*"
    }
}

Describe 'Collector C2 - aanvulling op Autoruns (Fix 5)' {
    # Autoruns draait via remoting als spoor-admin (een netwerk-aanmelding) en ziet de HKCU-hive
    # van andere, ECHT aangemelde gebruikers niet betrouwbaar. Daarom vult Spoor, OOK in Mode
    # Autoruns, altijd aan met de ingebouwde methode voor Run/RunOnce en de Startup-map van elke
    # geladen gebruikershive/elke gebruiker in C:\Users (zie Get-SpoorAutostartSupplement).
    BeforeEach {
        $script:Tool = New-NepAutoruns -Bron $script:Csv
        Mock -CommandName Get-ChildItem -ParameterFilter { "$LiteralPath" -like '*\Users' } -MockWith { }
        # Standaardmock (zonder filter): Get-AutorunsItem roept Test-Path ook aan voor de
        # EULA-registersleutel (HKCU:\Software\Sysinternals); zonder vangnet gooit Pester 6 daar
        # een fout.
        $echteTestPath = Get-Command -Name Test-Path -CommandType Cmdlet
        Mock -CommandName Test-Path -MockWith { & $echteTestPath -LiteralPath $LiteralPath }
    }

    It 'vult aan met het Run-item van een gebruiker die Autoruns miste, met Source Builtin' {
        Mock -CommandName Get-ChildItem -ParameterFilter { "$LiteralPath" -eq 'Registry::HKEY_USERS' } -MockWith {
            [PSCustomObject]@{ PSChildName = 'S-1-5-21-1' }
        }
        Mock -CommandName Test-Path -ParameterFilter { "$LiteralPath" -like 'Registry::*Run' } -MockWith { $true }
        Mock -CommandName Get-Item -ParameterFilter { "$LiteralPath" -like 'Registry::*\Run' } -MockWith {
            $sleutel = [PSCustomObject]@{}
            $sleutel | Add-Member -MemberType ScriptMethod -Name GetValueNames -Value { 'SpoorDemo' }
            $sleutel | Add-Member -MemberType ScriptMethod -Name GetValue -Value { 'C:\Apps\demo.exe' }
            $sleutel
        }

        $items = Invoke-Autoruns -Programma $script:Tool
        $nieuw = $items | Where-Object Entry -EQ 'SpoorDemo'
        $nieuw.Source | Should -Be 'Builtin'
        $nieuw.Category | Should -Be 'Logon'
        $nieuw.Location | Should -Be 'HKU\S-1-5-21-1\Software\Microsoft\Windows\CurrentVersion\Run'

        # De Autoruns-items zelf blijven gewoon aanwezig: dit is een aanvulling, geen vervanging
        ($items | Where-Object Entry -EQ 'Geluid').Source | Should -Be 'Autoruns'
        @($items | Where-Object { -not ($_.PSObject.TypeNames -like '*Spoor.CollectorMetadata') }).Count | Should -Be 7
    }

    It 'ontdubbelt op Key: een gebruiker die Autoruns al correct zag, telt niet nog eens mee' {
        # VanGebruiker (HKU\S-1-5-18\...\Run) zit al in de Autoruns-CSV (zie het testdata-bestand)
        Mock -CommandName Get-ChildItem -ParameterFilter { "$LiteralPath" -eq 'Registry::HKEY_USERS' } -MockWith {
            [PSCustomObject]@{ PSChildName = 'S-1-5-18' }
        }
        Mock -CommandName Test-Path -ParameterFilter { "$LiteralPath" -like 'Registry::*Run' } -MockWith { $true }
        Mock -CommandName Get-Item -ParameterFilter { "$LiteralPath" -like 'Registry::*\Run' } -MockWith {
            $sleutel = [PSCustomObject]@{}
            $sleutel | Add-Member -MemberType ScriptMethod -Name GetValueNames -Value { 'VanGebruiker' }
            $sleutel | Add-Member -MemberType ScriptMethod -Name GetValue -Value { 'C:\Windows\System32\notepad.exe' }
            $sleutel
        }

        $items = Invoke-Autoruns -Programma $script:Tool
        @($items | Where-Object Entry -EQ 'VanGebruiker').Count | Should -Be 1
        ($items | Where-Object Entry -EQ 'VanGebruiker').Source | Should -Be 'Autoruns'
        $items.Count | Should -Be 6
    }

    It 'meldt hoeveel items uit de aanvulling kwamen, als apart item (Spoor.CollectorMetadata)' {
        # Het generieke samenvoegen van zo'n item in de envelop (Metadata) staat al apart getest
        # in Invoke-SpoorCollectorRun.Tests.ps1; hier enkel dat de collector het juiste item
        # uitvoert.
        Mock -CommandName Get-ChildItem -ParameterFilter { "$LiteralPath" -eq 'Registry::HKEY_USERS' } -MockWith {
            [PSCustomObject]@{ PSChildName = 'S-1-5-21-1' }
        }
        Mock -CommandName Test-Path -ParameterFilter { "$LiteralPath" -like 'Registry::*Run' } -MockWith { $true }
        Mock -CommandName Get-Item -ParameterFilter { "$LiteralPath" -like 'Registry::*\Run' } -MockWith {
            $sleutel = [PSCustomObject]@{}
            $sleutel | Add-Member -MemberType ScriptMethod -Name GetValueNames -Value { 'SpoorDemo' }
            $sleutel | Add-Member -MemberType ScriptMethod -Name GetValue -Value { 'C:\Apps\demo.exe' }
            $sleutel
        }

        $items = Invoke-Autoruns -Programma $script:Tool
        $metadata = $items | Where-Object { $_.PSObject.TypeNames -like '*Spoor.CollectorMetadata' }
        $metadata.AanvullingCount | Should -Be 1
    }

    It 'vult ook de Startup-map van een gebruiker aan die Autoruns miste' {
        Mock -CommandName Get-ChildItem -ParameterFilter { "$LiteralPath" -eq 'Registry::HKEY_USERS' } -MockWith { }
        Mock -CommandName Get-ChildItem -ParameterFilter { "$LiteralPath" -like '*\Users' } -MockWith {
            [PSCustomObject]@{ FullName = 'C:\Users\jarno' }
        }
        Mock -CommandName Test-Path -ParameterFilter { "$LiteralPath" -like '*Startup' } -MockWith { $true }
        Mock -CommandName Get-ChildItem -ParameterFilter { "$LiteralPath" -like '*Startup' } -MockWith {
            [PSCustomObject]@{ Name = 'demo.exe'; FullName = 'C:\Users\jarno\...\Startup\demo.exe'; Extension = '.exe' }
        }

        $items = Invoke-Autoruns -Programma $script:Tool
        $nieuw = $items | Where-Object Entry -EQ 'demo.exe'
        $nieuw.Source | Should -Be 'Builtin'
        $nieuw.Category | Should -Be 'Logon'
        $nieuw.ImagePath | Should -Be 'C:\Users\jarno\...\Startup\demo.exe'
    }
}

Describe 'Collector C2 - ingebouwd' {
    AfterAll {
        Remove-Variable -Name SpoorTestApp -Scope Global -ErrorAction SilentlyContinue
    }

    BeforeEach {
        $script:Map = Join-Path -Path $TestDrive -ChildPath 'Mijn Apps'
        New-Item -ItemType Directory -Path $script:Map -Force | Out-Null
        $global:SpoorTestApp = Join-Path -Path $script:Map -ChildPath 'app.exe'
        'programma' | Set-Content -LiteralPath $global:SpoorTestApp

        Mock -CommandName Get-CimInstance -MockWith {
            [PSCustomObject]@{ Name = 'MetQuotes'; DisplayName = 'A'; PathName = "`"$global:SpoorTestApp`" -k groep"; StartMode = 'Auto'; StartName = 'LocalSystem' }
            [PSCustomObject]@{ Name = 'ZonderQuotes'; DisplayName = 'B'; PathName = "$global:SpoorTestApp -k groep"; StartMode = 'Manual'; StartName = 'LocalSystem' }
            [PSCustomObject]@{ Name = 'Weg'; DisplayName = 'C'; PathName = 'C:\Bestaat Niet\weg.exe /s'; StartMode = 'Disabled'; StartName = 'LocalSystem' }
            [PSCustomObject]@{ Name = 'CDPUserSvc_5ab12'; DisplayName = 'D'; PathName = '%SystemRoot%\system32\svchost.exe -k x'; StartMode = 'Auto'; StartName = $null }
        }
        Mock -CommandName Get-ScheduledTask -MockWith {
            [PSCustomObject]@{
                TaskPath = '\Firma\'; TaskName = 'Update'; Author = 'jan'; Description = 'Uitleg'; State = 'Disabled'
                Actions  = @(
                    [PSCustomObject]@{ Execute = $global:SpoorTestApp; Arguments = '/stil' }
                    [PSCustomObject]@{ ClassId = '{ABC}'; Data = 'x' }
                )
            }
        }
        Mock -CommandName Get-AuthenticodeSignature -MockWith { [PSCustomObject]@{ Status = 'NotSigned'; SignerCertificate = $null } }
        Mock -CommandName Get-FileHash -MockWith { [PSCustomObject]@{ Hash = 'F' * 64 } }
        Mock -CommandName Get-ChildItem -ParameterFilter { "$LiteralPath" -eq 'Registry::HKEY_USERS' } -MockWith {
            [PSCustomObject]@{ PSChildName = 'S-1-5-21-1' }
            [PSCustomObject]@{ PSChildName = 'S-1-5-21-1_Classes' }
        }
        Mock -CommandName Get-ChildItem -ParameterFilter { "$LiteralPath" -like '*\Users' } -MockWith { }
        # Standaardmock (zonder filter): Get-FileDetail roept Test-Path ook aan voor een
        # ontbrekend bestand (C:\Bestaat Niet\weg.exe, Fix 7); zonder vangnet gooit Pester 6
        # daar een fout.
        $echteTestPath = Get-Command -Name Test-Path -CommandType Cmdlet
        Mock -CommandName Test-Path -MockWith { & $echteTestPath -LiteralPath $LiteralPath }
        Mock -CommandName Test-Path -ParameterFilter { "$LiteralPath" -like '*Start Menu*' } -MockWith { $false }
        Mock -CommandName Test-Path -ParameterFilter { "$LiteralPath" -like 'Registry::*' } -MockWith {
            $LiteralPath -in @('Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Wow6432Node\Microsoft\Windows\CurrentVersion\Run', 'Registry::HKEY_USERS\S-1-5-21-1\Software\Microsoft\Windows\CurrentVersion\Run')
        }
        # Standaardmock (zonder filter): Get-Item wordt ook op ECHTE bestanden (app.exe, ...)
        # aangeroepen in Get-FileDetail. Zonder dit vangnet laat Pester 6 zo'n niet-gefilterde
        # aanroep niet meer doorvallen naar de echte cmdlet (zoals Pester 5 deed), maar gooit ze
        # een fout: "No mock ... matched the call". Die fout werd stil opgevangen door
        # Get-FileDetail, waardoor Get-FileHash nooit aangeroepen werd. Get-Item zelf (ook
        # module-gekwalificeerd) vanuit de mock aanroepen geeft "call depth overflow"; daarom
        # VOOR het mocken al een CommandInfo van de echte cmdlet vastleggen.
        $echteGetItem = Get-Command -Name Get-Item -CommandType Cmdlet
        Mock -CommandName Get-Item -MockWith { & $echteGetItem -LiteralPath $LiteralPath -Force:([bool](Get-Variable -Name Force -ErrorAction SilentlyContinue -ValueOnly)) }
        Mock -CommandName Get-Item -ParameterFilter { "$LiteralPath" -like 'Registry::*' } -MockWith {
            $sleutel = [PSCustomObject]@{}
            $sleutel | Add-Member -MemberType ScriptMethod -Name GetValueNames -Value { 'Kladblok' }
            $sleutel | Add-Member -MemberType ScriptMethod -Name GetValue -Value { 'notepad.exe' }
            $sleutel
        }
        $script:Items = @(& $script:Collect -Options @{ Mode = 'Builtin' })
    }

    It 'geeft exact dezelfde velden als Autoruns' {
        foreach ($item in $script:Items) { $item.PSObject.Properties.Name -join ',' | Should -Be $script:Velden }
        ($script:Items.Category | Sort-Object -Unique) -join ',' | Should -Be 'Logon,ScheduledTasks,Services'
        $script:Items.Source | Sort-Object -Unique | Should -Be 'Builtin'
    }

    It 'haalt het pad uit een commandoregel, met en zonder aanhalingstekens, ook met spaties' {
        ($script:Items | Where-Object Entry -EQ 'MetQuotes').ImagePath | Should -Be $global:SpoorTestApp
        ($script:Items | Where-Object Entry -EQ 'ZonderQuotes').ImagePath | Should -Be $global:SpoorTestApp
        ($script:Items | Where-Object Entry -EQ 'CDPUserSvc_5ab12').ImagePath | Should -Be "$env:SystemRoot\system32\svchost.exe"
    }

    It 'geeft bij een verdwenen bestand toch het pad, met een fout' {
        $item = $script:Items | Where-Object Entry -EQ 'Weg'
        $item.ImagePath | Should -Be 'C:\Bestaat Niet\weg.exe'
        $item.Error | Should -Not -BeNullOrEmpty
        $item.Enabled | Should -Be $false
    }

    It 'leest Run-sleutels van HKLM (32-bit) en van elke geladen gebruiker, maar niet van _Classes' {
        $logon = @($script:Items | Where-Object Category -EQ 'Logon')
        $logon.Location -join ',' | Should -Be 'HKLM\SOFTWARE\Wow6432Node\Microsoft\Windows\CurrentVersion\Run,HKU\S-1-5-21-1\Software\Microsoft\Windows\CurrentVersion\Run'
        $logon[0].LaunchString | Should -Be 'notepad.exe'
        $logon[0].ImagePath | Should -Be "$env:SystemRoot\System32\notepad.exe"
        $logon[1].Key | Should -Be 'logon|hku\s-1-5-21-1\software\microsoft\windows\currentversion\run|kladblok'
    }

    It 'geeft elke actie van een taak, ook een COM-object' {
        $taken = @($script:Items | Where-Object Category -EQ 'ScheduledTasks')
        $taken.Count | Should -Be 2
        $taken[0].LaunchString | Should -Be "$global:SpoorTestApp /stil"
        $taken[0].ImagePath | Should -Be $global:SpoorTestApp
        $taken[0].Description | Should -Match 'jan'
        $taken[1].LaunchString | Should -Be 'COM {ABC} x'
        # Zelfde sleutel als dezelfde taak via Autoruns
        $taken[0].Key | Should -Be 'scheduledtasks|\firma\|update'
    }

    It 'berekent de hash maar een keer per bestand' {
        # app.exe, svchost.exe en notepad.exe
        Should -Invoke -CommandName Get-FileHash -Times 3 -Exactly
    }

    It 'gaat verder als een bron mislukt, maar meldt wel een fout' {
        Mock -CommandName Get-ScheduledTask -MockWith { throw 'taken stuk' }
        $fouten = @()
        $items = @(& $script:Collect -Options @{ Mode = 'Builtin' } -ErrorAction SilentlyContinue -ErrorVariable fouten)
        $items.Category | Should -Contain 'Services'
        $items.Category | Should -Contain 'Logon'
        "$fouten" | Should -Match 'taken stuk'
    }

    It 'valt met Mode Auto terug op ingebouwd als autorunsc mislukt of ontbreekt' {
        $items = Invoke-Autoruns -Programma (New-NepAutoruns -ExitCode 5) -Mode 'Auto' 3>$null
        $items.Source | Sort-Object -Unique | Should -Be 'Builtin'
        $items = @(& $script:Collect -Options @{ Mode = 'Auto'; ToolPaths = @{} })
        $items.Source | Sort-Object -Unique | Should -Be 'Builtin'
    }
}
