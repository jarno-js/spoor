class SpoorNepDirectoryEntry {
    <#
        Een [PSCustomObject]@{ Path = ...; Properties = @{...} } volstaat NIET om New-Object
        System.DirectoryServices.DirectoryEntry na te bootsen: PSCustomObject-eigenschappen zijn
        ETS-NoteProperty's, en .psbase.Path/.psbase.Properties (wat Get-MemberViaAdsi sinds de
        .psbase-fix gebruikt) kijkt daar NET VOORBIJ, naar de ECHTE .NET-eigenschappen van het
        onderliggende object. Een PowerShell-klasse heeft wel ECHTE .NET-eigenschappen, dus
        .psbase werkt hier net zoals op een echte DirectoryEntry.
    #>
    [string]$Path
    [string]$SchemaClassName
    [hashtable]$Properties
}

BeforeAll {
    $script:Collect = Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Collectors\Accounts\Collect.ps1'

    function New-SpoorNepAdsiLid {
        <#
        .SYNOPSIS
            Bootst één ADSI-lid na dat de ECHTE PowerShell-adapterfout van DirectoryEntry.Properties
            vertoont (verweesde SID, zie BUG uit de VM-eindtest), zonder een echt account te
            verwijderen.

        .DESCRIPTION
            Een gewone [PSCustomObject]@{ Properties = @{...} } (zoals de oudere test hieronder,
            "valt terug op ADSI...") kan deze bug NOOIT laten zien: PSCustomObject-eigenschappen
            zijn altijd gewone ETS-NoteProperty's, dus .Properties werkt daar altijd probleemloos,
            ongeacht of de productiecode .psbase gebruikt of niet. Deze functie zet EERST een
            ECHTE .NET-eigenschap 'Properties' op een PowerShell-klasse (bereikbaar via .psbase,
            precies zoals Get-MemberViaAdsi dat nu gebruikt), en VERVOLGENS een ETS ScriptProperty
            MET DEZELFDE NAAM overheen die een PropertyNotFoundException gooit zodra iets er
            RECHTSTREEKS (zonder .psbase) naar vraagt - exact de adapterfout die een echte
            verweesde ADSI-entry onder Set-StrictMode geeft. Zo bewijst een test die hiermee werkt
            ECHT dat enkel de .psbase-aanpak werkt, niet een toevallig-werkende placeholder.
        #>
        param([string]$Path, [string]$SchemaClassName, [hashtable]$ObjectSid)

        $lid = [SpoorNepDirectoryEntry]::new()
        $lid.Path = $Path
        $lid.SchemaClassName = $SchemaClassName
        $lid.Properties = $ObjectSid
        $lid | Add-Member -MemberType ScriptProperty -Name Properties -Force -Value {
            throw [System.Management.Automation.PropertyNotFoundException]::new("The property 'Properties' cannot be found on this object. Verify that the property exists.")
        }
        return $lid
    }
}

