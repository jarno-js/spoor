function Set-SpoorGuiManagementAddress {
    <#
    .SYNOPSIS
        Wijzigt ENKEL ManagementHost.IPAddress in het configuratiebestand, met een back-up.

    .DESCRIPTION
        Herschrijft de configuratie NIET volledig (dat zou alle commentaar en opmaak van de
        rest van het .psd1-bestand verliezen - precies wat hier vermeden moet worden): leest
        het bestand met de PowerShell-parser (AST), zoekt de EXACTE tekstpositie van de waarde
        van ManagementHost.IPAddress, en vervangt enkel die ene substring in de ORIGINELE tekst.
        Al het andere (commentaar, volgorde, insprong, lege regels) blijft dus letterlijk
        ongewijzigd.

        Maakt EERST een back-up (<pad>.bak-<tijdstempel>): een configuratiebestand is de enige
        bron van waarheid voor de rest van Spoor, en een fout tijdens het wegschrijven mag nooit
        de vorige, werkende versie laten verdwijnen.

        Schrijft terug met DEZELFDE codering (met of zonder BOM) als het origineel: dit wijzigt
        enkel de inhoud, niet hoe het bestand verder bewaard wordt.

    .PARAMETER ConfigPath
        Pad naar het .psd1-configuratiebestand.

    .PARAMETER IPAddress
        Het nieuwe IPv4-adres voor ManagementHost.IPAddress.

    .EXAMPLE
        Set-SpoorGuiManagementAddress -ConfigPath '.\config\Spoor.config.psd1' -IPAddress '192.168.56.1'
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $ConfigPath,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $IPAddress
    )

    if (-not (Test-SpoorIPv4Address -Address $IPAddress)) {
        throw "Spoor: '$IPAddress' is geen geldig IPv4-adres."
    }
    if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
        throw "Spoor: configuratiebestand '$ConfigPath' bestaat niet."
    }

    $tokens = $null
    $parseFouten = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($ConfigPath, [ref]$tokens, [ref]$parseFouten)
    if ($parseFouten.Count -gt 0) {
        throw "Spoor: '$ConfigPath' kon niet gelezen worden: $($parseFouten[0].Message)"
    }

    $topHashtable = $ast.Find({ param($Node) $Node -is [System.Management.Automation.Language.HashtableAst] }, $false)
    if ($null -eq $topHashtable) {
        throw "Spoor: '$ConfigPath' bevat geen hashtable op het hoogste niveau."
    }

    $managementPaar = @($topHashtable.KeyValuePairs | Where-Object { $_.Item1.Extent.Text.Trim("'", '"') -eq 'ManagementHost' })[0]
    if ($null -eq $managementPaar) {
        throw "Spoor: '$ConfigPath' bevat geen ManagementHost-sleutel."
    }
    $managementHashtable = $managementPaar.Item2.Find({ param($Node) $Node -is [System.Management.Automation.Language.HashtableAst] }, $false)
    if ($null -eq $managementHashtable) {
        throw "Spoor: ManagementHost in '$ConfigPath' is geen hashtable."
    }

    $ipPaar = @($managementHashtable.KeyValuePairs | Where-Object { $_.Item1.Extent.Text.Trim("'", '"') -eq 'IPAddress' })[0]
    if ($null -eq $ipPaar) {
        throw "Spoor: ManagementHost.IPAddress ontbreekt in '$ConfigPath'."
    }

    if (-not $PSCmdlet.ShouldProcess($ConfigPath, "ManagementHost.IPAddress wijzigen naar $IPAddress")) {
        return $null
    }

    # Codering van het ORIGINEEL bepalen (met of zonder BOM): dit wijzigt enkel de inhoud, niet
    # hoe het bestand verder bewaard staat.
    $oorspronkelijkeBytes = [System.IO.File]::ReadAllBytes($ConfigPath)
    $heeftBom = $oorspronkelijkeBytes.Length -ge 3 -and $oorspronkelijkeBytes[0] -eq 0xEF -and $oorspronkelijkeBytes[1] -eq 0xBB -and $oorspronkelijkeBytes[2] -eq 0xBF
    $origineleTekst = Get-Content -LiteralPath $ConfigPath -Raw

    $backupPad = "$ConfigPath.bak-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    Copy-Item -LiteralPath $ConfigPath -Destination $backupPad -Force

    $waardeExtent = $ipPaar.Item2.Extent
    $nieuweTekst = $origineleTekst.Substring(0, $waardeExtent.StartOffset) + "'$IPAddress'" + $origineleTekst.Substring($waardeExtent.EndOffset)

    [System.IO.File]::WriteAllText($ConfigPath, $nieuweTekst, [System.Text.UTF8Encoding]::new($heeftBom))

    return [PSCustomObject]@{
        ConfigPath = $ConfigPath
        BackupPath = $backupPad
        IPAddress  = $IPAddress
    }
}
