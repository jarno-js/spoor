function ConvertTo-SpoorGuiStatusDisplay {
    <#
    .SYNOPSIS
        Zet een statuswoord van Spoor om naar een kleur en een label voor de GUI.

    .DESCRIPTION
        Spoor gebruikt op verschillende plaatsen dezelfde, beperkte verzameling Nederlandse
        statuswoorden (Test-SpoorPrerequisite, Invoke-SpoorCollectorRun, Invoke-SpoorContainment,
        analyse-ernst, Test-SpoorEvidencePackage, ...). Deze functie kent ÉÉN consistente kleur
        per status toe, zodat de GUI overal (Status-tab, Verzamelen-tab, Bevindingen-tab, ...)
        hetzelfde "groen = goed, oranje = let op, rood = fout, grijs = neutraal"-patroon volgt
        in plaats van dat elke tab zijn eigen kleurkeuzes zou maken.

        Een onbekend statuswoord krijgt bewust de neutrale grijze kleur in plaats van een fout:
        de GUI mag nooit crashen op een status die de module ooit nog bijkrijgt.

    .PARAMETER Status
        Het statuswoord, bv. 'OK', 'Waarschuwing', 'Fout', 'Kritiek'.

    .EXAMPLE
        ConvertTo-SpoorGuiStatusDisplay -Status 'Fout'

        Geeft een object terug met Label 'Fout' en de rode kleur.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]
        $Status
    )

    # Kleuren met voldoende contrast op een witte achtergrond (zie Vormgeving, deel 13): niet de
    # felste tinten, zodat tekst erop (of ernaast, als label) goed leesbaar blijft.
    $groen = '#2E7D32'
    $oranje = '#B26A00'
    $rood = '#C62828'
    $grijs = '#616161'

    # Eén tabel in plaats van een lange if/elseif-ketting: makkelijker te zien welke
    # statuswoorden er precies bestaan, en in welke kleurgroep elk hoort.
    $kleurPerStatus = @{
        'OK'            = $groen
        'Klaar'         = $groen
        'Geïsoleerd'    = $groen
        'Ingeschakeld'  = $groen
        'INTACT'        = $groen

        'Waarschuwing'  = $oranje
        'Onvolledig'    = $oranje
        'Bezig'         = $oranje
        'Teruggedraaid' = $oranje
        'Uitgeschakeld' = $oranje

        'Fout'          = $rood
        'Kritiek'       = $rood
        'GEWIJZIGD'     = $rood

        'Overgeslagen'  = $grijs
        'Wachten'       = $grijs
        'Info'          = $grijs
        'Onbekend'      = $grijs
    }

    $kleur = $kleurPerStatus[$Status]
    if (-not $kleur) {
        $kleur = $grijs
    }

    return [PSCustomObject]@{
        Status = $Status
        Label  = $Status
        Color  = $kleur
    }
}