Describe 'Collector C3 - Accounts' {
    BeforeEach {
        Mock -CommandName Get-LocalUser -MockWith {
            [PSCustomObject]@{
                Name = 'jan'; SID = 'S-1-5-21-1-1001'; Enabled = $true; Description = ''; PrincipalSource = 'Local'
                LastLogon = [datetime]::new(2026, 12, 16, 10, 0, 0, [System.DateTimeKind]::Utc); PasswordLastSet = [datetime]::new(2026, 1, 2, 3, 4, 5, [System.DateTimeKind]::Utc)
                PasswordExpires = $null; PasswordRequired = $true; UserMayChangePassword = $true
            }
            [PSCustomObject]@{
                Name = 'Gast'; SID = 'S-1-5-21-1-501'; Enabled = $false; Description = 'Gast'; PrincipalSource = 'Local'
                LastLogon = $null; PasswordLastSet = $null; PasswordExpires = $null; PasswordRequired = $false; UserMayChangePassword = $false
            }
        }
        # Een Nederlandstalige naam: de collector mag enkel op de SID vertrouwen
        Mock -CommandName Get-LocalGroup -MockWith {
            [PSCustomObject]@{ Name = 'Gebruikers'; SID = 'S-1-5-32-545' }
            [PSCustomObject]@{ Name = 'Beheerders'; SID = 'S-1-5-32-544' }
        }
        Mock -CommandName Get-LocalGroupMember -RemoveParameterType 'SID' -MockWith {
            [PSCustomObject]@{ Name = 'PC-01\jan'; SID = 'S-1-5-21-1-1001'; ObjectClass = 'User'; PrincipalSource = 'Local' }
        }
        # Standaardmock (zonder filter): de ADSI-terugvalweg in Get-MemberViaAdsi roept
        # New-Object ook aan voor System.Security.Principal.SecurityIdentifier (ongefilterd
        # hieronder). Zonder dit vangnet gooit Pester 6 daar een fout op in plaats van, zoals
        # Pester 5, door te vallen naar de echte cmdlet. New-Object zelf aanroepen vanuit de
        # mock (ook module-gekwalificeerd, bv. Microsoft.PowerShell.Utility\New-Object) geeft
        # hier "call depth overflow": de opzoeking van New-Object's dynamische parameters
        # belandt blijkbaar terug bij de mock. Daarom VOOR het mocken al een CommandInfo van
        # de echte cmdlet vastleggen en die rechtstreeks aanroepen.
        $echteNewObject = Get-Command -Name New-Object -CommandType Cmdlet
        Mock -CommandName New-Object -MockWith { & $echteNewObject -TypeName $TypeName -ArgumentList $ArgumentList }
    }

    It 'geeft accounts met groepen, en herkent een admin aan de SID van de groep' {
        $accounts = @(& $script:Collect -Options @{} | Where-Object RecordType -EQ 'Account')
        $accounts.Count | Should -Be 2
        $accounts[0].IsAdmin | Should -Be $true
        $accounts[0].Groups -join ',' | Should -Be 'Beheerders,Gebruikers'
        $accounts[0].LastLogon | Should -Be '2026-12-16T10:00:00.0000000Z'
        $accounts[0].PasswordExpires | Should -BeNullOrEmpty
        $accounts[0].Key | Should -Be 'account|s-1-5-21-1-1001'
        $accounts[1].IsAdmin | Should -Be $false
        ($accounts[1] | ConvertTo-Json -Compress) | Should -Match '"Groups":\[\]'
    }

    It 'geeft een object per groepslid' {
        $leden = @(& $script:Collect -Options @{} | Where-Object RecordType -EQ 'GroupMember')
        $leden.Count | Should -Be 2
        $leden[1].GroupName | Should -Be 'Beheerders'
        $leden[1].MemberName | Should -Be 'PC-01\jan'
        $leden[1].Key | Should -Be 'groupmember|s-1-5-32-544|s-1-5-21-1-1001'
    }

    It 'valt terug op ADSI als Get-LocalGroupMember faalt, en toont dan ook een verweesde SID' {
        Mock -CommandName Get-LocalGroupMember -RemoveParameterType 'SID' -MockWith { throw 'Failed to compare two elements in the array' }
        Mock -CommandName New-Object -ParameterFilter { $TypeName -eq 'System.DirectoryServices.DirectoryEntry' } -MockWith {
            if ("$ArgumentList" -like 'WinNT://*,group') {
                $groep = [PSCustomObject]@{}
                $groep | Add-Member -MemberType ScriptMethod -Name Invoke -Value { 'lid-jan', 'lid-wees' }
                return $groep
            }
            if ("$ArgumentList" -eq 'lid-jan') {
                $sid = [System.Security.Principal.SecurityIdentifier]::new('S-1-5-21-1-2-3-1001')
                $bytes = [byte[]]::new($sid.BinaryLength)
                $sid.GetBinaryForm($bytes, 0)
                return [SpoorNepDirectoryEntry]@{ Path = 'WinNT://WORKGROUP/PC-01/jan'; SchemaClassName = 'User'; Properties = @{ objectSid = [PSCustomObject]@{ Value = $bytes } } }
            }
            [SpoorNepDirectoryEntry]@{ Path = 'WinNT://S-1-5-21-9-9-9-1234'; SchemaClassName = 'User'; Properties = @{ objectSid = [PSCustomObject]@{ Value = $null } } }
        }
        $leden = @(& $script:Collect -Options @{} | Where-Object { $_.RecordType -eq 'GroupMember' -and $_.GroupName -eq 'Beheerders' })
        $leden.Count | Should -Be 2
        $leden[0].MemberName | Should -Be 'PC-01\jan'
        $leden[0].MemberSid | Should -Be 'S-1-5-21-1-2-3-1001'
        $leden[1].MemberName | Should -Be 'S-1-5-21-9-9-9-1234'
        $leden[1].MemberSid | Should -Be 'S-1-5-21-9-9-9-1234'
    }

    It 'meldt een fout als ook ADSI faalt, maar geeft de accounts toch terug' {
        Mock -CommandName Get-LocalGroupMember -RemoveParameterType 'SID' -MockWith { throw 'stuk' }
        Mock -CommandName New-Object -ParameterFilter { $TypeName -eq 'System.DirectoryServices.DirectoryEntry' } -MockWith { throw 'ook stuk' }
        $fouten = @()
        $items = @(& $script:Collect -Options @{} -ErrorAction SilentlyContinue -ErrorVariable fouten)
        $items.Count | Should -Be 2
        "$fouten" | Should -Match 'ook stuk'
    }
}

