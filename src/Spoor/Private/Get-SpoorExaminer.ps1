function Get-SpoorExaminer {
    <#
    .SYNOPSIS
        Geeft de naam van wie Spoor nu uitvoert, als domein\gebruiker.

    .DESCRIPTION
        Komt uit het Windows-token en niet uit $env:USERNAME: een omgevingsvariabele kan
        iedereen in zijn eigen sessie aanpassen, en deze naam komt in de bewijsketen.

    .EXAMPLE
        Get-SpoorExaminer

        Geeft bv. 'BEHEER-PC\jan' terug.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()

    return [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
}
