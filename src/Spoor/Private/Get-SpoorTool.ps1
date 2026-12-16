function Get-SpoorTool {
    <#
    .SYNOPSIS
        Zoekt een externe tool in de map met tools en controleert ze.

    .DESCRIPTION
        Geeft altijd een object terug. Is IsUsable $false, dan staat in Message waarom.

    .PARAMETER Name
        De bestandsnaam, bv. 'autorunsc64.exe'.

    .PARAMETER Path
        De map met tools (Tools.Path uit de configuratie). Mag leeg zijn: dan is er geen enkele
        tool beschikbaar.

    .EXAMPLE
        Get-SpoorTool -Name 'autorunsc64.exe' -Path $config.Tools.Path

        Geeft o.a. Path, Sha256 en Version terug.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $Name,

        [Parameter()]
        [string]
        $Path
    )

    $resultaat = [PSCustomObject]@{
        Name     = $Name
        Path     = $null
        Sha256   = $null
        Version  = $null
        IsUsable = $false
        Message  = "De tool $Name ontbreekt. Download ze met Install-SpoorTool."
    }
    if (-not $Path) {
        return $resultaat
    }

    $bestand = Join-Path -Path $Path -ChildPath $Name
    if (Test-Path -LiteralPath $bestand -PathType Leaf) {
        if (Test-SpoorMicrosoftSignature -Path $bestand) {
            $resultaat.Path = $bestand
            $resultaat.Sha256 = (Get-FileHash -LiteralPath $bestand -Algorithm SHA256 -ErrorAction Stop).Hash
            $resultaat.Version = (Get-Item -LiteralPath $bestand).VersionInfo.FileVersion
            $resultaat.IsUsable = $true
            $resultaat.Message = ''
        } else {
            $resultaat.Message = "De tool $Name heeft geen geldige handtekening van Microsoft en wordt NIET uitgevoerd. Verwijder '$bestand' en download ze opnieuw met Install-SpoorTool."
        }
    }
    return $resultaat
}
