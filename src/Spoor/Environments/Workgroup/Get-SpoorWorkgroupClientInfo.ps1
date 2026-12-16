function Get-SpoorWorkgroupClientInfo {
    <#
    .SYNOPSIS
        Leest en controleert client-info.json van een doel-pc.

    .DESCRIPTION
        Leest het bestand dat Initialize-SpoorClient.ps1 op de USB-stick achterliet en geeft
        een object terug met de gegevens en de lijst van mislukte stappen (FailedSteps).

        Mislukte stappen geven hier geen fout: de aanroeper slaat zo'n pc over. De andere
        verplichte velden worden dan ook niet meer gecontroleerd, want bij een mislukte
        onboarding is het normaal dat bv. de thumbprint leeg is.

    .PARAMETER Path
        Pad naar client-info.json.

    .PARAMETER ComputerName
        De verwachte computernaam (de naam van de registratiemap).

    .EXAMPLE
        Get-SpoorWorkgroupClientInfo -Path 'E:\SpoorClient\Registrations\PC-01\client-info.json' -ComputerName 'PC-01'

        Geeft de gecontroleerde gegevens van PC-01 terug.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $Path,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $ComputerName
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "client-info.json ontbreekt in de registratiemap. Voer Initialize-SpoorClient.ps1 uit op $ComputerName."
    }

    try {
        $info = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
    } catch {
        throw "client-info.json kon niet gelezen worden: $($_.Exception.Message)"
    }

    # Via een hashtable werken: met StrictMode geeft het opvragen van een ontbrekende
    # eigenschap een technische fout in plaats van een duidelijke melding.
    $velden = @{}
    if ($info -is [PSCustomObject]) {
        foreach ($eigenschap in $info.PSObject.Properties) {
            $velden[$eigenschap.Name] = $eigenschap.Value
        }
    }

    if (@($velden['Steps'] | Where-Object { $null -ne $_ }).Count -eq 0) {
        throw 'client-info.json is onvolledig. Ontbrekende velden: Steps.'
    }

    $mislukteStappen = @(
        foreach ($stap in $velden['Steps']) {
            $naam = "$($stap.PSObject.Properties['Naam'].Value)"
            $status = "$($stap.PSObject.Properties['Status'].Value)"
            if ($status -ne 'OK') {
                "$naam ($status)"
            }
        }
    )

    if ($mislukteStappen.Count -eq 0) {
        $verplicht = @('ComputerName', 'IPAddresses', 'WindowsEdition', 'CertificateThumbprint', 'CertificateNotAfter', 'Port')
        $ontbrekend = @($verplicht | Where-Object { [string]::IsNullOrWhiteSpace("$($velden[$_])") })
        if ($ontbrekend.Count -gt 0) {
            throw "client-info.json is onvolledig. Ontbrekende velden: $($ontbrekend -join ', ')."
        }
        if ($velden['ComputerName'] -ne $ComputerName) {
            throw "client-info.json is van '$($velden['ComputerName'])', maar staat in de map van '$ComputerName'."
        }
        foreach ($adres in $velden['IPAddresses']) {
            if (-not (Test-SpoorIPv4Address -Address "$adres")) {
                throw "client-info.json bevat een ongeldig IPv4-adres: '$adres'."
            }
        }
        $poort = $velden['Port'] -as [int]
        if ($null -eq $poort -or $poort -lt 1 -or $poort -gt 65535) {
            throw "client-info.json bevat een ongeldige poort: '$($velden['Port'])'."
        }
    }

    return [PSCustomObject]@{
        ComputerName  = $ComputerName
        IPv4Addresses = @($velden['IPAddresses'])
        Edition       = $velden['WindowsEdition']
        Thumbprint    = $velden['CertificateThumbprint']
        Port          = $velden['Port'] -as [int]
        FailedSteps   = $mislukteStappen
    }
}
