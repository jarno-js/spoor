function Compare-SpoorItem {
    <#
    .SYNOPSIS
        Vergelijkt twee lijsten met items en geeft de verschillen terug.

    .DESCRIPTION
        Weet niets over collectors of baselines: enkel welke eigenschap de sleutel is en welke
        eigenschappen een wijziging betekenen.

        Een sleutel mag meermaals voorkomen (bv. de 32- en de 64-bitversie van dezelfde DLL).
        Daarom vallen eerst de items weg die in beide lijsten identiek zijn, en wordt pas de
        rest per sleutel aan elkaar gekoppeld. Een gewone opzoektabel zou enkel het laatste item
        per sleutel onthouden, en een aanvaller zou een tweede item ernaast kunnen verstoppen.

    .PARAMETER ReferenceItem
        De items van de baseline.

    .PARAMETER DifferenceItem
        De items van nu.

    .PARAMETER KeyProperty
        De eigenschap die een item benoemt.

    .PARAMETER CompareProperty
        De eigenschappen die een wijziging betekenen.

    .EXAMPLE
        Compare-SpoorItem -ReferenceItem $toen -DifferenceItem $nu -KeyProperty 'Key' -CompareProperty 'Sha256'

        Geeft objecten terug met ChangeType, Key, Changes, Before en After.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]
        $ReferenceItem,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]
        $DifferenceItem,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $KeyProperty,

        [Parameter()]
        [AllowEmptyCollection()]
        [string[]]
        $CompareProperty = @()
    )

    # Maakt elke waarde vergelijkbaar als tekst. De volgorde van een lijst telt niet mee.
    $alsTekst = {
        param($Item, $Naam)
        $eigenschap = $Item.PSObject.Properties[$Naam]
        if ($null -eq $eigenschap -or $null -eq $eigenschap.Value) {
            return ''
        }
        $delen = foreach ($waarde in @($eigenschap.Value)) {
            if ($waarde -is [datetime]) { $waarde.ToUniversalTime().ToString('o') } else { "$waarde" }
        }
        return (@($delen | Sort-Object) -join ', ')
    }

    $perSleutel = [ordered]@{}
    foreach ($kant in @(@{ Naam = 'Toen'; Items = $ReferenceItem }, @{ Naam = 'Nu'; Items = $DifferenceItem })) {
        foreach ($item in $kant.Items) {
            $sleutel = & $alsTekst $item $KeyProperty
            if (-not $perSleutel.Contains($sleutel)) {
                $perSleutel[$sleutel] = @{
                    Toen = [System.Collections.Generic.List[object]]::new()
                    Nu   = [System.Collections.Generic.List[object]]::new()
                }
            }
            $waarden = @(foreach ($naam in $CompareProperty) { & $alsTekst $item $naam })
            $perSleutel[$sleutel][$kant.Naam].Add(@{ Item = $item; Waarden = $waarden; Afdruk = ConvertTo-Json -InputObject $waarden -Compress })
        }
    }

    foreach ($sleutel in $perSleutel.Keys) {
        $toen = $perSleutel[$sleutel].Toen
        $nu = $perSleutel[$sleutel].Nu

        foreach ($oud in $toen.ToArray()) {
            $gelijk = $nu | Where-Object { $_.Afdruk -ceq $oud.Afdruk } | Select-Object -First 1
            if ($null -ne $gelijk) {
                $toen.Remove($oud) | Out-Null
                $nu.Remove($gelijk) | Out-Null
            }
        }

        for ($i = 0; $i -lt [math]::Max($toen.Count, $nu.Count); $i++) {
            $verschil = [PSCustomObject]@{ ChangeType = 'Gewijzigd'; Key = $sleutel; Changes = @(); Before = $null; After = $null }
            if ($i -lt $toen.Count) { $verschil.Before = $toen[$i].Item }
            if ($i -lt $nu.Count) { $verschil.After = $nu[$i].Item }

            if ($null -eq $verschil.Before) {
                $verschil.ChangeType = 'Nieuw'
            } elseif ($null -eq $verschil.After) {
                $verschil.ChangeType = 'Verdwenen'
            } else {
                $verschil.Changes = @(
                    for ($j = 0; $j -lt $CompareProperty.Count; $j++) {
                        if ($toen[$i].Waarden[$j] -cne $nu[$i].Waarden[$j]) {
                            [PSCustomObject]@{ Property = $CompareProperty[$j]; Before = $toen[$i].Waarden[$j]; After = $nu[$i].Waarden[$j] }
                        }
                    }
                )
            }
            $verschil
        }
    }
}
