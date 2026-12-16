<#
.SYNOPSIS
    Collector C3: lokale accounts en lidmaatschappen van lokale groepen.

.DESCRIPTION
    Draait op de doel-pc in Windows PowerShell 5.1, standalone, en leest enkel. Geeft twee
    soorten objecten terug, te onderscheiden met RecordType: 'Account' en 'GroupMember'.

.PARAMETER Options
    Deze collector heeft geen opties.

.EXAMPLE
    .\Collect.ps1 -Options @{}
#>
[CmdletBinding()]
param(
    [hashtable]
    $Options
)

if ($null -ne $Options -and $Options.Count -gt 0) {
    Write-Verbose 'De collector Accounts heeft geen opties.'
}

# Datums in UTC en ISO 8601; een account dat nooit aangemeld was, heeft er geen
function ConvertTo-IsoDate {
    param($Datum)
    if ($null -eq $Datum) {
        return $null
    }
    return ([datetime]$Datum).ToUniversalTime().ToString('o')
}

# Leest de leden via ADSI, de oudere interface onder Get-LocalGroupMember
function Get-MemberViaAdsi {
    param([string]$GroupName)

    $groep = New-Object -TypeName System.DirectoryServices.DirectoryEntry -ArgumentList "WinNT://$env:COMPUTERNAME/$GroupName,group"
    foreach ($ruwLid in $groep.Invoke('Members')) {
        $lid = New-Object -TypeName System.DirectoryServices.DirectoryEntry -ArgumentList $ruwLid
        # WinNT://WERKGROEP/PC/jan -> PC\jan; een verweesde SID is gewoon WinNT://S-1-5-21-...
        $delen = @(($lid.Path -replace '^WinNT://', '') -split '/' | Select-Object -Last 2)
        $sid = $null
        $ruweSid = $lid.Properties['objectSid'].Value
        if ($null -ne $ruweSid) {
            $sid = (New-Object -TypeName System.Security.Principal.SecurityIdentifier -ArgumentList $ruweSid, 0).Value
        } elseif ($delen[-1] -like 'S-1-*') {
            $sid = $delen[-1]
        }
        @{ Name = $delen -join '\'; Sid = $sid; Class = $lid.SchemaClassName; Source = $null }
    }
}

# Zoeken op SID en nooit op naam: 'Administrators' heet in een andere taal bv. 'Administratoren'
$adminSid = 'S-1-5-32-544'
$groepenVan = @{}
$isAdmin = @{}
$leden = @()

foreach ($groep in (Get-LocalGroup -ErrorAction Stop)) {
    $groepSid = "$($groep.SID)"
    $gevonden = @()
    try {
        # Get-LocalGroupMember is een bekend probleemgeval: staat er een SID in de groep die niet
        # meer naar een naam te vertalen is (een verwijderd account, of een Microsoft- of
        # Entra-account op Windows Home), dan geeft het voor de HELE groep enkel een fout.
        $gevonden = @(
            foreach ($lid in (Get-LocalGroupMember -SID $groepSid -ErrorAction Stop)) {
                @{ Name = $lid.Name; Sid = "$($lid.SID)"; Class = "$($lid.ObjectClass)"; Source = "$($lid.PrincipalSource)" }
            }
        )
    } catch {
        try {
            # ADSI geeft zo'n lid gewoon terug met zijn SID. Net dat kan een interessant spoor zijn.
            $gevonden = @(Get-MemberViaAdsi -GroupName $groep.Name)
        } catch {
            # Status 'Fout': een lege groep tonen terwijl we ze niet konden lezen, zou misleiden
            Write-Error -Message "De leden van de groep '$($groep.Name)' konden niet gelezen worden: $($_.Exception.Message)"
        }
    }

    foreach ($lid in $gevonden) {
        if ($lid.Sid) {
            $groepenVan[$lid.Sid] = @($groepenVan[$lid.Sid]) + $groep.Name
            if ($groepSid -eq $adminSid) {
                $isAdmin[$lid.Sid] = $true
            }
        }
        $leden += [PSCustomObject]@{
            RecordType      = 'GroupMember'
            GroupName       = $groep.Name
            GroupSid        = $groepSid
            MemberName      = $lid.Name
            MemberSid       = $lid.Sid
            MemberClass     = $lid.Class
            PrincipalSource = $lid.Source
            Key             = "groupmember|$groepSid|$($lid.Sid)".ToLowerInvariant()
            Error           = $null
        }
    }
}

foreach ($account in (Get-LocalUser -ErrorAction Stop)) {
    $sid = "$($account.SID)"
    [PSCustomObject]@{
        RecordType            = 'Account'
        Name                  = $account.Name
        Sid                   = $sid
        Enabled               = [bool]$account.Enabled
        Description           = $account.Description
        LastLogon             = ConvertTo-IsoDate -Datum $account.LastLogon
        PasswordLastSet       = ConvertTo-IsoDate -Datum $account.PasswordLastSet
        PasswordExpires       = ConvertTo-IsoDate -Datum $account.PasswordExpires
        PasswordRequired      = [bool]$account.PasswordRequired
        UserMayChangePassword = [bool]$account.UserMayChangePassword
        PrincipalSource       = "$($account.PrincipalSource)"
        IsAdmin               = $isAdmin.ContainsKey($sid)
        Groups                = @($groepenVan[$sid] | Where-Object { $_ } | Sort-Object)
        Key                   = "account|$sid".ToLowerInvariant()
        Error                 = $null
    }
}
$leden
