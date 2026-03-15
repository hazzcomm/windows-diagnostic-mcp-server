<#
.SYNOPSIS
    Deep network diagnostics for active fault-finding.
.DESCRIPTION
    Returns structured raw data on adapters (inc. WiFi signal/auth), DNS latency
    probes, traceroute first 8 hops, active TCP connections, SMB/mapped drive
    status, and firewall profile states + recent block log entries.
    Traceroute runs in a background job with a 45-second timeout.
    No interpreted summary strings  -  all diagnosis logic lives in the TypeScript wrapper.
#>

param(
    [switch]$JsonOutput
)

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

$Results = @{
    Adapters    = @()
    DnsProbes   = @()
    Traceroute  = @{
        Target    = "8.8.8.8"
        Hops      = @()
        Completed = $false
        TimedOut  = $false
    }
    Connections = @()
    SmbStatus   = @{
        FilePrinterSharingRunning = $false
        MappedDrives              = @()
    }
    Firewall    = @{
        Profiles      = @()
        RecentBlocks  = @()
        BlockLogError = $null
    }
    Errors = @()
}

# ---------------------------------------------------------------------------
# Adapters  -  name, type, IP, MAC, gateway, DNS, link speed, bytes, errors
# ---------------------------------------------------------------------------
try {
    $allAdapters = Get-NetAdapter -ErrorAction SilentlyContinue
    foreach ($a in $allAdapters) {
        $ipConfig = Get-NetIPConfiguration -InterfaceIndex $a.InterfaceIndex -ErrorAction SilentlyContinue
        $stats    = Get-NetAdapterStatistics -Name $a.Name -ErrorAction SilentlyContinue
        $dnsAddrs = (Get-DnsClientServerAddress -InterfaceIndex $a.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue).ServerAddresses

        $isWifi = ($a.MediaType -like "*802.11*") -or
                  ($a.InterfaceDescription -match "Wi-Fi|Wireless|WiFi|802\.11|WLAN")
        $adapterType = if ($isWifi) { "WiFi" } else { "Ethernet" }

        $entry = @{
            Name            = $a.Name
            Description     = $a.InterfaceDescription
            Type            = $adapterType
            Status          = [string]$a.Status
            MacAddress      = $a.MacAddress
            LinkSpeedMbps   = Get-LinkSpeedMbps $a.LinkSpeed
            IPv4Address     = ($ipConfig.IPv4Address     | Select-Object -First 1 -ExpandProperty IPAddress    -ErrorAction SilentlyContinue)
            PrefixLength    = ($ipConfig.IPv4Address     | Select-Object -First 1 -ExpandProperty PrefixLength -ErrorAction SilentlyContinue)
            DefaultGateway  = ($ipConfig.IPv4DefaultGateway | Select-Object -First 1 -ExpandProperty NextHop  -ErrorAction SilentlyContinue)
            DNSServers      = if ($dnsAddrs) { @($dnsAddrs) } else { @() }
            BytesSent       = if ($stats) { $stats.SentBytes             } else { $null }
            BytesReceived   = if ($stats) { $stats.ReceivedBytes         } else { $null }
            InErrors        = if ($stats) { $stats.ReceivedErrors        } else { $null }
            OutErrors       = if ($stats) { $stats.OutboundErrors        } else { $null }
            InDiscards      = if ($stats) { $stats.ReceivedDiscardedPackets } else { $null }
            WiFi            = $null
        }

        # WiFi details  -  parse netsh output for active WiFi adapters only
        if ($isWifi -and $a.Status -eq "Up") {
            try {
                $wlanLines = & netsh wlan show interfaces 2>$null
                if ($wlanLines) {
                    $ssidLine    = $wlanLines | Select-String "^\s+SSID\s+:"             | Select-Object -First 1
                    $signalLine  = $wlanLines | Select-String "^\s+Signal\s+:"           | Select-Object -First 1
                    $authLine    = $wlanLines | Select-String "^\s+Authentication\s+:"   | Select-Object -First 1
                    $radioLine   = $wlanLines | Select-String "^\s+Radio type\s+:"       | Select-Object -First 1
                    $channelLine = $wlanLines | Select-String "^\s+Channel\s+:"          | Select-Object -First 1
                    $bssidLine   = $wlanLines | Select-String "^\s+BSSID\s+:"            | Select-Object -First 1

                    $ssid   = if ($ssidLine)    { ($ssidLine    -replace ".*:\s*","").Trim() } else { $null }
                    $signal = if ($signalLine)  { ($signalLine  -replace ".*:\s*","" -replace "%","").Trim() } else { $null }
                    $auth   = if ($authLine)    { ($authLine    -replace ".*:\s*","").Trim() } else { $null }
                    $radio  = if ($radioLine)   { ($radioLine   -replace ".*:\s*","").Trim() } else { $null }
                    $chan   = if ($channelLine) { ($channelLine -replace ".*:\s*","").Trim() } else { $null }
                    $bssid  = if ($bssidLine)   { ($bssidLine   -replace ".*:\s*","").Trim() } else { $null }

                    $entry.WiFi = @{
                        SSID             = $ssid
                        BSSID            = $bssid
                        SignalPercent    = if ($signal) { [int]$signal } else { $null }
                        Authentication   = $auth
                        RadioType        = $radio
                        Channel          = if ($chan) { [int]$chan } else { $null }
                    }
                }
            } catch {
                $Results.Errors += "WiFi details: $($_.Exception.Message)"
            }
        }

        $Results.Adapters += $entry
    }
} catch {
    $Results.Errors += "Adapters: $($_.Exception.Message)"
}

