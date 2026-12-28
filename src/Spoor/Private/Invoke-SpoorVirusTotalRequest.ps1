function Invoke-SpoorVirusTotalRequest {
    <#
    .SYNOPSIS
        Vraagt het VirusTotal-rapport van ÉÉN hash op, zonder cache of snelheidslimiet.

    .DESCRIPTION
        Enkel de HASH gaat naar VirusTotal, NOOIT het bestand zelf: deze functie krijgt al een
        hash binnen en berekent of upload zelf nooit een bestand. Dat is bewust: een geüpload
        bestand wordt bij VirusTotal zichtbaar voor andere gebruikers van de dienst (een
        privacyrisico voor alles wat niet overduidelijk malware is), en het bewijs van een
        onderzoek mag de beheer-pc sowieso niet verlaten.

        HTTP 404 betekent dat VirusTotal de hash niet kent (Status 'Onbekend'), geen fout. Bij
        HTTP 429 (de snelheidslimiet van VirusTotal zelf, bv. als dezelfde sleutel elders ook
        gebruikt wordt) wordt één keer opnieuw geprobeerd na een korte pauze. Elke andere fout
        (geen internet, timeout, ongeldige sleutel, ...) geeft Status 'Fout': dat mag de rest
        van de controle nooit laten crashen.

    .PARAMETER Sha256
        De SHA-256-hash (64 hex-tekens) van het te controleren bestand.

    .PARAMETER ApiKey
        De VirusTotal-API-sleutel (zie Get-SpoorVirusTotalApiKey). Wordt hier enkel gebruikt,
        nooit gelogd.

    .PARAMETER TimeoutSeconds
        Hoogstens zolang wachten op een antwoord.

    .PARAMETER SleepCommand
        Scriptblok dat het aantal seconden wachten krijgt, gebruikt bij een HTTP 429. Standaard
        Start-Sleep; tests geven hier een scriptblok dat niet echt wacht.

    .EXAMPLE
        Invoke-SpoorVirusTotalRequest -Sha256 $hash -ApiKey $sleutel -TimeoutSeconds 20
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidatePattern('^[0-9A-Fa-f]{64}$')]
        [string]
        $Sha256,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $ApiKey,

        [Parameter()]
        [ValidateRange(1, 600)]
        [int]
        $TimeoutSeconds = 20,

        [Parameter()]
        [scriptblock]
        $SleepCommand = { param($Seconden) Start-Sleep -Seconds $Seconden }
    )

    $leegRapport = [PSCustomObject]@{
        Sha256 = $Sha256; Status = 'Fout'; Malicious = $null; Suspicious = $null; Harmless = $null
        Undetected = $null; MeaningfulName = $null; FirstSeen = $null; ErrorMessage = $null
    }

    $uri = "https://www.virustotal.com/api/v3/files/$Sha256"
    $header = @{ 'x-apikey' = $ApiKey }

    for ($poging = 1; $poging -le 2; $poging++) {
        try {
            $antwoord = Invoke-RestMethod -Uri $uri -Headers $header -Method Get -TimeoutSec $TimeoutSeconds -ErrorAction Stop
            $attributen = $antwoord.data.attributes
            $statistieken = $attributen.last_analysis_stats
            $eersteKeerGezien = $null
            if ($attributen.first_submission_date) {
                $eersteKeerGezien = [System.DateTimeOffset]::FromUnixTimeSeconds([int64]$attributen.first_submission_date).UtcDateTime.ToString('o')
            }
            $rapport = $leegRapport.PSObject.Copy()
            $rapport.Status = 'Gevonden'
            $rapport.Malicious = [int]$statistieken.malicious
            $rapport.Suspicious = [int]$statistieken.suspicious
            $rapport.Harmless = [int]$statistieken.harmless
            $rapport.Undetected = [int]$statistieken.undetected
            $rapport.MeaningfulName = $attributen.meaningful_name
            $rapport.FirstSeen = $eersteKeerGezien
            return $rapport
        } catch {
            $statusCode = $null
            if ($_.Exception.PSObject.Properties['Response'] -and $_.Exception.Response) {
                try { $statusCode = [int]$_.Exception.Response.StatusCode } catch { $statusCode = $null }
            }

            if ($statusCode -eq 404) {
                $rapport = $leegRapport.PSObject.Copy()
                $rapport.Status = 'Onbekend'
                return $rapport
            }

            if ($statusCode -eq 429 -and $poging -eq 1) {
                & $SleepCommand 15
                continue
            }

            # BELANGRIJK: enkel $_.Exception.Message gebruiken, nooit $header/$ApiKey zelf
            # samenstellen in deze boodschap. Invoke-RestMethod neemt de sleutel sowieso nooit op
            # in zijn foutmelding (die bevat de URI en eventueel de antwoordinhoud, geen headers).
            $rapport = $leegRapport.PSObject.Copy()
            $rapport.Status = 'Fout'
            $rapport.ErrorMessage = $_.Exception.Message
            return $rapport
        }
    }
}
