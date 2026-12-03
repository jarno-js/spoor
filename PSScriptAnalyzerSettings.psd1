@{
    IncludeDefaultRules = $true

    Rules               = @{
        # Voorbereiding op code die later ook op de doel-pc's draait (Windows 11 Home/Pro
        # met ingebouwde PowerShell 5.1), ook al ontwikkelen we in PowerShell 7.2.
        PSUseCompatibleSyntax = @{
            Enable         = $true
            TargetVersions = @('5.1', '7.2')
        }

        PSPlaceOpenBrace = @{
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
