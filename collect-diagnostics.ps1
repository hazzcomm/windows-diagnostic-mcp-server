<#
.SYNOPSIS
    Standalone diagnostic collector for remote IT support.
.DESCRIPTION
    Runs all diagnostic checks (hardware, disks, network, updates, pending reboot)
    and saves a single JSON report to the Desktop.

    Send the report file to your IT support technician.
    No data is uploaded automatically - the file stays on your machine until you send it.
#>

$ErrorActionPreference = "SilentlyContinue"

Write-Host ""
Write-Host "========================================"
Write-Host "  IT Support Diagnostic Collector"
Write-Host "========================================"
Write-Host ""
Write-Host "Running diagnostics - please wait..."
Write-Host "(This will take up to 60 seconds)"
Write-Host ""

# ---------------------------------------------------------------------------
# Helper
# ---------------------------------------------------------------------------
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

$Report = @{
    CollectedAt  = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    ComputerName = $env:COMPUTERNAME
    Hardware     = $null
    PendingReboot = $null
    DiskHealth   = $null
    WindowsUpdates = $null
    Network      = $null
    Errors       = @()
}

# ---------------------------------------------------------------------------
# 1. Hardware summary
# ---------------------------------------------------------------------------
Write-Host "  [1/5] Hardware summary..."
try {
    $hw = @{
        ComputerName = $env:COMPUTERNAME
        Make         = $null
        Model        = $null
        SerialNumber = $null
        CPU          = @{}
        RAM          = @{}
        OS           = @{}
        LastBootTime = ""
        Disks        = @()
        Errors       = @()
    }
    try {
        $cpu = Get-WmiObject -Class Win32_Processor | Select-Object -First 1
        if ($cpu) {
            $hw.CPU = @{
                Name              = $cpu.Name.Trim()
                Cores             = $cpu.NumberOfCores
                LogicalProcessors = $cpu.NumberOfLogicalProcessors
                MaxClockSpeedMHz  = $cpu.MaxClockSpeed
            }
        }
    } catch { $hw.Errors += "CPU: $($_.Exception.Message)" }

    try {
        $os = Get-WmiObject -Class Win32_OperatingSystem
        if ($os) {
            $totalMB = $os.TotalVisibleMemorySize
            $freeMB  = $os.FreePhysicalMemory
            $usedMB  = $totalMB - $freeMB
            $hw.RAM = @{
                TotalGB      = [math]::Round($totalMB / 1024 / 1024, 1)
                AvailableGB  = [math]::Round($freeMB  / 1024 / 1024, 1)
                UsedGB       = [math]::Round($usedMB  / 1024 / 1024, 1)
                UsagePercent = [math]::Round(($usedMB / $totalMB) * 100, 1)
            }
            $hw.LastBootTime = $os.ConvertToDateTime($os.LastBootUpTime).ToString("yyyy-MM-dd HH:mm:ss")
            $hw.OS = @{
                Caption      = $os.Caption
                Version      = $os.Version
                BuildNumber  = $os.BuildNumber
                Architecture = $os.OSArchitecture
            }
        }
    } catch { $hw.Errors += "OS/RAM: $($_.Exception.Message)" }

    try {
        $modules = Get-WmiObject -Class Win32_PhysicalMemory
        if ($modules) {
            $hw.RAM.Modules    = @($modules).Count
            $hw.RAM.SpeedMHz   = ($modules | Select-Object -First 1).Speed
            $hw.RAM.FormFactor = ($modules | Select-Object -First 1).FormFactor
        }
    } catch { $hw.Errors += "RAM modules: $($_.Exception.Message)" }

    try {
        $sys  = Get-WmiObject -Class Win32_ComputerSystem
        $bios = Get-WmiObject -Class Win32_BIOS
        if ($sys)  { $hw.Make = $sys.Manufacturer; $hw.Model = $sys.Model }
        if ($bios) { $hw.SerialNumber = $bios.SerialNumber }
    } catch { $hw.Errors += "Make/Model: $($_.Exception.Message)" }

    try {
        $disks = Get-WmiObject -Class Win32_LogicalDisk -Filter "DriveType=3"
        foreach ($d in $disks) {
            $totalGB = [math]::Round($d.Size      / 1GB, 1)
            $freeGB  = [math]::Round($d.FreeSpace / 1GB, 1)
            $hw.Disks += @{
                DriveLetter  = $d.DeviceID
                Label        = $d.VolumeName
                TotalGB      = $totalGB
                FreeGB       = $freeGB
                UsedGB       = [math]::Round(($d.Size - $d.FreeSpace) / 1GB, 1)
                UsagePercent = if ($d.Size -gt 0) { [math]::Round((($d.Size - $d.FreeSpace) / $d.Size) * 100, 1) } else { 0 }
            }
        }
    } catch { $hw.Errors += "Disks: $($_.Exception.Message)" }

    $Report.Hardware = $hw
} catch {
    $Report.Errors += "Hardware section: $($_.Exception.Message)"
}

