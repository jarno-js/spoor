<#
    Integratietest: maakt een ECHTE, maar UITGESCHAKELDE (dus nooit actief) firewallregel aan op
    DEZE pc met EXACT de RemoteAddress-lijst die de netwerkisolatie zou gebruiken (zie
    Enable-SpoorIsolationResult in SpoorWorkgroupIsolationAction.ps1), en verwijdert ze meteen
    weer (try/finally, ook bij een fout). Dat is de enige manier om zeker te zijn dat Windows
    Firewall deze waarden ECHT aanvaardt: de gemockte tests (SpoorWorkgroupIsolationAction.
    Tests.ps1) kunnen een weigering door de ECHTE New-NetFirewallRule nooit laten zien - zo kon
    '::/0' daar gewoon "werken" terwijl ze op een echt toestel geweigerd werd (zie BUG 5, deel
    12).

    Draait enkel met: scripts/Invoke-SpoorTests.ps1 -IncludeIntegration, en enkel als
    administrator (ook een UITGESCHAKELDE firewallregel aanmaken vereist adminrechten).
#>

BeforeDiscovery {
    $script:IsAdmin = $IsWindows -and ([System.Security.Principal.WindowsPrincipal][System.Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)
}

BeforeAll {
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath '..\..\..\..\src\Spoor\Spoor.psm1') -Force
    $script:Groep = 'Spoor Isolatie Integratietest'
}

AfterAll {
    Remove-Module -Name Spoor -Force -ErrorAction SilentlyContinue
}

Describe 'SpoorWorkgroupIsolationAction: de echte RemoteAddress-lijst, echt op deze pc' -Tag 'Integration' -Skip:(-not $script:IsAdmin) {
    It 'aanvaardt de volledige RemoteAddress-lijst (IPv4-bereiken + IPv6) in een UITGESCHAKELDE regel, en ruimt zichzelf meteen weer op' {
        $ipv4Bereiken = InModuleScope -ModuleName Spoor {
            ConvertTo-SpoorIPv4RangeExcluding -ExcludedAddress '192.168.0.210'
        }
        # Exact dezelfde opbouw als Enable-SpoorIsolationResult: de IPv4-bereiken (ongewijzigd
        # gebleven na BUG 5, die bleken op een echt toestel allemaal al geldig) plus de twee
        # IPv6-voorvoegsels die samen de volledige IPv6-ruimte dekken. '::/0' zelf is ONGELDIG
        # (bevestigd op een echt toestel: "Een of meer adresvoorvoegsels zijn ongeldig"), en een
        # bereikvorm met '::1' als ondergrens ('::1-ffff:...') is dat evenzeer (een loopback-/
        # onbepaald adres is niet toegelaten als grens van een bereik) - vandaar specifiek deze
        # twee voorvoegsels.
        $remoteAdressen = @($ipv4Bereiken) + '::/1' + '8000::/1'

        try {
            { New-NetFirewallRule -Name 'Spoor-Isolatie-Integratietest' -DisplayName 'Spoor-Isolatie-Integratietest' `
                    -Group $script:Groep -Direction Outbound -Action Block -Protocol TCP `
                    -RemoteAddress $remoteAdressen -Enabled False -Profile Any -ErrorAction Stop | Out-Null
            } | Should -Not -Throw

            $regel = Get-NetFirewallRule -Group $script:Groep -ErrorAction Stop
            $regel | Should -Not -BeNullOrEmpty
            "$($regel.Enabled)" | Should -Be 'False'
        } finally {
            # Altijd opruimen, ook als de aanmaak hierboven onverwacht toch mislukte: deze test
            # mag nooit een regel op deze pc laten staan.
            Get-NetFirewallRule -Group $script:Groep -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue
        }

        @(Get-NetFirewallRule -Group $script:Groep -ErrorAction SilentlyContinue) | Should -BeNullOrEmpty
    }
}
