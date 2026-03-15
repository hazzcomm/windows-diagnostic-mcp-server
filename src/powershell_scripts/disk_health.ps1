<#
.SYNOPSIS
    Physical disk SMART health via Get-PhysicalDisk / Get-Volume.
.DESCRIPTION
    Returns drive health status, operational status, media type, and optionally
    volume/partition layout. Uses a 30-second background job timeout so the tool
    does not hang on failing or unresponsive drives.
    Requires Storage cmdlets (Windows 8+ / Server 2012+).
#>

param(
    [switch]$IncludeParts,
    [switch]$JsonOutput
)

$Results = @{
    PhysicalDisks = @()
    Volumes       = @()
    HealthSummary = @{
        TotalDisks     = 0
        HealthyDisks   = 0
        WarningDisks   = 0
        UnhealthyDisks = 0
        ActionRequired = $false
    }
    Errors = @()
}

# --- Physical disk SMART via background job (30s timeout) ---
try {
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
        # Receive-Job may return a single hashtable or an array.
        # Select only known keys to strip PS job metadata (PSComputerName, RunspaceId, etc.)
        foreach ($disk in @($diskData)) {
            if (-not $disk) { continue }
            $Results.PhysicalDisks += @{
                FriendlyName      = $disk.FriendlyName
                SerialNumber      = $disk.SerialNumber
                MediaType         = $disk.MediaType
                OperationalStatus = $disk.OperationalStatus
                HealthStatus      = $disk.HealthStatus
                SizeGB            = $disk.SizeGB
                BusType           = $disk.BusType
            }
            $Results.HealthSummary.TotalDisks++
            switch ($disk.HealthStatus) {
                "Healthy"   { $Results.HealthSummary.HealthyDisks++ }
                "Warning"   { $Results.HealthSummary.WarningDisks++;   $Results.HealthSummary.ActionRequired = $true }
                "Unhealthy" { $Results.HealthSummary.UnhealthyDisks++; $Results.HealthSummary.ActionRequired = $true }
                default     { $Results.HealthSummary.WarningDisks++;   $Results.HealthSummary.ActionRequired = $true }
            }
        }
    } else {
        Stop-Job -Job $job -ErrorAction SilentlyContinue
        $Results.Errors += "Get-PhysicalDisk timed out after 30 seconds  -  drive may be unresponsive or Storage cmdlets unavailable"
    }
    Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
} catch {
    $Results.Errors += "PhysicalDisk: $($_.Exception.Message)"
}

# --- Fallback: WMI disk info if Get-PhysicalDisk returned nothing ---
if ($Results.PhysicalDisks.Count -eq 0) {
    try {
        $wmiDisks = Get-WmiObject -Class Win32_DiskDrive -ErrorAction SilentlyContinue
        foreach ($d in $wmiDisks) {
            $Results.PhysicalDisks += @{
                FriendlyName      = $d.Model
                SerialNumber      = $d.SerialNumber
                MediaType         = if ($d.Model -match "SSD|NVMe|Solid") { "SSD" } else { "HDD (WMI fallback)" }
                OperationalStatus = $d.Status
                HealthStatus      = if ($d.Status -eq "OK") { "Healthy (WMI)" } else { $d.Status }
                SizeGB            = [math]::Round($d.Size / 1GB, 1)
                BusType           = $d.InterfaceType
            }
            $Results.HealthSummary.TotalDisks++
            if ($d.Status -eq "OK") {
                $Results.HealthSummary.HealthyDisks++
            } else {
                $Results.HealthSummary.WarningDisks++
                $Results.HealthSummary.ActionRequired = $true
            }
        }
    } catch {
        $Results.Errors += "WMI fallback: $($_.Exception.Message)"
    }
}

# --- Volume layout (optional) ---
if ($IncludeParts) {
    try {
        $volumes = Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter -ne $null }
        foreach ($vol in $volumes) {
            $Results.Volumes += @{
                DriveLetter  = [string]$vol.DriveLetter
                FileSystem   = $vol.FileSystemType
                Label        = $vol.FileSystemLabel
                SizeGB       = [math]::Round($vol.Size          / 1GB, 1)
                FreeGB       = [math]::Round($vol.SizeRemaining / 1GB, 1)
                HealthStatus = $vol.HealthStatus
                DriveType    = $vol.DriveType
            }
        }
    } catch {
        $Results.Errors += "Volumes: $($_.Exception.Message)"
    }
}

$Results | ConvertTo-Json -Depth 10
