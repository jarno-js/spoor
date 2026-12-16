function Remove-SpoorRemoteTool {
    <#
    .SYNOPSIS
        Verwijdert de tijdelijke map met tools weer van de doel-pc.

    .DESCRIPTION
        Gooit nooit een fout: deze functie draait in een finally-blok, en een fout daar zou de
        verzamelde gegevens verloren laten gaan. Lukt het opruimen niet, dan volgt een
        waarschuwing met het pad, zodat iemand het met de hand kan doen.

    .PARAMETER Session
        De PSSession naar de doel-pc.

    .PARAMETER Path
        De map die Send-SpoorTool teruggaf.

    .PARAMETER ComputerName
        De naam van de pc, voor het logbestand.

    .EXAMPLE
        Remove-SpoorRemoteTool -Session $sessie -Path $map -ComputerName 'PC-01'

        Verwijdert de map.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Ruimt enkel op wat Spoor zelf net gemaakt heeft. Met -WhatIf zou dat net op de doel-pc blijven staan.')]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [System.Management.Automation.Runspaces.PSSession]
        $Session,

        [Parameter(Mandatory)]
        # Een recursieve verwijdering op andermans pc: enkel een map met ONZE naam aanvaarden
        [ValidatePattern('[\\/]Spoor-[0-9A-Za-z-]+$')]
        [string]
        $Path,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $ComputerName
    )

    # Draait op de doel-pc
    $opruimen = {
        param($Map)
        if (Test-Path -LiteralPath $Map) {
            Remove-Item -LiteralPath $Map -Recurse -Force -ErrorAction Stop
        }
    }
    try {
        Invoke-Command -Session $Session -ScriptBlock $opruimen -ArgumentList $Path -ErrorAction Stop
        Write-SpoorLog -Message "Tijdelijke map '$Path' verwijderd van $ComputerName." -Level Info -ComputerName $ComputerName -Component 'Tools'
    } catch {
        Write-SpoorLog -Message "De tijdelijke map '$Path' op $ComputerName kon niet verwijderd worden. Verwijder ze met de hand. Reden: $($_.Exception.Message)" -Level Warning -ComputerName $ComputerName -Component 'Tools'
    }
}