# ---------------------------------------------------------------------------
# 2. Pending reboot
# ---------------------------------------------------------------------------
Write-Host "  [2/5] Pending reboot check..."
try {
    $reboot = @{ PendingReboot = $false; Triggers = @(); Errors = @() }

    try {
        if (Test-Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending") {
            $reboot.PendingReboot = $true
            $reboot.Triggers += "CBS RebootPending - Windows component update requires reboot"
        }
    } catch { $reboot.Errors += "CBS: $($_.Exception.Message)" }

    try {
        if (Test-Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired") {
            $reboot.PendingReboot = $true
            $reboot.Triggers += "Windows Update RebootRequired - update installed, reboot needed"
        }
    } catch { $reboot.Errors += "WU: $($_.Exception.Message)" }

    try {
        $pfro = Get-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager" -Name "PendingFileRenameOperations"
        if ($pfro -and $pfro.PendingFileRenameOperations -and $pfro.PendingFileRenameOperations.Count -gt 0) {
            $reboot.PendingReboot = $true
            $reboot.Triggers += "PendingFileRenameOperations - files queued for rename/delete at next boot"
        }
    } catch { }

    try {
        $uev = Get-ItemProperty -Path "HKLM:\SOFTWARE\Microsoft\Updates" -Name "UpdateExeVolatile"
        if ($uev -and $uev.UpdateExeVolatile -ne 0) {
            $reboot.PendingReboot = $true
            $reboot.Triggers += "UpdateExeVolatile - Windows Update installer flagged a required reboot"
        }
    } catch { }

    try {
        if (Test-Path "HKLM:\SOFTWARE\Microsoft\SMS\Mobile Client\Reboot Management\RebootData") {
            $reboot.PendingReboot = $true
            $reboot.Triggers += "SCCM/ConfigMgr - managed reboot pending"
        }
    } catch { }

    $Report.PendingReboot = $reboot
} catch {
    $Report.Errors += "PendingReboot section: $($_.Exception.Message)"
}

