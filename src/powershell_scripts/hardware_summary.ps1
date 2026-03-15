<#
.SYNOPSIS
    Hardware summary for remote support session opener.
.DESCRIPTION
    Returns CPU, RAM, disk, and OS information as JSON.
    Designed as the first tool called at the start of any remote support session.
    Uses WMI only  -  no third-party tools required.
#>

param(
    [switch]$IncludeSerialNumbers,
    [switch]$JsonOutput
)

$Results = @{
    ComputerName = $env:COMPUTERNAME
    CPU          = @{}
    RAM          = @{}
    Disks        = @()
    OS           = @{}
    LastBootTime = ""
    Errors       = @()
}

# CPU
try {
    $cpu = Get-WmiObject -Class Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cpu) {
        $Results.CPU = @{
            Name              = $cpu.Name.Trim()
            Cores             = $cpu.NumberOfCores
            LogicalProcessors = $cpu.NumberOfLogicalProcessors
            MaxClockSpeedMHz  = $cpu.MaxClockSpeed
        }
    }
} catch {
    $Results.Errors += "CPU: $($_.Exception.Message)"
}

# OS + RAM
try {
    $os = Get-WmiObject -Class Win32_OperatingSystem -ErrorAction SilentlyContinue
    if ($os) {
        $totalMB  = $os.TotalVisibleMemorySize
        $freeMB   = $os.FreePhysicalMemory
        $usedMB   = $totalMB - $freeMB
        $Results.RAM = @{
            TotalGB       = [math]::Round($totalMB / 1024 / 1024, 1)
            AvailableGB   = [math]::Round($freeMB  / 1024 / 1024, 1)
            UsedGB        = [math]::Round($usedMB  / 1024 / 1024, 1)
            UsagePercent  = [math]::Round(($usedMB / $totalMB) * 100, 1)
        }
        $Results.LastBootTime = $os.ConvertToDateTime($os.LastBootUpTime).ToString("yyyy-MM-dd HH:mm:ss")
        $Results.OS = @{
            Caption      = $os.Caption
            Version      = $os.Version
            BuildNumber  = $os.BuildNumber
            Architecture = $os.OSArchitecture
        }
    }
} catch {
    $Results.Errors += "OS/RAM: $($_.Exception.Message)"
}

# Physical memory modules (slot count + speed)
try {
    $modules = Get-WmiObject -Class Win32_PhysicalMemory -ErrorAction SilentlyContinue
    if ($modules) {
        $Results.RAM.Modules     = @($modules).Count
        $Results.RAM.SpeedMHz    = ($modules | Select-Object -First 1).Speed
        $Results.RAM.FormFactor  = ($modules | Select-Object -First 1).FormFactor
        if ($IncludeSerialNumbers) {
            $Results.RAM.ModuleSerials = @($modules | ForEach-Object { $_.SerialNumber })
        }
    }
} catch {
    $Results.Errors += "RAM modules: $($_.Exception.Message)"
}

# System serial / make / model
if ($IncludeSerialNumbers) {
    try {
        $sys = Get-WmiObject -Class Win32_ComputerSystem -ErrorAction SilentlyContinue
        $bios = Get-WmiObject -Class Win32_BIOS -ErrorAction SilentlyContinue
        if ($sys) {
            $Results.Make  = $sys.Manufacturer
            $Results.Model = $sys.Model
        }
        if ($bios) {
            $Results.SerialNumber = $bios.SerialNumber
        }
    } catch {
        $Results.Errors += "Serial/Model: $($_.Exception.Message)"
    }
} else {
    try {
        $sys = Get-WmiObject -Class Win32_ComputerSystem -ErrorAction SilentlyContinue
        if ($sys) {
            $Results.Make  = $sys.Manufacturer
            $Results.Model = $sys.Model
        }
    } catch {
        $Results.Errors += "Make/Model: $($_.Exception.Message)"
    }
}

# Fixed logical disks
try {
    $disks = Get-WmiObject -Class Win32_LogicalDisk -Filter "DriveType=3" -ErrorAction SilentlyContinue
    foreach ($disk in $disks) {
        $totalGB = [math]::Round($disk.Size      / 1GB, 1)
        $freeGB  = [math]::Round($disk.FreeSpace / 1GB, 1)
        $usedGB  = [math]::Round(($disk.Size - $disk.FreeSpace) / 1GB, 1)
        $pct     = if ($disk.Size -gt 0) { [math]::Round((($disk.Size - $disk.FreeSpace) / $disk.Size) * 100, 1) } else { 0 }
        $Results.Disks += @{
            DriveLetter  = $disk.DeviceID
            Label        = $disk.VolumeName
            TotalGB      = $totalGB
            FreeGB       = $freeGB
            UsedGB       = $usedGB
            UsagePercent = $pct
        }
    }
} catch {
    $Results.Errors += "Disks: $($_.Exception.Message)"
}

$Results | ConvertTo-Json -Depth 10
