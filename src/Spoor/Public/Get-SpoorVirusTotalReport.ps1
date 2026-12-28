function Get-SpoorVirusTotalReport {
    <#
    .SYNOPSIS
        Vraagt het VirusTotal-rapport van een bestand of hash op (deel 10).

    .DESCRIPTION
        Voor handmatig gebruik door de onderzoeker, bv. om snel na te gaan of VirusTotal een
        verdacht bestand kent. Gebruikt dezelfde cache, snelheidslimiet en daglimiet als de
        automatische verrijking tijdens Invoke-SpoorAnalysis (zie Request-SpoorVirusTotalReport).

        Enkel de HASH gaat naar VirusTotal, NOOIT het bestand zelf: met -Path wordt de hash
        lokaal berekend (Get-FileHash), er wordt niets geüpload. Een geüpload bestand wordt bij
        VirusTotal zichtbaar voor andere gebruikers van de dienst, en het bewijs van een
        onderzoek mag de beheer-pc sowieso niet verlaten.

    .PARAMETER Sha256
        Een of meerdere SHA-256-hashes (64 hex-tekens).

    .PARAMETER Path
        Een of meerdere bestanden. De hash wordt lokaal berekend; het bestand zelf wordt nooit
        naar VirusTotal gestuurd.

    .PARAMETER ConfigPath
        Optioneel pad naar het configuratiebestand. Zie Get-SpoorConfig voor de zoekvolgorde.

    .EXAMPLE
        Get-SpoorVirusTotalReport -Sha256 '275a021bbfb6489e54d471899f7db9d1663fc695ec2fe2a2c4538aabf651fd0f'

        Vraagt het rapport van de (onschuldige) EICAR-testhash op.

    .EXAMPLE
        Get-SpoorVirusTotalReport -Path 'C:\Verdacht\updater.exe'

        Berekent de hash van dit bestand en vraagt enkel die hash op bij VirusTotal.
    #>
    [CmdletBinding(DefaultParameterSetName = 'BySha256')]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory, ParameterSetName = 'BySha256', ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [ValidatePattern('^[0-9A-Fa-f]{64}$')]
        [string[]]
        $Sha256,

        [Parameter(Mandatory, ParameterSetName = 'ByPath', ValueFromPipelineByPropertyName)]
        [ValidateNotNullOrEmpty()]
        [string[]]
        $Path,

        [Parameter()]
        [string]
        $ConfigPath
    )

    begin {
        $InformationPreference = 'Continue'
        $config = Get-SpoorConfig -Path $ConfigPath
        $alleHashes = [System.Collections.Generic.List[string]]::new()
    }

    process {
        if ($PSCmdlet.ParameterSetName -eq 'ByPath') {
            foreach ($bestand in $Path) {
                $volledigPad = (Resolve-Path -LiteralPath $bestand -ErrorAction Stop).Path
                $alleHashes.Add((Get-FileHash -LiteralPath $volledigPad -Algorithm SHA256 -ErrorAction Stop).Hash)
            }
        } else {
            foreach ($hash in $Sha256) {
                $alleHashes.Add($hash)
            }
        }
    }

    end {
        if ($alleHashes.Count -eq 0) {
            return
        }
        $resultaten = @(Request-SpoorVirusTotalReport -Sha256 $alleHashes.ToArray() -Config $config)
        foreach ($resultaat in $resultaten) {
            $resultaat.PSObject.TypeNames.Insert(0, 'Spoor.VirusTotalReport')
            $resultaat
        }
    }
}