# ---------------------------------------------------------------------------
# DNS deep probes  -  latency for google.com, 8.8.8.8, and configured DNS server
# ---------------------------------------------------------------------------
try {
    # Three forward-lookup hostname probes (do not include bare IPs — they trigger slow PTR lookups)
    $probeHosts = @("google.com", "github.com", "cloudflare.com")

    # Add the configured DNS server as a probe target (query google.com through it)
    $configuredDns = ($Results.Adapters |
        Where-Object { $_.DNSServers.Count -gt 0 -and $_.Status -eq "Up" } |
        Select-Object -First 1).DNSServers | Select-Object -First 1

    foreach ($target in $probeHosts) {
        $probe = @{
            Host        = $target
            Resolved    = $false
            IP          = $null
            LatencyMs   = $null
            RecordType  = $null
            Error       = $null
            IsServerProbe = $false
        }
        try {
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            $dns = Resolve-DnsName -Name $target -ErrorAction Stop
            $sw.Stop()
            $aRecord = $dns | Where-Object { $_.Type -eq "A" } | Select-Object -First 1
            $probe.Resolved   = $true
            $probe.IP         = if ($aRecord) { $aRecord.IPAddress } else { ($dns | Select-Object -First 1 -ExpandProperty IPAddress -ErrorAction SilentlyContinue) }
            $probe.LatencyMs  = $sw.ElapsedMilliseconds
            $probe.RecordType = ($dns | Select-Object -First 1 -ExpandProperty Type -ErrorAction SilentlyContinue)
        } catch {
            $probe.Error = $_.Exception.Message
        }
        $Results.DnsProbes += $probe
    }

    # Google public DNS probe: query google.com via 8.8.8.8 directly (baseline comparison)
    foreach ($publicDns in @("8.8.8.8")) {
        $pubProbe = @{
            Host          = $publicDns
            Resolved      = $false
            IP            = $null
            LatencyMs     = $null
            RecordType    = $null
            Error         = $null
            IsServerProbe = $true
        }
        try {
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            $dns = Resolve-DnsName -Name "google.com" -Server $publicDns -ErrorAction Stop
            $sw.Stop()
            $pubProbe.Resolved  = $true
            $pubProbe.IP        = ($dns | Where-Object { $_.Type -eq "A" } | Select-Object -First 1 -ExpandProperty IPAddress -ErrorAction SilentlyContinue)
            $pubProbe.LatencyMs = $sw.ElapsedMilliseconds
        } catch {
            $pubProbe.Error = $_.Exception.Message
        }
        $Results.DnsProbes += $pubProbe
    }

    # Configured DNS server probe: send google.com query through the server directly
    if ($configuredDns) {
        $serverProbe = @{
            Host          = $configuredDns
            Resolved      = $false
            IP            = $null
            LatencyMs     = $null
            RecordType    = $null
            Error         = $null
            IsServerProbe = $true
        }
        try {
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            $dns = Resolve-DnsName -Name "google.com" -Server $configuredDns -ErrorAction Stop
            $sw.Stop()
            $serverProbe.Resolved  = $true
            $serverProbe.IP        = ($dns | Where-Object { $_.Type -eq "A" } | Select-Object -First 1 -ExpandProperty IPAddress -ErrorAction SilentlyContinue)
            $serverProbe.LatencyMs = $sw.ElapsedMilliseconds
        } catch {
            $serverProbe.Error = $_.Exception.Message
        }
        $Results.DnsProbes += $serverProbe
    }
} catch {
    $Results.Errors += "DnsProbes: $($_.Exception.Message)"
}

