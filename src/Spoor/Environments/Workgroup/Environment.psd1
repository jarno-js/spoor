@{
    # Komt overeen met de mapnaam en met de waarde van Environment in Spoor.config.psd1
    Name        = 'Workgroup'

    Description = "Pc's in een werkgroep (geen domein). Omdat Kerberos zonder domein niet werkt, krijgt elke doel-pc een eenmalige onboarding: een apart lokaal admin-account, PowerShell Remoting enkel via HTTPS met een self-signed certificaat en een firewallregel die enkel de beheer-pc toelaat."

    Version     = '0.1.0'
}
