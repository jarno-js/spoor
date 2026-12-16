@{
    # Voor src/Spoor/Environments/*/Client/ en src/Spoor/Collectors/: die scripts draaien STANDALONE op de
    # doel-pc, altijd in Windows PowerShell 5.1 Desktop (nooit PowerShell 7). Daarom hier
    # geen 7.2 in TargetVersions, en PSUseCompatibleCmdlets erbovenop, in tegenstelling
    # tot de algemene PSScriptAnalyzerSettings.psd1 die de kern-module dekt (die enkel op
    # de beheer-pc draait, in PowerShell 7.2, maar voorbereid is op later hergebruik).
    IncludeDefaultRules = $true

    Rules               = @{
        PSUseCompatibleSyntax  = @{
            Enable         = $true
            TargetVersions = @('5.1')
        }

        PSUseCompatibleCmdlets = @{
            Enable         = $true
            Compatibility  = @('win-8_x64_10.0.17763.0_5.1.17763.316_x64_4.0.30319.42000_framework')
        }

        PSPlaceOpenBrace       = @{
            Enable             = $true
            OnSameLine         = $true
            NewLineAfter       = $true
            IgnoreOneLineBlock = $true
        }

        PSUseConsistentIndentation = @{
            Enable          = $true
            IndentationSize = 4
            Kind            = 'space'
        }
    }
}
