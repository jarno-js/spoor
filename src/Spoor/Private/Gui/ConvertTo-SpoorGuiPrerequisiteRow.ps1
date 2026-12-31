function ConvertTo-SpoorGuiPrerequisiteRow {
    <#
    .SYNOPSIS
        Zet het resultaat van Test-SpoorPrerequisite om naar rijen voor de Status-tab.

    .DESCRIPTION
        Pure weergavefunctie: voegt enkel Color toe (zie ConvertTo-SpoorGuiStatusDisplay) aan
        elk Spoor.PrerequisiteResult-object. Roept Test-SpoorPrerequisite zelf NIET aan: de GUI
        haalt de gegevens op (in de achtergrond-runspace) en geeft ze pas HIER, in de hoofdthread,
        door aan de weergave - zo blijft deze functie zonder WPF te testen.

    .PARAMETER Result
        De PrerequisiteResult-objecten van Test-SpoorPrerequisite.

    .EXAMPLE
        Test-SpoorPrerequisite -ConfigPath $pad | ConvertTo-SpoorGuiPrerequisiteRow
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [PSObject[]]
        $Result
    )

    process {
        foreach ($item in $Result) {
            $weergave = ConvertTo-SpoorGuiStatusDisplay -Status "$($item.Status)"
            [PSCustomObject]@{
                Name   = $item.Name
                Status = $item.Status
                Color  = $weergave.Color
                Detail = $item.Detail
                Fix    = $item.Fix
            }
        }
    }
}
