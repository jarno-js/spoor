function Get-SpoorSignalItem {
    <#
    .SYNOPSIS
        Zoekt de verzamelde items op waar een signaal naar verwijst.

    .DESCRIPTION
        Evidence bevat een CollectorId en een of meer velden om het item te herkennen (Key of
        ProcessId). De verschillende namen voor een pad worden hier gelijkgemaakt, zodat de
        allowlist niet hoeft te weten van welke collector een item komt.

    .PARAMETER Signal
        Het signaal van een regel.

    .PARAMETER Data
        Hashtable: CollectorId -> lijst met items.

    .EXAMPLE
        Get-SpoorSignalItem -Signal $signaal -Data $dataPerCollector

        Geeft objecten terug met Path, SignatureStatus, Signer en Sha256.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [PSCustomObject]
        $Signal,

        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $Data
    )

    $lees = {
        param($Object, [string[]]$Namen)
        foreach ($naam in $Namen) {
            if ($null -ne $Object.PSObject.Properties[$naam] -and $Object.$naam) {
                return $Object.$naam
            }
        }
    }

    foreach ($verwijzing in $Signal.Evidence) {
        $velden = @($verwijzing.PSObject.Properties | Where-Object { $_.Name -ne 'CollectorId' })
        if ($velden.Count -eq 0 -or -not $Data.ContainsKey($verwijzing.CollectorId)) {
            continue
        }
        foreach ($item in $Data[$verwijzing.CollectorId]) {
            $gelijk = $true
            foreach ($veld in $velden) {
                if ("$(& $lees $item $veld.Name)" -ne "$($veld.Value)") {
                    $gelijk = $false
                    break
                }
            }
            $pad = "$(& $lees $item 'ImagePath', 'ExecutablePath')" -replace '^\\\\\?\\', ''
            # Een Key is niet altijd uniek: een item over een ander bestand hoort hier niet bij
            if ($gelijk -and ($Signal.SubjectType -ne 'File' -or $pad -eq $Signal.SubjectKey)) {
                [PSCustomObject]@{
                    Path            = $pad
                    SignatureStatus = & $lees $item 'SignatureStatus'
                    Signer          = & $lees $item 'Signer'
                    Sha256          = & $lees $item 'Sha256'
                }
            }
        }
    }
}