# ---------------------------------------------------------------------------
# 3. Disk health (background job, 30s timeout)
# ---------------------------------------------------------------------------
Write-Host "  [3/5] Disk health (up to 30s)..."
try {
    $dh = @{
        PhysicalDisks = @()
        Volumes       = @()
        HealthSummary = @{ TotalDisks=0; HealthyDisks=0; WarningDisks=0; UnhealthyDisks=0; ActionRequired=$false }
        Errors        = @()
    }

    $job = Start-Job -ScriptBlock {
        Get-PhysicalDisk -ErrorAction SilentlyContinue | ForEach-Object {
            @{
                FriendlyName      = $_.FriendlyName
                SerialNumber      = $_.SerialNumber
                MediaType         = $_.MediaType
                OperationalStatus = $_.OperationalStatus -join ', '
                HealthStatus      = $_.HealthStatus
                SizeGB            = [math]::Round($_.Size / 1GB, 1)
                BusType           = $_.BusType
            }
        }
    }
    $completed = Wait-Job -Job $job -Timeout 30
    if ($completed) {
        $diskData = Receive-Job -Job $job
        foreach ($disk in @($diskData)) {
            if (-not $disk) { continue }
            $dh.PhysicalDisks += @{
                FriendlyName      = $disk.FriendlyName
                SerialNumber      = $disk.SerialNumber
                MediaType         = $disk.MediaType
                OperationalStatus = $disk.OperationalStatus
                HealthStatus      = $disk.HealthStatus
                SizeGB            = $disk.SizeGB
                BusType           = $disk.BusType
            }
            $dh.HealthSummary.TotalDisks++
            switch ($disk.HealthStatus) {
                "Healthy"   { $dh.HealthSummary.HealthyDisks++ }
                "Warning"   { $dh.HealthSummary.WarningDisks++;   $dh.HealthSummary.ActionRequired = $true }
                "Unhealthy" { $dh.HealthSummary.UnhealthyDisks++; $dh.HealthSummary.ActionRequired = $true }
                default     { $dh.HealthSummary.WarningDisks++;   $dh.HealthSummary.ActionRequired = $true }
            }
        }
    } else {
        Stop-Job -Job $job -ErrorAction SilentlyContinue
        $dh.Errors += "Get-PhysicalDisk timed out"
    }
    Remove-Job -Job $job -Force -ErrorAction SilentlyContinue

    if ($dh.PhysicalDisks.Count -eq 0) {
        $wmiDisks = Get-WmiObject -Class Win32_DiskDrive
        foreach ($d in $wmiDisks) {
            $dh.PhysicalDisks += @{
                FriendlyName      = $d.Model
                SerialNumber      = $d.SerialNumber
                MediaType         = if ($d.Model -match "SSD|NVMe|Solid") { "SSD" } else { "HDD (WMI fallback)" }
                OperationalStatus = $d.Status
                HealthStatus      = if ($d.Status -eq "OK") { "Healthy (WMI)" } else { $d.Status }
                SizeGB            = [math]::Round($d.Size / 1GB, 1)
                BusType           = $d.InterfaceType
            }
            $dh.HealthSummary.TotalDisks++
            if ($d.Status -eq "OK") { $dh.HealthSummary.HealthyDisks++ }
            else { $dh.HealthSummary.WarningDisks++; $dh.HealthSummary.ActionRequired = $true }
        }
    }

    try {
        $vols = Get-Volume | Where-Object { $_.DriveLetter -ne $null }
        foreach ($v in $vols) {
            $dh.Volumes += @{
                DriveLetter  = [string]$v.DriveLetter
                FileSystem   = $v.FileSystemType
                Label        = $v.FileSystemLabel
                SizeGB       = [math]::Round($v.Size          / 1GB, 1)
                FreeGB       = [math]::Round($v.SizeRemaining / 1GB, 1)
                HealthStatus = $v.HealthStatus
                DriveType    = $v.DriveType
            }
        }
    } catch { $dh.Errors += "Volumes: $($_.Exception.Message)" }

    $Report.DiskHealth = $dh
} catch {
    $Report.Errors += "DiskHealth section: $($_.Exception.Message)"
}

# ---------------------------------------------------------------------------
# 4. Windows Updates
# ---------------------------------------------------------------------------
Write-Host "  [4/5] Windows updates..."
try {
    $wu = @{ InstalledUpdates=@(); FailedUpdates=@(); PendingReboot=$false; Errors=@() }

    try {
        $hotfixes = Get-HotFix | Sort-Object InstalledOn -Descending | Select-Object -First 20
        foreach ($h in $hotfixes) {
            $wu.InstalledUpdates += @{
                HotFixID    = $h.HotFixID
                Description = $h.Description
                InstalledOn = if ($h.InstalledOn) { $h.InstalledOn.ToString("yyyy-MM-dd") } else { $null }
                InstalledBy = $h.InstalledBy
            }
        }
    } catch { $wu.Errors += "HotFix: $($_.Exception.Message)" }

    try {
        $session = New-Object -ComObject Microsoft.Update.Session
        $searcher = $session.CreateUpdateSearcher()
        $history = $searcher.GetTotalHistoryCount()
        if ($history -gt 0) {
            $results = $searcher.QueryHistory(0, [math]::Min($history, 50))
            foreach ($r in $results) {
                if ($r.ResultCode -in @(4,5,6)) {
                    $wu.FailedUpdates += @{
                        Title       = $r.Title
                        Date        = $r.Date.ToString("yyyy-MM-dd")
                        ResultCode  = $r.ResultCode
                    }
                }
            }
        }
    } catch { $wu.Errors += "WU COM: $($_.Exception.Message)" }

    try {
        $wuReboot = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired"
        $cbsReboot = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending"
        $wu.PendingReboot = (Test-Path $wuReboot) -or (Test-Path $cbsReboot)
    } catch { }

    $Report.WindowsUpdates = $wu
} catch {
    $Report.Errors += "WindowsUpdates section: $($_.Exception.Message)"
}

