BeforeAll {
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\src\Spoor\Spoor.psm1') -Force

    function Invoke-SpoorSort {
        param([string[]]$Address, [object[]]$LocalInterface)
        InModuleScope -ModuleName Spoor -Parameters @{ A = $Address; L = $LocalInterface } {
            param($A, $L)
            if ($null -eq $L) {
                Group-SpoorAddressByLocalSubnet -Address $A
            } else {
                Group-SpoorAddressByLocalSubnet -Address $A -LocalInterface $L
            }
        }
    }
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Group-SpoorAddressByLocalSubnet' {
    It 'zet een adres in hetzelfde /24-subnet als een lokale interface vooraan' {
        $lokaal = @([PSCustomObject]@{ IPAddress = '192.168.56.10'; PrefixLength = 24 })
        $resultaat = Invoke-SpoorSort -Address @('10.0.2.15', '192.168.56.21') -LocalInterface $lokaal
        $resultaat | Should -Be @('192.168.56.21', '10.0.2.15')
    }

    It 'laat de oorspronkelijke volgorde ongemoeid als geen enkel adres lokaal is' {
        $lokaal = @([PSCustomObject]@{ IPAddress = '192.168.56.10'; PrefixLength = 24 })
        $resultaat = Invoke-SpoorSort -Address @('10.0.2.15', '172.16.0.5') -LocalInterface $lokaal
        $resultaat | Should -Be @('10.0.2.15', '172.16.0.5')
    }

    It 'laat de oorspronkelijke volgorde ongemoeid als ALLE adressen lokaal zijn' {
        $lokaal = @([PSCustomObject]@{ IPAddress = '192.168.56.10'; PrefixLength = 24 })
        $resultaat = Invoke-SpoorSort -Address @('192.168.56.21', '192.168.56.5') -LocalInterface $lokaal
        $resultaat | Should -Be @('192.168.56.21', '192.168.56.5')
    }

    It 'bewaart de onderlinge volgorde BINNEN elke groep (geen gewone alfabetische/numerieke sort)' {
        $lokaal = @([PSCustomObject]@{ IPAddress = '192.168.56.10'; PrefixLength = 24 })
        $resultaat = Invoke-SpoorSort -Address @('172.16.0.9', '192.168.56.21', '10.0.2.15', '192.168.56.5') -LocalInterface $lokaal
        $resultaat | Should -Be @('192.168.56.21', '192.168.56.5', '172.16.0.9', '10.0.2.15')
    }

    It 'gebruikt de ECHTE prefixlengte van de interface, niet een vaste aanname zoals /24' {
        # 192.168.56.21 zit NIET in 192.168.56.0/28 (dat loopt tot .15), maar wel nog altijd
        # in hetzelfde /24 als een vaste /24-aanname het fout zou hebben gegeven. Een te
        # SMALLE aanname (/28 i.p.v. de juiste bredere waarde) zou dit adres dus verkeerd als
        # "niet lokaal" bestempelen als de functie zelf /24 zou aannemen in plaats van de
        # opgegeven PrefixLength te gebruiken.
        $lokaal = @([PSCustomObject]@{ IPAddress = '192.168.56.10'; PrefixLength = 28 })
        $resultaat = Invoke-SpoorSort -Address @('10.0.2.15', '192.168.56.21') -LocalInterface $lokaal
        $resultaat | Should -Be @('10.0.2.15', '192.168.56.21')
    }

    It 'houdt rekening met MEERDERE lokale interfaces' {
        $lokaal = @(
            [PSCustomObject]@{ IPAddress = '10.0.2.5'; PrefixLength = 24 }
            [PSCustomObject]@{ IPAddress = '192.168.56.10'; PrefixLength = 24 }
        )
        $resultaat = Invoke-SpoorSort -Address @('172.16.0.9', '192.168.56.21') -LocalInterface $lokaal
        $resultaat | Should -Be @('192.168.56.21', '172.16.0.9')
    }

    It 'geeft gewoon de oorspronkelijke lijst terug zonder enige lokale interface' {
        $resultaat = Invoke-SpoorSort -Address @('10.0.2.15', '192.168.56.21') -LocalInterface @()
        $resultaat | Should -Be @('10.0.2.15', '192.168.56.21')
    }

    It 'roept zelf Get-NetIPAddress aan als -LocalInterface niet opgegeven is' {
        Mock -ModuleName Spoor -CommandName Get-NetIPAddress -MockWith {
            [PSCustomObject]@{ IPAddress = '192.168.56.10'; PrefixLength = 24 }
        }
        $resultaat = Invoke-SpoorSort -Address @('10.0.2.15', '192.168.56.21')
        $resultaat | Should -Be @('192.168.56.21', '10.0.2.15')
        Should -Invoke -ModuleName Spoor -CommandName Get-NetIPAddress -Times 1 -Exactly -ParameterFilter { $AddressFamily -eq 'IPv4' }
    }
}
