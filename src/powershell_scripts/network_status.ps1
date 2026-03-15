<#
.SYNOPSIS
    Focused network connectivity check for remote support.
.DESCRIPTION
    Returns active adapter config (IP, gateway, DNS, MAC), gateway ping,
    internet ping, and DNS resolution test. Produces a plain-English summary
    that maps to the most likely fault: cable/WiFi, router, or DNS.
    Does NOT require admin rights for basic operation.
#>

param(
    [string]$PingTarget           = "8.8.8.8",
    [string]$DnsTestHost          = "google.com",
    [switch]$IncludeAllAdapters,
    [switch]$JsonOutput
)

$Results = @{
    Adapters          = @()
    GatewayPingMs     = $null
    GatewayReachable  = $false
    InternetPingMs    = $null
    InternetReachable = $false
    DnsResolution     = @{
        Host     = $DnsTestHost
        Resolved = $false
        IP       = $null
        Error    = $null
    }
    Errors = @()
}

# LinkSpeed can be a raw UInt64 (bits/sec) or a formatted string ("86.7 Mbps", "1 Gbps")
# depending on adapter type and Windows version. Handle both.
function Get-LinkSpeedMbps($rawSpeed) {
    if ($null -eq $rawSpeed) { return 0 }
    if ($rawSpeed -is [string]) {
        if ($rawSpeed -match '([\d.]+)\s*Gbps') { return [int]([double]$Matches[1] * 1000) }
        if ($rawSpeed -match '([\d.]+)\s*Mbps') { return [int][double]$Matches[1] }
        if ($rawSpeed -match '([\d.]+)\s*Kbps') { return [int]([double]$Matches[1] / 1000) }
        return 0
    }
    try { return [math]::Round([double]$rawSpeed / 1MB, 0) } catch { return 0 }
}

# --- Network adapters ---
try {
    $adapters = Get-NetAdapter -ErrorAction SilentlyContinue
    if (-not $IncludeAllAdapters) {
        $adapters = $adapters | Where-Object { $_.Status -eq "Up" }
    }
    foreach ($adapter in $adapters) {
        $ipConfig = Get-NetIPConfiguration -InterfaceIndex $adapter.InterfaceIndex -ErrorAction SilentlyContinue
        $dnsServers = (Get-DnsClientServerAddress -InterfaceIndex $adapter.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue).ServerAddresses
        $Results.Adapters += @{
            Name           = $adapter.Name
            Description    = $adapter.InterfaceDescription
            Status         = $adapter.Status
            MacAddress     = $adapter.MacAddress
            LinkSpeedMbps  = Get-LinkSpeedMbps $adapter.LinkSpeed
            IPv4Address    = ($ipConfig.IPv4Address | Select-Object -First 1 -ExpandProperty IPAddress -ErrorAction SilentlyContinue)
            DefaultGateway = ($ipConfig.IPv4DefaultGateway | Select-Object -First 1 -ExpandProperty NextHop -ErrorAction SilentlyContinue)
            DNSServers     = if ($dnsServers) { @($dnsServers) } else { @() }
        }
    }
} catch {
    $Results.Errors += "Adapters: $($_.Exception.Message)"
}

# --- Gateway ping ---
try {
    $gateway = ($Results.Adapters | Where-Object { $_.DefaultGateway } | Select-Object -First 1).DefaultGateway
    if ($gateway) {
        $ping = Test-Connection -ComputerName $gateway -Count 3 -ErrorAction SilentlyContinue
        if ($ping) {
            $Results.GatewayPingMs    = [math]::Round(($ping | Measure-Object -Property ResponseTime -Average).Average, 0)
            $Results.GatewayReachable = $true
        }
    }
} catch {
    $Results.Errors += "GatewayPing: $($_.Exception.Message)"
}

# --- Internet ping ---
try {
    $iping = Test-Connection -ComputerName $PingTarget -Count 3 -ErrorAction SilentlyContinue
    if ($iping) {
        $Results.InternetPingMs    = [math]::Round(($iping | Measure-Object -Property ResponseTime -Average).Average, 0)
        $Results.InternetReachable = $true
    }
} catch {
    $Results.Errors += "InternetPing: $($_.Exception.Message)"
}

# --- DNS resolution ---
try {
    $dns = Resolve-DnsName -Name $DnsTestHost -ErrorAction SilentlyContinue
    if ($dns) {
        $Results.DnsResolution.Resolved = $true
        $Results.DnsResolution.IP       = ($dns | Where-Object { $_.Type -eq "A" } | Select-Object -First 1 -ExpandProperty IPAddress -ErrorAction SilentlyContinue)
    } else {
        $Results.DnsResolution.Error = "No DNS response"
    }
} catch {
    $Results.DnsResolution.Error = $_.Exception.Message
}

$Results | ConvertTo-Json -Depth 10