# ---------------------------------------------------------------------------
# Traceroute  -  first 8 hops to 8.8.8.8, with per-hop latency
# Run in a background job with 45-second timeout
# ---------------------------------------------------------------------------
try {
    $job = Start-Job -ScriptBlock {
        $hops = @()
        try {
            $trace = Test-NetConnection -ComputerName "8.8.8.8" -TraceRoute -ErrorAction SilentlyContinue
            if ($trace -and $trace.TraceRoute) {
                $hopNum = 0
                foreach ($hopIp in @($trace.TraceRoute) | Select-Object -First 8) {
                    $hopNum++
                    $hopEntry = @{
                        Hop       = $hopNum
                        IP        = if ($hopIp -and [string]$hopIp -ne "0.0.0.0") { [string]$hopIp } else { $null }
                        LatencyMs = $null
                        Reachable = $false
                    }
                    if ($hopEntry.IP) {
                        $ping = Test-Connection -ComputerName $hopEntry.IP -Count 1 -ErrorAction SilentlyContinue
                        if ($ping) {
                            $hopEntry.LatencyMs = $ping.ResponseTime
                            $hopEntry.Reachable = $true
                        }
                    }
                    $hops += $hopEntry
                }
            }
        } catch { }
        return $hops
    }

    $completed = Wait-Job -Job $job -Timeout 45
    if ($completed) {
        $hopData = Receive-Job -Job $job
        # Strip PS job metadata fields; keep only known keys
        $cleanHops = @()
        foreach ($h in @($hopData)) {
            if (-not $h) { continue }
            $cleanHops += @{
                Hop       = $h.Hop
                IP        = $h.IP
                LatencyMs = $h.LatencyMs
                Reachable = $h.Reachable
            }
        }
        $Results.Traceroute.Hops      = $cleanHops
        $Results.Traceroute.Completed = $true
    } else {
        Stop-Job -Job $job -ErrorAction SilentlyContinue
        $Results.Traceroute.TimedOut = $true
        $Results.Errors += "Traceroute timed out after 45 seconds"
    }
    Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
} catch {
    $Results.Errors += "Traceroute: $($_.Exception.Message)"
}

