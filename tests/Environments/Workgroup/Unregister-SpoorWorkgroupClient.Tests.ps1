BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '..\..\Helpers\SpoorTestHelpers.ps1')
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\..\src\Spoor\Spoor.psm1') -Force

    function Invoke-Uitschrijven {
        param([switch]$WhatIf)
        InModuleScope -ModuleName Spoor -Parameters @{ Config = $script:Config; DoWhatIf = $WhatIf } {
            param($Config, $DoWhatIf)
            Unregister-SpoorWorkgroupClient -Config $Config -ComputerName 'PC-01' -WhatIf:$DoWhatIf -Confirm:$false
        }
    }
}

AfterAll {
    Remove-SpoorTestStub
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'Unregister-SpoorWorkgroupClient' {
    BeforeEach {
        $script:Uitvoer = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString())
        $script:Config = New-SpoorTestConfig -OutputPath $script:Uitvoer
        New-SpoorTestClientFile -OutputPath $script:Uitvoer | Out-Null
        Mock -ModuleName Spoor -CommandName Write-SpoorLog
        Mock -ModuleName Spoor -CommandName Test-SpoorAdministrator -MockWith { $true }
        Mock -ModuleName Spoor -CommandName Test-SpoorWorkgroupSecret -MockWith { $true }
        Mock -ModuleName Spoor -CommandName Remove-Secret
        # Standaardmock (zonder filter): de functie roept Test-Path ook aan op ECHTE paden
        # (bv. het registratiebestand). Zonder dit vangnet gooit Pester 6 daar een fout op in
        # plaats van, zoals Pester 5, door te vallen naar de echte cmdlet.
        # Test-Path zelf (ook module-gekwalificeerd) vanuit de mock aanroepen geeft "call depth
        # overflow"; daarom VOOR het mocken al een CommandInfo van de echte cmdlet vastleggen.
        $script:EchteTestPath = Get-Command -Name Test-Path -CommandType Cmdlet
        Mock -ModuleName Spoor -CommandName Test-Path -MockWith { & $script:EchteTestPath -LiteralPath $LiteralPath }
        Mock -ModuleName Spoor -CommandName Test-Path -MockWith { $true } -ParameterFilter { "$LiteralPath" -like 'Cert:*' }
        # Geen enkele verwijdering is echt; we controleren enkel welke paden gevraagd werden
        Mock -ModuleName Spoor -CommandName Remove-Item
    }

    It 'verwijdert het secret, het certificaat en het registratiebestand' {
        Invoke-Uitschrijven
        Should -Invoke -ModuleName Spoor -CommandName Remove-Secret -Times 1 -Exactly -ParameterFilter { $Name -eq 'Spoor-PC-01' -and $Vault -eq 'Spoor' }
        Should -Invoke -ModuleName Spoor -CommandName Remove-Item -Times 1 -Exactly -ParameterFilter { "$LiteralPath" -eq "Cert:\LocalMachine\Root\$('A' * 40)" }
        Should -Invoke -ModuleName Spoor -CommandName Remove-Item -Times 1 -Exactly -ParameterFilter { "$LiteralPath" -like '*Clients\PC-01.json' }
        Should -Invoke -ModuleName Spoor -CommandName Remove-Item -Times 2 -Exactly
        Should -Invoke -ModuleName Spoor -CommandName Write-SpoorLog -Times 1 -Exactly -ParameterFilter { $Message -match 'Uninstall-SpoorClient' }
    }

    It 'wijzigt niets met -WhatIf' {
        Invoke-Uitschrijven -WhatIf
        Should -Invoke -ModuleName Spoor -CommandName Remove-Secret -Times 0
        Should -Invoke -ModuleName Spoor -CommandName Remove-Item -Times 0
    }

    It 'raakt de certificaatstore niet aan als de thumbprint in het bestand ongeldig is: "<_>"' -ForEach @(' ', 'geen-thumbprint', '..\My') {
        New-SpoorTestClientFile -OutputPath $script:Uitvoer -Thumbprint $_ | Out-Null
        { Invoke-Uitschrijven } | Should -Throw -ExpectedMessage '*geen geldige thumbprint*'
        Should -Invoke -ModuleName Spoor -CommandName Remove-Item -Times 0
    }

    It 'geeft een duidelijke fout als de pc niet geregistreerd is' {
        $script:Config.Output.Path = Join-Path -Path $TestDrive -ChildPath 'lege-map'
        Mock -ModuleName Spoor -CommandName Test-SpoorWorkgroupSecret -MockWith { $false }
        { Invoke-Uitschrijven } | Should -Throw -ExpectedMessage '*PC-01 is niet geregistreerd*'
    }

    It 'vraagt standaard bevestiging (ConfirmImpact High): <_>' -ForEach @('Unregister-SpoorWorkgroupClient', 'Unregister-SpoorClient') {
        $impact = InModuleScope -ModuleName Spoor -Parameters @{ Naam = $_ } {
            param($Naam)
            (Get-Command -Name $Naam).ScriptBlock.Attributes.Where({ $_ -is [System.Management.Automation.CmdletBindingAttribute] }).ConfirmImpact
        }
        "$impact" | Should -Be 'High'
    }
}
