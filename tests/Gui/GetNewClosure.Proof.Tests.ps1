<#
    Bewijst het mechanisme waarop de hele "geen .GetNewClosure() bij een private-functie-aanroep"
    regel in Private/Gui/*.ps1 steunt (zie de WAAROM-uitleg in Gui.Log.ps1/Gui.BackgroundAction.ps1):
    .GetNewClosure() bindt een scriptblock aan een NIEUWE, GEÏSOLEERDE dynamische module die de
    HUIDIGE VARIABELEN kopieert, maar GEEN functiedefinities van de module waarin het scriptblock
    oorspronkelijk stond - ook niet als het scriptblock meteen, SYNCHROON aangeroepen wordt (dit is
    dus geen kwestie van "later aangeroepen worden door een WPF-gebeurtenis").

    Geen Spoor-module nodig: dit is zuiver PowerShell-taalgedrag, in een volledig losse, eigen
    testmodule.
#>

Describe 'GetNewClosure() en private modulefuncties' {
    It 'vangt de variabele ($x) wel' {
        # Apart van de volgende test: een terminerende fout verderop in hetzelfde scriptblock (de
        # aanroep van Priv) zou een toewijzing aan een variabele helemaal laten mislukken (geen
        # gedeeltelijk resultaat), dus dit bewijst de variabele-kant op zijn eigen, foutloze
        # scriptblock.
        $m = New-Module -Name 'SpoorGetNewClosureProef' -ScriptBlock {
            function Pub {
                $x = 1
                & ({ "x=$x" }.GetNewClosure())
            }
            Export-ModuleMember -Function Pub
        }
        try {
            Import-Module $m -Force
            Pub | Should -Be 'x=1'
        } finally {
            Remove-Module -Name 'SpoorGetNewClosureProef' -Force -ErrorAction SilentlyContinue
        }
    }

    It 'vangt de functie (Priv) van de module NIET' {
        $m = New-Module -Name 'SpoorGetNewClosureProef' -ScriptBlock {
            function Priv { 'priv ok' }
            function Pub {
                & ({ Priv }.GetNewClosure())
            }
            Export-ModuleMember -Function Pub
        }
        try {
            Import-Module $m -Force
            # De aanroep van Priv faalt - exact de fout die op de laptop bij elke Tick verscheen
            # voor Write-SpoorGuiLog/Set-SpoorGuiBusy, voordat Start-SpoorGuiAction's Tick-handler
            # van .GetNewClosure() afstapte.
            { Pub } | Should -Throw -ExpectedMessage "*'Priv' is not recognized*"
        } finally {
            Remove-Module -Name 'SpoorGetNewClosureProef' -Force -ErrorAction SilentlyContinue
        }
    }

    It 'werkt wel: hetzelfde scriptblock ZONDER .GetNewClosure(), toestand via een parameter in plaats van een gesloten variabele' {
        # Dit is het patroon dat Private/Gui/*.ps1 nu overal gebruikt: toestand op het object zelf
        # ($timer.Tag, een returnwaarde, ...) in plaats van een gesloten lokale variabele, zodat het
        # scriptblock een gewone, aan de module gebonden scriptblock kan blijven.
        $m = New-Module -Name 'SpoorGetNewClosureProef2' -ScriptBlock {
            function Priv { param($Waarde) "priv ok: $Waarde" }
            function Pub {
                $toestand = [PSCustomObject]@{ X = 1 }
                & { param($Toestand) Priv -Waarde $Toestand.X } $toestand
            }
            Export-ModuleMember -Function Pub
        }
        try {
            Import-Module $m -Force
            Pub | Should -Be 'priv ok: 1'
        } finally {
            Remove-Module -Name 'SpoorGetNewClosureProef2' -Force -ErrorAction SilentlyContinue
        }
    }
}