# ---------------------------------------------------------------------------
# 5. Network diagnostics (adapters, DNS, traceroute 45s, connections, firewall)
# ---------------------------------------------------------------------------
Write-Host "  [5/5] Network diagnostics (up to 60s for traceroute)..."
try {
    $net = @{
        Adapters    = @()
        DnsProbes   = @()
        Traceroute  = @{ Target="8.8.8.8"; Hops=@(); Completed=$false; TimedOut=$false }
        Connections = @()
        SmbStatus   = @{ FilePrinterSharingRunning=$false; MappedDrives=@() }
        Firewall    = @{ Profiles=@(); RecentBlocks=@(); BlockLogError=$null }
        Errors      = @()
    }

    try {
        $allAdapters = Get-NetAdapter
        foreach ($a in $allAdapters) {
            $ipConfig = Get-NetIPConfiguration -InterfaceIndex $a.InterfaceIndex
            $stats    = Get-NetAdapterStatistics -Name $a.Name
            $dnsAddrs = (Get-DnsClientServerAddress -InterfaceIndex $a.InterfaceIndex -AddressFamily IPv4).ServerAddresses
            $isWifi   = ($a.MediaType -like "*802.11*") -or ($a.InterfaceDescription -match "Wi-Fi|Wireless|WiFi|802\.11|WLAN")

            $entry = @{
                Name           = $a.Name
                Description    = $a.InterfaceDescription
                Type           = if ($isWifi) { "WiFi" } else { "Ethernet" }
                Status         = [string]$a.Status
                MacAddress     = $a.MacAddress
                LinkSpeedMbps  = Get-LinkSpeedMbps $a.LinkSpeed
                IPv4Address    = ($ipConfig.IPv4Address     | Select-Object -First 1 -ExpandProperty IPAddress)
                PrefixLength   = ($ipConfig.IPv4Address     | Select-Object -First 1 -ExpandProperty PrefixLength)
                DefaultGateway = ($ipConfig.IPv4DefaultGateway | Select-Object -First 1 -ExpandProperty NextHop)
                DNSServers     = if ($dnsAddrs) { @($dnsAddrs) } else { @() }
                BytesSent      = if ($stats) { $stats.SentBytes }     else { $null }
                BytesReceived  = if ($stats) { $stats.ReceivedBytes } else { $null }
                InErrors       = if ($stats) { $stats.ReceivedErrors } else { $null }
                OutErrors      = if ($stats) { $stats.OutboundErrors } else { $null }
                InDiscards     = if ($stats) { $stats.ReceivedDiscardedPackets } else { $null }
                WiFi           = $null
            }

            if ($isWifi -and $a.Status -eq "Up") {
                try {
                    $wlanLines = & netsh wlan show interfaces 2>$null
                    if ($wlanLines) {
                        $ssidLine    = $wlanLines | Select-String "^\s+SSID\s+:"           | Select-Object -First 1
                        $signalLine  = $wlanLines | Select-String "^\s+Signal\s+:"         | Select-Object -First 1
                        $authLine    = $wlanLines | Select-String "^\s+Authentication\s+:" | Select-Object -First 1
                        $radioLine   = $wlanLines | Select-String "^\s+Radio type\s+:"     | Select-Object -First 1
                        $channelLine = $wlanLines | Select-String "^\s+Channel\s+:"        | Select-Object -First 1
                        $bssidLine   = $wlanLines | Select-String "^\s+BSSID\s+:"          | Select-Object -First 1

                        $signal = if ($signalLine) { ($signalLine -replace ".*:\s*","" -replace "%","").Trim() } else { $null }
                        $chan   = if ($channelLine) { ($channelLine -replace ".*:\s*","").Trim() } else { $null }

                        $entry.WiFi = @{
                            SSID           = if ($ssidLine)   { ($ssidLine   -replace ".*:\s*","").Trim() } else { $null }
                            BSSID          = if ($bssidLine)  { ($bssidLine  -replace ".*:\s*","").Trim() } else { $null }
                            SignalPercent  = if ($signal)     { [int]$signal } else { $null }
                            Authentication = if ($authLine)   { ($authLine   -replace ".*:\s*","").Trim() } else { $null }
                            RadioType      = if ($radioLine)  { ($radioLine  -replace ".*:\s*","").Trim() } else { $null }
                            Channel        = if ($chan)        { [int]$chan }  else { $null }
                        }
                    }
                } catch { $net.Errors += "WiFi details: $($_.Exception.Message)" }
            }
            $net.Adapters += $entry
        }
    } catch { $net.Errors += "Adapters: $($_.Exception.Message)" }

    try {
        $configuredDns = ($net.Adapters |
            Where-Object { $_.DNSServers.Count -gt 0 -and $_.Status -eq "Up" } |
            Select-Object -First 1).DNSServers | Select-Object -First 1

        foreach ($target in @("google.com","github.com","cloudflare.com")) {
            $probe = @{ Host=$target; Resolved=$false; IP=$null; LatencyMs=$null; RecordType=$null; Error=$null; IsServerProbe=$false }
            try {
                $sw = [System.Diagnostics.Stopwatch]::StartNew()
                $dns = Resolve-DnsName -Name $target -ErrorAction Stop
                $sw.Stop()
                $aRec = $dns | Where-Object { $_.Type -eq "A" } | Select-Object -First 1
                $probe.Resolved  = $true
                $probe.IP        = if ($aRec) { $aRec.IPAddress } else { ($dns | Select-Object -First 1 -ExpandProperty IPAddress) }
                $probe.LatencyMs = $sw.ElapsedMilliseconds
                $probe.RecordType = ($dns | Select-Object -First 1 -ExpandProperty Type)
            } catch { $probe.Error = $_.Exception.Message }
            $net.DnsProbes += $probe
        }

        foreach ($srv in @("8.8.8.8")) {
            $p = @{ Host=$srv; Resolved=$false; IP=$null; LatencyMs=$null; RecordType=$null; Error=$null; IsServerProbe=$true }
            try {
                $sw = [System.Diagnostics.Stopwatch]::StartNew()
                $dns = Resolve-DnsName -Name "google.com" -Server $srv -ErrorAction Stop
                $sw.Stop()
                $p.Resolved  = $true
                $p.IP        = ($dns | Where-Object { $_.Type -eq "A" } | Select-Object -First 1 -ExpandProperty IPAddress)
                $p.LatencyMs = $sw.ElapsedMilliseconds
            } catch { $p.Error = $_.Exception.Message }
            $net.DnsProbes += $p
        }

        if ($configuredDns) {
            $p = @{ Host=$configuredDns; Resolved=$false; IP=$null; LatencyMs=$null; RecordType=$null; Error=$null; IsServerProbe=$true }
            try {
                $sw = [System.Diagnostics.Stopwatch]::StartNew()
                $dns = Resolve-DnsName -Name "google.com" -Server $configuredDns -ErrorAction Stop
                $sw.Stop()
                $p.Resolved  = $true
                $p.IP        = ($dns | Where-Object { $_.Type -eq "A" } | Select-Object -First 1 -ExpandProperty IPAddress)
                $p.LatencyMs = $sw.ElapsedMilliseconds
            } catch { $p.Error = $_.Exception.Message }
            $net.DnsProbes += $p
        }
    } catch { $net.Errors += "DnsProbes: $($_.Exception.Message)" }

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
                            if ($ping) { $hopEntry.LatencyMs = $ping.ResponseTime; $hopEntry.Reachable = $true }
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
            $cleanHops = @()
            foreach ($h in @($hopData)) {
                if (-not $h) { continue }
                $cleanHops += @{ Hop=$h.Hop; IP=$h.IP; LatencyMs=$h.LatencyMs; Reachable=$h.Reachable }
            }
            $net.Traceroute.Hops      = $cleanHops
            $net.Traceroute.Completed = $true
        } else {
            Stop-Job -Job $job -ErrorAction SilentlyContinue
            $net.Traceroute.TimedOut = $true
            $net.Errors += "Traceroute timed out after 45 seconds"
        }
        Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
    } catch { $net.Errors += "Traceroute: $($_.Exception.Message)" }

    try {
        $conns = Get-NetTCPConnection -State Established | Select-Object -First 20
        foreach ($c in $conns) {
            $procName = $null
            if ($c.OwningProcess -gt 0) {
                $proc = Get-Process -Id $c.OwningProcess
                if ($proc) { $procName = $proc.ProcessName }
            }
            $net.Connections += @{
                LocalPort   = $c.LocalPort
                RemoteIP    = $c.RemoteAddress
                RemotePort  = $c.RemotePort
                State       = [string]$c.State
                ProcessName = $procName
                ProcessId   = $c.OwningProcess
            }
        }
    } catch { $net.Errors += "Connections: $($_.Exception.Message)" }

    try {
        $lanman = Get-Service -Name "LanmanServer"
        $net.SmbStatus.FilePrinterSharingRunning = ($lanman -and $lanman.Status -eq "Running")
    } catch { $net.Errors += "LanmanServer: $($_.Exception.Message)" }

    try {
        $mapped = Get-WmiObject -Class Win32_MappedLogicalDisk
        foreach ($drive in $mapped) {
            $net.SmbStatus.MappedDrives += @{
                DriveLetter    = $drive.DeviceID
                UNCPath        = $drive.ProviderName
                Status         = $drive.Status
                SessionPresent = ($drive.SessionID -ne $null)
            }
        }
    } catch { $net.Errors += "MappedDrives: $($_.Exception.Message)" }

    try {
        $profiles = Get-NetFirewallProfile
        foreach ($p in $profiles) {
            $net.Firewall.Profiles += @{
                Name                  = $p.Name
                Enabled               = [bool]$p.Enabled
                DefaultInboundAction  = [string]$p.DefaultInboundAction
                DefaultOutboundAction = [string]$p.DefaultOutboundAction
                LogFileName           = $p.LogFileName
                LogMaxSizeKilobytes   = $p.LogMaxSizeKilobytes
                LogBlocked            = [bool]$p.LogBlocked
            }
        }
    } catch { $net.Errors += "FirewallProfiles: $($_.Exception.Message)" }

    try {
        $cutoff = (Get-Date).AddHours(-1)
        $blocks = Get-WinEvent -FilterHashtable @{ LogName="Security"; Id=5157; StartTime=$cutoff } -MaxEvents 20 -ErrorAction Stop
        foreach ($block in $blocks) {
            $msg = $block.Message
            $net.Firewall.RecentBlocks += @{
                TimeCreated = $block.TimeCreated.ToString("yyyy-MM-dd HH:mm:ss")
                SourceIP    = if ($msg -match "Source Address:\s+(\S+)")      { $matches[1] } else { $null }
                DestIP      = if ($msg -match "Destination Address:\s+(\S+)") { $matches[1] } else { $null }
                SourcePort  = if ($msg -match "Source Port:\s+(\S+)")         { $matches[1] } else { $null }
                DestPort    = if ($msg -match "Destination Port:\s+(\S+)")    { $matches[1] } else { $null }
                Protocol    = if ($msg -match "Protocol:\s+(\S+)")            { $matches[1] } else { $null }
            }
        }
    } catch { $net.Firewall.BlockLogError = $_.Exception.Message }

    $Report.Network = $net
} catch {
    $Report.Errors += "Network section: $($_.Exception.Message)"
}

# ---------------------------------------------------------------------------
# Save to Desktop
# ---------------------------------------------------------------------------
$timestamp  = (Get-Date).ToString("yyyyMMdd-HHmm")
$fileName   = "diag-$($env:COMPUTERNAME)-$timestamp.json"
$desktopPath = [System.Environment]::GetFolderPath("Desktop")
$outputPath  = Join-Path $desktopPath $fileName

$json = $Report | ConvertTo-Json -Depth 10
$json | Out-File -FilePath $outputPath -Encoding UTF8

Write-Host ""
Write-Host "========================================"
Write-Host "  Done!"
Write-Host "========================================"
Write-Host ""
Write-Host "Report saved to your Desktop:"
Write-Host "  $fileName"
Write-Host ""
Write-Host "Please send this file to your IT support technician."
Write-Host "No information has been uploaded - the file is only on this PC."
Write-Host ""
