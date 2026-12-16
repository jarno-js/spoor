<#
    Gedeelde hulpfuncties voor de tests van deel 3. Dot-source dit bestand in BeforeAll,
    en roep Remove-SpoorTestStub aan in AfterAll.
#>

# Stubs voor de kluis-cmdlets. Twee redenen:
#  1. op een CI-machine zijn SecretManagement en SecretStore er misschien niet, en Pester kan
#     enkel mocken wat bestaat;
#  2. veiligheid: een functie heeft voorrang op een cmdlet. Is iets per ongeluk niet gemockt,
#     dan faalt de test hier, in plaats van de ECHTE kluis van de ontwikkelaar te wijzigen.
function global:Get-SecretVault { [CmdletBinding()] param([string]$Name) throw "Get-SecretVault is niet gemockt ($Name)" }
function global:Register-SecretVault { [CmdletBinding(SupportsShouldProcess)] param([string]$Name, [string]$ModuleName) throw "Register-SecretVault is niet gemockt ($Name, $ModuleName)" }
function global:Get-SecretInfo { [CmdletBinding()] param([string]$Name, [string]$Vault) throw "Get-SecretInfo is niet gemockt ($Name, $Vault)" }
function global:Get-Secret { [CmdletBinding()] param([string]$Name, [string]$Vault) throw "Get-Secret is niet gemockt ($Name, $Vault)" }
function global:Set-Secret { [CmdletBinding(SupportsShouldProcess)] param([string]$Name, [string]$Vault, [object]$Secret) throw "Set-Secret is niet gemockt ($Name, $Vault, $($Secret.GetType()))" }
function global:Remove-Secret { [CmdletBinding(SupportsShouldProcess)] param([string]$Name, [string]$Vault) throw "Remove-Secret is niet gemockt ($Name, $Vault)" }
function global:Get-SecretStoreConfiguration { [CmdletBinding()] param() throw 'Get-SecretStoreConfiguration is niet gemockt' }
function global:Set-SecretStoreConfiguration { [CmdletBinding(SupportsShouldProcess)] param([string]$Authentication, [string]$Interaction) throw "Set-SecretStoreConfiguration is niet gemockt ($Authentication, $Interaction)" }

function Remove-SpoorTestStub {
    foreach ($naam in 'Get-SecretVault', 'Register-SecretVault', 'Get-SecretInfo', 'Get-Secret', 'Set-Secret', 'Remove-Secret', 'Get-SecretStoreConfiguration', 'Set-SecretStoreConfiguration') {
        Remove-Item -LiteralPath "Function:\$naam" -ErrorAction SilentlyContinue
    }
}

function New-SpoorTestConfig {
    param([string]$OutputPath)
    @{
        Environment    = 'Workgroup'
        ManagementHost = @{ IPAddress = '192.168.1.10' }
        Computers      = @(
            @{ Name = 'PC-01'; Role = 'Bureau' }
            @{ Name = 'PC-02'; Role = 'Kassa' }
        )
        Rules          = @{ Enabled = @() }
        Logging        = @{ Level = 'Debug'; Path = (Join-Path -Path $OutputPath -ChildPath 'Logs'); RetentionDays = 30 }
        Output         = @{ Path = $OutputPath }
    }
}

# Maakt een certificaat volledig in het geheugen: er komt niets in een Windows-certificaatstore.
function New-SpoorTestCertificate {
    param(
        [string]$Subject = 'CN=PC-01',
        [datetime]$NotAfter = (Get-Date).AddYears(1),
        # Standaard zoals een echt certificaat uit deel 2: Client + Server Authentication
        [string[]]$Doeleinden = @('1.3.6.1.5.5.7.3.2', '1.3.6.1.5.5.7.3.1'),
        [switch]$IsUitgever
    )
    $sleutel = [System.Security.Cryptography.RSA]::Create(2048)
    $aanvraag = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new(
        $Subject, $sleutel, [System.Security.Cryptography.HashAlgorithmName]::SHA256, [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
    $oids = [System.Security.Cryptography.OidCollection]::new()
    foreach ($doel in $Doeleinden) { $oids.Add([System.Security.Cryptography.Oid]::new($doel)) | Out-Null }
    $aanvraag.CertificateExtensions.Add([System.Security.Cryptography.X509Certificates.X509EnhancedKeyUsageExtension]::new($oids, $false))
    if ($IsUitgever) {
        $aanvraag.CertificateExtensions.Add([System.Security.Cryptography.X509Certificates.X509BasicConstraintsExtension]::new($true, $false, 0, $true))
    }
    $aanvraag.CreateSelfSigned([datetimeoffset]$NotAfter.AddYears(-2), [datetimeoffset]$NotAfter)
}

# Bouwt een registratiemap na zoals Export-SpoorClientRegistration (deel 2) ze schrijft.
function New-SpoorTestRegistration {
    param(
        [string]$Path,
        [string]$ComputerName = 'PC-01',
        $Certificaat = (New-SpoorTestCertificate -Subject "CN=$ComputerName"),
        [string]$Thumbprint = $Certificaat.Thumbprint,
        [string]$MislukteStap,
        [string]$ZonderVeld,
        [switch]$ZonderCredential
    )
    $map = Join-Path -Path $Path -ChildPath $ComputerName
    New-Item -ItemType Directory -Path $map -Force | Out-Null
    [System.IO.File]::WriteAllBytes((Join-Path -Path $map -ChildPath 'winrm.cer'), $Certificaat.RawData)
    if (-not $ZonderCredential) {
        'versleutelde inhoud' | Set-Content -Path (Join-Path -Path $map -ChildPath 'credential.cms')
    }
    $stappen = @(
        @{ Naam = 'Vereisten controleren'; Status = 'OK'; Melding = '' }
        @{ Naam = 'Firewallregel aanmaken'; Status = 'OK'; Melding = '' }
    )
    if ($MislukteStap) { $stappen += @{ Naam = $MislukteStap; Status = 'Fout'; Melding = 'mislukt' } }
    $info = @{
        ComputerName          = $ComputerName
        IPAddresses           = @('192.168.1.21')
        WindowsEdition        = 'Pro'
        WindowsBuild          = 26100
        PSVersion             = '5.1.26100.1'
        CertificateThumbprint = $Thumbprint
        CertificateNotAfter   = $Certificaat.NotAfter.ToString('o')
        Port                  = 5986
        Timestamp             = (Get-Date).ToString('o')
        Steps                 = $stappen
    }
    if ($ZonderVeld) { $info.Remove($ZonderVeld) }
    $info | ConvertTo-Json -Depth 5 | Set-Content -Path (Join-Path -Path $map -ChildPath 'client-info.json') -Encoding utf8
}

# Schrijft <Output.Path>\Clients\<PC>.json, zoals Register-SpoorWorkgroupClient dat doet.
function New-SpoorTestClientFile {
    param([string]$OutputPath, [string]$ComputerName = 'PC-01', [string]$Thumbprint = ('A' * 40))
    $map = Join-Path -Path $OutputPath -ChildPath 'Clients'
    New-Item -ItemType Directory -Path $map -Force | Out-Null
    $pad = Join-Path -Path $map -ChildPath "$ComputerName.json"
    @{ ComputerName = $ComputerName; IPv4Addresses = @('192.168.1.21', '10.0.0.5'); Edition = 'Pro'; Thumbprint = $Thumbprint; Port = 5986 } |
        ConvertTo-Json | Set-Content -Path $pad -Encoding utf8
    $pad
}
