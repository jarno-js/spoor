function Import-SpoorConfigFile {
    <#
    .SYNOPSIS
        Leest een Spoor-configuratiebestand (.psd1) in als hashtable.

    .DESCRIPTION
        Leest een .psd1-bestand in met Import-PowerShellDataFile. Dat cmdlet parseert
        enkel data-literalen en voert GEEN code uit, in tegenstelling tot Invoke-Expression
        of dot-sourcen. Een configuratiebestand mag nooit code kunnen uitvoeren: een
        kwaadwillige of per ongeluk foutieve config zou anders willekeurige PowerShell
        kunnen laten draaien op de beheer-pc.

    .PARAMETER Path
        Het volledige of relatieve pad naar het .psd1-configuratiebestand.

    .EXAMPLE
        Import-SpoorConfigFile -Path '.\config\Spoor.config.psd1'

        Leest de configuratie in en geeft de hashtable terug.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $Path
    )

    if (-not (Test-Path -Path $Path -PathType Leaf)) {
        throw "Spoor: het configuratiebestand '$Path' bestaat niet."
    }

    try {
        # NOOIT Invoke-Expression of dot-sourcen gebruiken op een configbestand:
        # Import-PowerShellDataFile staat enkel data-literalen toe, geen uit te voeren code.
        return Import-PowerShellDataFile -Path $Path -ErrorAction Stop
    } catch {
        throw "Spoor: het configuratiebestand '$Path' kon niet gelezen worden. Controleer de syntax (.psd1-formaat). Foutmelding: $($_.Exception.Message)"
    }
}
