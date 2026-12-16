function Test-SpoorAdministrator {
    <#
    .SYNOPSIS
        Controleert of deze PowerShell-sessie als administrator draait.

    .DESCRIPTION
        Aparte hulpfunctie, zodat functies die adminrechten nodig hebben dat VOORAF met een
        duidelijke fout kunnen melden (in plaats van halverwege te falen), en zodat die
        controle in de tests gemockt kan worden.

    .EXAMPLE
        Test-SpoorAdministrator

        Geeft $true terug in een PowerShell-venster dat als administrator gestart is.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param()

    $identiteit = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [System.Security.Principal.WindowsPrincipal]::new($identiteit)
    return $principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)
}
