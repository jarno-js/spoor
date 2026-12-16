function Test-SpoorTcpPort {
    <#
    .SYNOPSIS
        Controleert of een TCP-poort op een computer bereikbaar is, met een korte timeout.

    .DESCRIPTION
        Bewust NIET met Test-NetConnection: dat cmdlet is traag (het doet ook een ping en
        naamopzoekingen) en heeft geen parameter voor een timeout. Bij een pc die uit staat,
        wacht je dan per pc tientallen seconden. Met TcpClient bepalen we zelf hoe lang we wachten.

    .PARAMETER ComputerName
        De computernaam of het IPv4-adres.

    .PARAMETER Port
        De TCP-poort.

    .PARAMETER TimeoutMilliseconds
        Hoe lang er maximaal op een verbinding gewacht wordt. Standaard 3000 (3 seconden).

    .EXAMPLE
        Test-SpoorTcpPort -ComputerName 'PC-01' -Port 5986

        Geeft $true terug als PC-01 binnen 3 seconden antwoordt op poort 5986.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]
        $ComputerName,

        [Parameter(Mandatory)]
        [ValidateRange(1, 65535)]
        [int]
        $Port,

        [Parameter()]
        [ValidateRange(1, 60000)]
        [int]
        $TimeoutMilliseconds = 3000
    )

    # Enkel IPv4: de firewallregel op de doel-pc laat enkel het IPv4-adres van de beheer-pc
    # toe. In een thuisnetwerk geeft een naam vaak eerst een IPv6-adres; daarop wachten zou
    # de timeout opgebruiken en de poort onterecht als dicht melden.
    $client = [System.Net.Sockets.TcpClient]::new([System.Net.Sockets.AddressFamily]::InterNetwork)
    try {
        $verbinding = $client.ConnectAsync($ComputerName, $Port)
        return ($verbinding.Wait($TimeoutMilliseconds) -and $client.Connected)
    } catch {
        # Een geweigerde verbinding of een onbekende naam is hier geen fout maar een antwoord
        Write-Verbose "Poort $Port op '$ComputerName' is niet bereikbaar: $($_.Exception.Message)"
        return $false
    } finally {
        $client.Dispose()
    }
}
