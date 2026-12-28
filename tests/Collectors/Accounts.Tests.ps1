BeforeAll {
    $script:Collect = Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Collectors\Accounts\Collect.ps1'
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
                return [PSCustomObject]@{ Path = 'WinNT://WORKGROUP/PC-01/jan'; SchemaClassName = 'User'; Properties = @{ objectSid = [PSCustomObject]@{ Value = $bytes } } }
            }
            [PSCustomObject]@{ Path = 'WinNT://S-1-5-21-9-9-9-1234'; SchemaClassName = 'User'; Properties = @{ objectSid = [PSCustomObject]@{ Value = $null } } }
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