Describe 'Collector C3 - Accounts: de ECHTE DirectoryEntry-adapterfout van een verweesde SID' {
    BeforeEach {
        Mock -CommandName Get-LocalGroup -MockWith { [PSCustomObject]@{ Name = 'Beheerders'; SID = 'S-1-5-32-544' } }
        Mock -CommandName Get-LocalUser -MockWith {
            [PSCustomObject]@{
                Name = 'jan'; SID = 'S-1-5-21-1-1001'; Enabled = $true; Description = ''; PrincipalSource = 'Local'
                LastLogon = $null; PasswordLastSet = $null; PasswordExpires = $null; PasswordRequired = $true; UserMayChangePassword = $true
            }
        }
        Mock -CommandName Get-LocalGroupMember -RemoveParameterType 'SID' -MockWith { throw 'Failed to compare two elements in the array' }
    }

    It 'laat GEEN leden verloren gaan als de verweesde SID de ECHTE DirectoryEntry-adapterfout geeft onder Set-StrictMode' {
        # New-SpoorNepAdsiLid (zie BeforeAll) bootst de ECHTE adapterfout na: '.Properties'
        # RECHTSTREEKS gooit een PropertyNotFoundException (zoals een echte verweesde ADSI-
        # entry onder Set-StrictMode), '.psbase.Properties' leest wel degelijk de echte waarde.
        # Dit is GEEN hashtable-mock: 'jan' hieronder is bewust resolveerbaar (zoals de ECHTE
        # bug ook meldde: enkel de andere leden van de groep faalden, niet de hele collector),
        # 'wees' is de verweesde SID die de adapterfout veroorzaakt.
        Mock -CommandName New-Object -MockWith {
            if ($TypeName -eq 'System.DirectoryServices.DirectoryEntry' -and "$ArgumentList" -like 'WinNT://*,group') {
                $groep = [PSCustomObject]@{}
                $groep | Add-Member -MemberType ScriptMethod -Name Invoke -Value { 'lid-jan', 'lid-wees' }
                return $groep
            }
            if ($TypeName -eq 'System.DirectoryServices.DirectoryEntry' -and "$ArgumentList" -eq 'lid-jan') {
                $sid = [System.Security.Principal.SecurityIdentifier]::new('S-1-5-21-1-1001')
                $bytes = [byte[]]::new($sid.BinaryLength)
                $sid.GetBinaryForm($bytes, 0)
                return New-SpoorNepAdsiLid -Path 'WinNT://WORKGROUP/PC-01/jan' -SchemaClassName 'User' -ObjectSid @{ objectSid = [PSCustomObject]@{ Value = $bytes } }
            }
            if ($TypeName -eq 'System.DirectoryServices.DirectoryEntry' -and "$ArgumentList" -eq 'lid-wees') {
                # Een echte lege PropertyValueCollection geeft .Value = $null terug zonder zelf
                # te gooien (dat is een gewone .NET-eigenschap die op Count=0 reageert, geen
                # StrictMode-kwestie); vandaar dit (en niet een lege hashtable, waarop .Value
                # onder Set-StrictMode wél een PropertyNotFoundException zou geven).
                return New-SpoorNepAdsiLid -Path 'WinNT://S-1-5-21-9-9-9-1234' -SchemaClassName 'User' -ObjectSid @{ objectSid = [PSCustomObject]@{ Value = $null } }
            }
            $echteNewObject = Get-Command -Name New-Object -CommandType Cmdlet
            & $echteNewObject -TypeName $TypeName -ArgumentList $ArgumentList
        }

        Set-StrictMode -Version Latest
        # GEEN -ErrorAction Stop: dat zou de niet-stoppende Write-Error van Collect.ps1 zelf
        # (zie Get-MemberViaAdsi's aanroeper) omzetten in een stoppende fout en zo een ANDERE,
        # geen-ErrorAction-afhankelijke bug maskeren/simuleren. Collect.ps1's EIGEN try/catch
        # rond Get-MemberViaAdsi vangt de fout hieronder dus zelf op, net als in productie
        # (Invoke-SpoorCollectorRun roept dit altijd met -ErrorAction Continue aan).
        $leden = @(& $script:Collect -Options @{} | Where-Object RecordType -EQ 'GroupMember')

        # BEIDE leden, ook de verweesde SID: '@(Get-MemberViaAdsi ...)' mag door de crash op het
        # TWEEDE lid niet ook het EERSTE (al succesvol verwerkte) lid 'jan' verliezen - een
        # PowerShell-arrayconstructie geeft bij een fout halverwege NIETS terug, ook niet wat er
        # al wél verzameld was (zie de WHY in Get-MemberViaAdsi).
        $leden.Count | Should -Be 2
        $leden[0].MemberName | Should -Be 'PC-01\jan'
        $leden[0].MemberSid | Should -Be 'S-1-5-21-1-1001'
        $leden[1].MemberSid | Should -Be 'S-1-5-21-9-9-9-1234'
    }
}