# ---------------------------------------------------------------------------
# Active TCP connections  -  ESTABLISHED only, top 20, with process name
# ---------------------------------------------------------------------------
try {
    $conns = Get-NetTCPConnection -State Established -ErrorAction SilentlyContinue |
        Select-Object -First 20
    foreach ($c in $conns) {
        $procName = $null
        if ($c.OwningProcess -gt 0) {
            $proc = Get-Process -Id $c.OwningProcess -ErrorAction SilentlyContinue
            if ($proc) { $procName = $proc.ProcessName }
        }
        $Results.Connections += @{
            LocalPort   = $c.LocalPort
            RemoteIP    = $c.RemoteAddress
            RemotePort  = $c.RemotePort
            State       = [string]$c.State
            ProcessName = $procName
            ProcessId   = $c.OwningProcess
        }
    }
} catch {
    $Results.Errors += "Connections: $($_.Exception.Message)"
}

# ---------------------------------------------------------------------------
# SMB / File and Printer Sharing + mapped drives
# ---------------------------------------------------------------------------
try {
    $lanman = Get-Service -Name "LanmanServer" -ErrorAction SilentlyContinue
    $Results.SmbStatus.FilePrinterSharingRunning = ($lanman -and $lanman.Status -eq "Running")
} catch {
    $Results.Errors += "LanmanServer: $($_.Exception.Message)"
}

try {
    $mapped = Get-WmiObject -Class Win32_MappedLogicalDisk -ErrorAction SilentlyContinue
    foreach ($drive in $mapped) {
        $Results.SmbStatus.MappedDrives += @{
            DriveLetter    = $drive.DeviceID
            UNCPath        = $drive.ProviderName
            Status         = $drive.Status
            SessionPresent = ($drive.SessionID -ne $null)
        }
    }
} catch {
    $Results.Errors += "MappedDrives: $($_.Exception.Message)"
}

# ---------------------------------------------------------------------------
# Windows Firewall  -  profile states + recent blocks from log (last hour)
# ---------------------------------------------------------------------------
try {
    $profiles = Get-NetFirewallProfile -ErrorAction SilentlyContinue
    foreach ($p in $profiles) {
        $Results.Firewall.Profiles += @{
            Name                  = $p.Name
            Enabled               = [bool]$p.Enabled
            DefaultInboundAction  = [string]$p.DefaultInboundAction
            DefaultOutboundAction = [string]$p.DefaultOutboundAction
            LogFileName           = $p.LogFileName
            LogMaxSizeKilobytes   = $p.LogMaxSizeKilobytes
            LogBlocked            = [bool]$p.LogBlocked
        }
    }
} catch {
    $Results.Errors += "FirewallProfiles: $($_.Exception.Message)"
}

try {
    # Security event log: Event ID 5157 = connection blocked by WFP
    # Requires admin; capture error gracefully if denied
    $cutoff = (Get-Date).AddHours(-1)
    $blocks = Get-WinEvent -FilterHashtable @{
        LogName   = "Security"
        Id        = 5157
        StartTime = $cutoff
    } -MaxEvents 20 -ErrorAction Stop

    foreach ($block in $blocks) {
        $msg = $block.Message
        $srcIp   = if ($msg -match "Source Address:\s+(\S+)")      { $matches[1] } else { $null }
        $dstIp   = if ($msg -match "Destination Address:\s+(\S+)") { $matches[1] } else { $null }
        $srcPort = if ($msg -match "Source Port:\s+(\S+)")         { $matches[1] } else { $null }
        $dstPort = if ($msg -match "Destination Port:\s+(\S+)")    { $matches[1] } else { $null }
        $proto   = if ($msg -match "Protocol:\s+(\S+)")            { $matches[1] } else { $null }
        $Results.Firewall.RecentBlocks += @{
            TimeCreated  = $block.TimeCreated.ToString("yyyy-MM-dd HH:mm:ss")
            SourceIP     = $srcIp
            DestIP       = $dstIp
            SourcePort   = $srcPort
            DestPort     = $dstPort
            Protocol     = $proto
        }
    }
} catch {
    # Most likely Access Denied (not admin) or Security log audit not enabled
    $Results.Firewall.BlockLogError = $_.Exception.Message
}

$Results | ConvertTo-Json -Depth 10
