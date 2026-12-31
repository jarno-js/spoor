function ConvertTo-SpoorGuiConnectionRow {
    <#
    .SYNOPSIS
        Zet het resultaat van Test-SpoorConnection om naar rijen voor de Status-tab.

    .DESCRIPTION
        Pure weergavefunctie: voegt enkel Color toe (zie ConvertTo-SpoorGuiStatusDisplay) aan
        elk Spoor.ConnectionResult-object. Roept Test-SpoorConnection zelf NIET aan (dat gebeurt
        in de achtergrond-runspace); deze functie werkt enkel op de reeds opgehaalde resultaten.

    .PARAMETER Result
        De ConnectionResult-objecten van Test-SpoorConnection.

    .EXAMPLE
        Test-SpoorConnection -ConfigPath $pad -ComputerName 'PC-01' | ConvertTo-SpoorGuiConnectionRow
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
                ComputerName = $item.ComputerName
                Status       = $item.Status
                Color        = $weergave.Color
                PortOpen     = $item.PortOpen
                SessionOk    = $item.SessionOk
                IsAdmin      = $item.IsAdmin
                Message      = $item.Message
            }
        }
    }
}
