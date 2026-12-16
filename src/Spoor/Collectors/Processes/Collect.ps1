<#
.SYNOPSIS
    Collector C1: de draaiende processen.

.DESCRIPTION
    Draait op de doel-pc in Windows PowerShell 5.1, standalone, en leest enkel. Geeft één
    object per proces terug. Wat voor één proces niet lukt, blijft leeg en staat in Error;
    de andere processen worden gewoon verder verwerkt.

.PARAMETER Options
    IncludeHashes, IncludeSignatures en IncludeOwner (telkens $true of $false). Wat ontbreekt,
    telt als $false; de standaardwaarden staan in Collector.psd1.

.EXAMPLE
    .\Collect.ps1 -Options @{ IncludeHashes = $true; IncludeSignatures = $true; IncludeOwner = $true }
#>
[CmdletBinding()]
param(
    [hashtable]
    $Options
)

if ($null -eq $Options) {
    $Options = @{}
}
$metHashes = [bool]$Options['IncludeHashes']
$metHandtekeningen = [bool]$Options['IncludeSignatures']
$metEigenaar = [bool]$Options['IncludeOwner']

# Ook binnen deze collector geldt: het meest vluchtige eerst. Eerst de volledige lijst in
# één keer (de momentopname), dan meteen alle eigenaars, want die zijn weg zodra een proces
# stopt. Het trage werk met bestanden (hashes, handtekeningen) komt pas daarna.
$processen = @(Get-CimInstance -ClassName Win32_Process -ErrorAction Stop)

# Alle eigenaars in één aanroep. GetOwner kost ongeveer 0,2 s PER proces: bij 300 processen
# een minuut, waarin al heel wat processen stoppen. Dit duurt samen nog geen 0,1 s.
# -IncludeUserName vereist adminrechten. Lukt het niet, dan blijft $metGebruiker $null en
# vragen we hieronder elke eigenaar apart op met GetOwner, zoals vroeger.
$metGebruiker = $null
if ($metEigenaar) {
    try {
        $gevonden = @{}
        foreach ($item in (Get-Process -IncludeUserName -ErrorAction Stop)) {
            $gevonden[[int]$item.Id] = $item
        }
        $metGebruiker = $gevonden
    } catch {
        Write-Verbose "Get-Process -IncludeUserName is niet gelukt, GetOwner wordt gebruikt: $($_.Exception.Message)"
    }
}

$opId = @{}
$eigenaars = @{}
$eigenaarFouten = @{}
foreach ($proces in $processen) {
    $id = [int]$proces.ProcessId
    $opId[$id] = $proces

    $viaGetOwner = $metEigenaar
    if ($null -ne $metGebruiker) {
        $viaGetOwner = $false
        $kandidaat = $metGebruiker[$id]
        $startTijd = $null
        if ($null -ne $kandidaat) {
            try {
                $startTijd = $kandidaat.StartTime
            } catch {
                # Bij enkele systeemprocessen (Idle) mag Windows de starttijd niet geven
                Write-Verbose "Geen starttijd voor proces ${id}: $($_.Exception.Message)"
            }
        }

        # Tussen de twee momentopnames kan een proces gestopt zijn en zijn id aan een ander
        # proces gegeven zijn. Dezelfde id met een andere starttijd is dus een ANDER proces,
        # en zijn gebruiker mag hier niet komen. De marge van 10 ms vangt afronding op.
        $isAnderProces = $false
        if ($null -ne $startTijd -and $null -ne $proces.CreationDate) {
            $isAnderProces = [math]::Abs(($startTijd - $proces.CreationDate).TotalMilliseconds) -gt 10
        }

        if ($null -eq $kandidaat -or $isAnderProces) {
            $eigenaarFouten[$id] = 'Eigenaar: het proces is intussen gestopt'
        } elseif ($kandidaat.UserName) {
            $eigenaars[$id] = $kandidaat.UserName
        } else {
            # Van beveiligde processen (lsass, antivirus) geeft Get-Process geen gebruiker en
            # GetOwner vaak wel. Het zijn er maar een twintigtal, dus dat blijft snel.
            $viaGetOwner = $true
        }
    }

    if ($viaGetOwner) {
        try {
            $antwoord = Invoke-CimMethod -InputObject $proces -MethodName GetOwner -ErrorAction Stop
            # Een andere ReturnValue dan 0 is mogelijk bij beveiligde processen: geen fout, gewoon leeg
            if ($antwoord.ReturnValue -eq 0 -and $antwoord.User) {
                $eigenaars[$id] = '{0}\{1}' -f $antwoord.Domain, $antwoord.User
            }
        } catch {
            # Meestal is het proces intussen gestopt
            $eigenaarFouten[$id] = "Eigenaar: $($_.Exception.Message)"
        }
    }
}

