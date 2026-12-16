function Test-SpoorWorkgroupSecret {
    <#
    .SYNOPSIS
        Controleert of de credential van een doel-pc in de kluis staat.

    .DESCRIPTION
        Vraagt enkel de naam van het secret op (Get-SecretInfo), niet de inhoud: om te weten
        of een pc geregistreerd is, moet het wachtwoord niet in het geheugen komen. Bestaat
        de kluis zelf nog niet, dan is er ook geen enkele pc geregistreerd en is het antwoord $false.

    .PARAMETER VaultName
        De naam van de kluis.

    .PARAMETER ComputerName
        De naam van de doel-pc.

    .EXAMPLE
        Test-SpoorWorkgroupSecret -VaultName 'Spoor' -ComputerName 'PC-01'

        Geeft $true terug als het secret 'Spoor-PC-01' in de kluis 'Spoor' staat.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $VaultName,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $ComputerName
    )

    if ($null -eq (Get-SecretVault -Name $VaultName -ErrorAction SilentlyContinue)) {
        return $false
    }

    $info = Get-SecretInfo -Name "Spoor-$ComputerName" -Vault $VaultName -ErrorAction Stop
    return ($null -ne $info)
}
