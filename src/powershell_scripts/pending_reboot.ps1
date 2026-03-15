<#
.SYNOPSIS
    Check all standard Windows registry keys that signal a pending reboot.
.DESCRIPTION
    Returns true/false and which specific registry triggers are set.
    Checks CBS, Windows Update, PendingFileRenameOperations, UpdateExeVolatile,
    and SCCM/ConfigMgr. Use before software installation or maintenance to avoid
    silent failures caused by a system in mid-update state.
    Does NOT require admin rights  -  all keys are readable by standard users.
#>

param(
    [switch]$JsonOutput
)

$Results = @{
    PendingReboot = $false
    Triggers      = @()
    Errors        = @()
}

# 1. CBS (Component Based Servicing)  -  Windows components/features update
try {
    $key = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending"
    if (Test-Path $key -ErrorAction SilentlyContinue) {
        $Results.PendingReboot = $true
        $Results.Triggers += "CBS RebootPending  -  Windows component update requires reboot to complete"
    }
} catch {
    $Results.Errors += "CBS check: $($_.Exception.Message)"
}

# 2. Windows Update  -  update downloaded and installed, needs reboot
try {
    $key = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired"
    if (Test-Path $key -ErrorAction SilentlyContinue) {
        $Results.PendingReboot = $true
        $Results.Triggers += "Windows Update RebootRequired  -  update installed, reboot needed to apply"
    }
} catch {
    $Results.Errors += "Windows Update check: $($_.Exception.Message)"
}

# 3. PendingFileRenameOperations  -  files locked for rename/delete on next boot
try {
    $pfro = Get-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager" `
        -Name "PendingFileRenameOperations" -ErrorAction SilentlyContinue
    if ($pfro -and $pfro.PendingFileRenameOperations -and $pfro.PendingFileRenameOperations.Count -gt 0) {
        $Results.PendingReboot = $true
        $Results.Triggers += "PendingFileRenameOperations  -  files are queued for rename or deletion at next boot (common after software install/uninstall)"
    }
} catch {
    $Results.Errors += "PFRO check: $($_.Exception.Message)"
}

# 4. UpdateExeVolatile  -  Windows Update installer running or requires reboot
try {
    $uev = Get-ItemProperty -Path "HKLM:\SOFTWARE\Microsoft\Updates" `
        -Name "UpdateExeVolatile" -ErrorAction SilentlyContinue
    if ($uev -and $uev.UpdateExeVolatile -ne 0) {
        $Results.PendingReboot = $true
        $Results.Triggers += "UpdateExeVolatile  -  Windows Update installer has flagged a required reboot"
    }
} catch {
    # Key may not exist on all systems  -  not an error
}

# 5. SCCM / Configuration Manager (enterprise managed PCs)
try {
    $key = "HKLM:\SOFTWARE\Microsoft\SMS\Mobile Client\Reboot Management\RebootData"
    if (Test-Path $key -ErrorAction SilentlyContinue) {
        $Results.PendingReboot = $true
        $Results.Triggers += "SCCM/ConfigMgr  -  managed reboot is pending (IT policy may have scheduled this)"
    }
} catch {
    # Not present on non-SCCM machines  -  not an error
}

$Results | ConvertTo-Json -Depth 5