# WAAROM een cache? Tientallen processen delen hetzelfde programma (svchost.exe, een browser
# met veel tabbladen). Het bestand telkens opnieuw volledig inlezen om te hashen zou veel
# trager zijn en geeft toch hetzelfde resultaat. Per uniek pad dus één keer; ook een fout
# wordt onthouden. (Sleutels in een PowerShell-hashtable zijn niet hoofdlettergevoelig, net
# zoals paden in Windows.)
$bestandsCache = @{}

foreach ($proces in $processen) {
    $fouten = @()
    $id = [int]$proces.ProcessId
    $ouderId = [int]$proces.ParentProcessId

    $gestart = $null
    if ($null -ne $proces.CreationDate) {
        $gestart = $proces.CreationDate.ToUniversalTime().ToString('o')
    }

    # Windows hergebruikt proces-id's. Is de "ouder" later gestart dan het kind, dan is de
    # echte ouder al gestopt en heeft een ander proces zijn nummer gekregen. Die naam tonen
    # zou een onderzoeker op een verkeerd spoor zetten.
    $ouderNaam = $null
    if ($ouderId -ne $id -and $opId.ContainsKey($ouderId)) {
        $ouder = $opId[$ouderId]
        if ($null -eq $ouder.CreationDate -or $null -eq $proces.CreationDate -or $ouder.CreationDate -le $proces.CreationDate) {
            $ouderNaam = $ouder.Name
        }
    }

    if ($eigenaarFouten.ContainsKey($id)) {
        $fouten += $eigenaarFouten[$id]
    }

    $bestand = $null
    $pad = $proces.ExecutablePath
    # Geen pad (System, Idle, beveiligde processen) is normaal: de velden blijven leeg, zonder fout
    if ($pad -and ($metHashes -or $metHandtekeningen)) {
        if (-not $bestandsCache.ContainsKey($pad)) {
            $gegevens = @{ Sha256 = $null; Status = $null; Ondertekenaar = $null; Fouten = @() }
            if ($metHashes) {
                try {
                    $gegevens.Sha256 = (Get-FileHash -LiteralPath $pad -Algorithm SHA256 -ErrorAction Stop).Hash
                } catch {
                    $gegevens.Fouten += "Hash: $($_.Exception.Message)"
                }
            }
            if ($metHandtekeningen) {
                try {
                    $handtekening = Get-AuthenticodeSignature -LiteralPath $pad -ErrorAction Stop
                    # Als tekst: een enum zou via JSON een nietszeggend getal worden
                    $gegevens.Status = "$($handtekening.Status)"
                    if ($null -ne $handtekening.SignerCertificate) {
                        $gegevens.Ondertekenaar = $handtekening.SignerCertificate.Subject
                    }
                } catch {
                    $gegevens.Fouten += "Handtekening: $($_.Exception.Message)"
                }
            }
            $bestandsCache[$pad] = $gegevens
        }
        $bestand = $bestandsCache[$pad]
        $fouten += $bestand.Fouten
    }

    $sha256 = $null
    $status = $null
    $ondertekenaar = $null
    if ($null -ne $bestand) {
        $sha256 = $bestand.Sha256
        $status = $bestand.Status
        $ondertekenaar = $bestand.Ondertekenaar
    }

    $foutTekst = $null
    if ($fouten.Count -gt 0) {
        $foutTekst = $fouten -join '; '
    }

    [PSCustomObject]@{
        ProcessId       = $id
        ParentProcessId = $ouderId
        ParentName      = $ouderNaam
        Name            = $proces.Name
        ExecutablePath  = $pad
        CommandLine     = $proces.CommandLine
        CreationDate    = $gestart
        SessionId       = [int]$proces.SessionId
        Owner           = $eigenaars[$id]
        Sha256          = $sha256
        SignatureStatus = $status
        Signer          = $ondertekenaar
        Error           = $foutTekst
    }
}
