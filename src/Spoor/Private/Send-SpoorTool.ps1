function Send-SpoorTool {
    <#
    .SYNOPSIS
        Kopieert tools naar een tijdelijke map op de doel-pc.

    .DESCRIPTION
        Een bestand naar de doel-pc kopiëren is een (kleine) WIJZIGING aan het bewijs: het
        overschrijft vrije schijfruimte, waar nog resten van verwijderde bestanden kunnen staan,
        en laat sporen na in het bestandssysteem. Dat is een bewuste afweging: de tool ziet
        tientallen plaatsen die ingebouwde commando's niet tonen. Daarom beperken we de schade
        en maken we ze verklaarbaar: één eigen map in TEMP, met de hash van elke tool in het
        logbestand en het bewijs, en Remove-SpoorRemoteTool ruimt ze daarna weer op.

    .PARAMETER Session
        De PSSession naar de doel-pc.

    .PARAMETER Tool
        De tools, van Get-SpoorTool.

    .PARAMETER RunId
        De id van deze run. Komt in de mapnaam, zodat te zien is bij welke run ze hoorde.

    .PARAMETER ComputerName
        De naam van de pc, voor het logbestand.

    .EXAMPLE
        $map = Send-SpoorTool -Session $sessie -Tool $tools -RunId $runId -ComputerName 'PC-01'

        Geeft het pad van de tijdelijke map op de doel-pc terug.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [System.Management.Automation.Runspaces.PSSession]
        $Session,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [PSCustomObject[]]
        $Tool,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $RunId,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $ComputerName
    )

    # Draait op de doel-pc. Zonder -Force: bestaat de map al, dan is ze niet van ons en stoppen we.
    $mapMaken = {
        param($Naam)
        $pad = Join-Path -Path $env:TEMP -ChildPath $Naam
        New-Item -ItemType Directory -Path $pad -ErrorAction Stop | Out-Null
        $pad
    }
    $map = Invoke-Command -Session $Session -ScriptBlock $mapMaken -ArgumentList "Spoor-$RunId" -ErrorAction Stop

    try {
        foreach ($item in $Tool) {
            Copy-Item -LiteralPath $item.Path -Destination $map -ToSession $Session -ErrorAction Stop
            Write-SpoorLog -Message "$($item.Name) $($item.Version) tijdelijk gekopieerd naar '$map' op $ComputerName (SHA-256: $($item.Sha256))." -Level Info -ComputerName $ComputerName -Component 'Tools'
        }
    } catch {
        Remove-SpoorRemoteTool -Session $Session -Path $map -ComputerName $ComputerName
        throw
    }
    return $map
}
