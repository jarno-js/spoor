@{
    # Democonfiguratie voor de GUI (Show-SpoorConsole): fictieve pc's, enkel om de beheerconsole
    # te tonen en te testen zonder echte doel-pc's aan te spreken. Zie Spoor.config.example.psd1
    # voor uitleg bij elke sleutel.
    Environment    = 'Workgroup'

    ManagementHost = @{
        IPAddress = '127.0.0.1'
    }

    Computers      = @(
        @{ Name = 'DEMO-PC01'; Role = 'Demo' }
        @{ Name = 'DEMO-PC02'; Role = 'Demo' }
    )

    Collectors     = @{
        Enabled = @('System', 'Processes', 'Network', 'Autostarts', 'Accounts', 'Events')
    }

    Rules          = @{
        Enabled = @('UserPathExecutable', 'NewSinceBaseline', 'EventLogCleared', 'UnusualPort')
    }

    Analysis       = @{
        CriticalMinRules = 2
        WarningMinWeight = 1
    }

    Logging        = @{
        Level         = 'Info'
        Path          = '.\Output\Logs'
        RetentionDays = 30
    }

    Output         = @{
        Path = '.\Output'
    }

    Tools          = @{
        Path = '.\Tools'
    }

    Secrets        = @{
        VaultName = 'Spoor'
    }

    VirusTotal     = @{
        Enabled      = $false
        ApiKeyEnvVar = 'SPOOR_VT_APIKEY'
    }
}
