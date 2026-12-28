function Invoke-SpoorRule {
    <#
    .SYNOPSIS
        Voert één regel uit en controleert de signalen die hij teruggeeft.

    .DESCRIPTION
        Gooit een fout als de regel crasht of een onvolledig signaal teruggeeft. De aanroeper
        vangt die op, zodat de andere regels doorgaan.

    .PARAMETER Rule
        De regel, van Get-SpoorRule.

    .PARAMETER Context
        De gegevens voor de regel, zie Rules/README.md.

    .EXAMPLE
        Invoke-SpoorRule -Rule $regel -Context $context

        Geeft de signalen terug.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [PSCustomObject]
        $Rule,

        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [hashtable]
        $Context
    )

    # Ook een niet-stoppende fout stopt de regel: een half oordeel ziet er anders volledig uit
    foreach ($signaal in @(& $Rule.ScriptBlock -Context $Context -ErrorAction Stop)) {
        foreach ($veld in @('RuleId', 'SubjectType', 'SubjectKey', 'Title', 'Detail', 'Evidence', 'MitreAttack', 'Timestamp')) {
            if ($null -eq $signaal -or $null -eq $signaal.PSObject.Properties[$veld]) {
                throw "een signaal heeft geen veld '$veld'"
            }
        }
        if ($signaal.RuleId -ne $Rule.Id) {
            # Het aantal verschillende regels bepaalt wat Kritiek is, dus dit moet kloppen
            throw "een signaal heeft RuleId '$($signaal.RuleId)' in plaats van '$($Rule.Id)'"
        }
        if ($signaal.SubjectType -notin @('File', 'Account', 'Autostart', 'Process', 'Log') -or -not $signaal.SubjectKey) {
            throw "een signaal heeft een ongeldig onderwerp ('$($signaal.SubjectType)', '$($signaal.SubjectKey)')"
        }
        if ($null -eq $signaal.PSObject.Properties['Weight'] -or $null -eq $signaal.Weight) {
            $signaal | Add-Member -MemberType NoteProperty -Name 'Weight' -Value $Rule.DefaultWeight -Force
        }
        $signaal
    }
}
