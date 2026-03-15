<#
.SYNOPSIS
    Recent Windows Update history and pending reboot status.
.DESCRIPTION
    Returns the last N installed updates (KB number + date) via Get-HotFix,
    any failed updates from the Windows Update COM history, and whether a
    reboot is pending due to updates. Use when a client reports problems
    that started after an update or when verifying patch compliance.
#>

param(
    [int]$LastN                = 10,
    [switch]$CheckPending,
    [switch]$IncludeDriverUpdates,
    [switch]$JsonOutput
)

$Results = @{
    InstalledUpdates      = @()
    FailedUpdates         = @()
    PendingReboot         = $false
    PendingRebootReason   = ""
    Errors                = @()
}

# --- Installed updates via Get-HotFix (fast, no COM, works without admin) ---
try {
    $hotfixes = Get-HotFix -ErrorAction SilentlyContinue |
        Sort-Object -Property InstalledOn -Descending |
        Select-Object -First $LastN

    foreach ($fix in $hotfixes) {
        $Results.InstalledUpdates += @{
            HotFixID    = $fix.HotFixID
            Description = $fix.Description
            InstalledOn = if ($fix.InstalledOn) { $fix.InstalledOn.ToString("yyyy-MM-dd") } else { "Unknown" }
            InstalledBy = $fix.InstalledBy
        }
    }
} catch {
    $Results.Errors += "HotFix: $($_.Exception.Message)"
}

# --- Failed/error updates from Windows Update COM session (best-effort, admin helpful) ---
try {
    $Session = New-Object -ComObject "Microsoft.Update.Session" -ErrorAction SilentlyContinue
    if ($Session) {
        $Searcher      = $Session.CreateUpdateSearcher()
        $HistoryCount  = $Searcher.GetTotalHistoryCount()
        if ($HistoryCount -gt 0) {
            $History = $Searcher.QueryHistory(0, [Math]::Min($HistoryCount, 100))
            # ResultCode: 1=NotStarted 2=InProgress 3=Succeeded 4=SucceededWithErrors 5=Failed 6=Aborted
            $Failed = $History | Where-Object {
                $_.ResultCode -eq 4 -or $_.ResultCode -eq 5 -or $_.ResultCode -eq 6
            }
            foreach ($item in $Failed) {
                if (-not $IncludeDriverUpdates -and $item.Title -match "^Driver") { continue }
                $Results.FailedUpdates += @{
                    Title      = $item.Title
                    Date       = if ($item.Date) { $item.Date.ToString("yyyy-MM-dd") } else { "Unknown" }
                    ResultCode = $item.ResultCode
                }
            }
        }
    }
} catch {
    $Results.Errors += "UpdateHistory (COM): $($_.Exception.Message)"
}

# --- Pending reboot check ---
if ($CheckPending) {
    try {
        $wuKey = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired"
        $cbsKey = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending"

        if (Test-Path $wuKey -ErrorAction SilentlyContinue) {
            $Results.PendingReboot       = $true
            $Results.PendingRebootReason = "Windows Update requires a reboot to complete installation"
        } elseif (Test-Path $cbsKey -ErrorAction SilentlyContinue) {
            $Results.PendingReboot       = $true
            $Results.PendingRebootReason = "Component Based Servicing (CBS) requires a reboot"
        }
    } catch {
        $Results.Errors += "PendingReboot: $($_.Exception.Message)"
    }
}

$Results | ConvertTo-Json -Depth 10
