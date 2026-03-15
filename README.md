# Windows Diagnostics MCP Server

A Model Context Protocol (MCP) server that gives AI agents comprehensive Windows diagnostic capabilities for remote support, system analysis, and troubleshooting. Agents can interrogate event logs, crash data, hardware, disk health, network stack, Windows Update history, and the registry — without TeamViewer or manual log review.

![screenshot of MCP use in Claude Desktop](<Windows Diagnostic MCP in Claude Desktop.png>)

---

## Tools

### Remote Support Tools

These tools are designed to be called in sequence at the start of a remote support session. Each returns structured raw data; all interpretation logic lives in the tool description so the AI agent can reason about it correctly.

| Tool | Purpose | Admin? |
|------|---------|--------|
| `get_hardware_summary` | **Session opener.** CPU, RAM, disk usage, OS version, make/model, last boot time. Call this first. | No |
| `get_disk_health` | Physical drive SMART health via `Get-PhysicalDisk` + WMI fallback. 30s background job timeout. | No |
| `get_network_status` | Quick connectivity triage — adapter, gateway ping, internet ping, DNS resolution. | No |
| `get_network_diagnostics` | Deep fault-finding: adapters/WiFi signal/auth, DNS latency probes, traceroute (8 hops), active TCP connections, SMB/mapped drives, firewall profiles + recent blocks. | Partial* |
| `get_windows_updates` | Last 20 installed patches, failed updates (WU COM session), pending reboot flag. | No |
| `get_pending_reboot` | Checks all 5 standard reboot-pending registry keys (CBS, WU, PFRO, UpdateExeVolatile, SCCM). | No |

*Firewall block log (Event ID 5157) requires admin; all other network diagnostics run as standard user.

**Suggested session sequence:**
```
get_hardware_summary → get_pending_reboot → get_disk_health →
get_windows_updates → get_network_status → get_network_diagnostics (if network issue)
```

### System Diagnostic Tools

| Tool | Purpose |
|------|---------|
| `get_system_diagnostics` | Comprehensive event log report — crashes, BSODs, shutdowns, application errors. |
| `get_shutdown_events` | Shutdown and reboot events from the System log. |
| `get_bsod_events` | Blue Screen of Death events (Kernel-Power 41, BugCheck 1001). |
| `get_system_uptime` | Current uptime and last boot time. |
| `analyze_system_stability` | Stability scoring with actionable recommendations based on event history. |

### Registry Diagnostic Tools

| Tool | Purpose |
|------|---------|
| `search_registry` | Search the registry by keyword. |
| `analyze_startup_programs` | Audit startup entries for suspicious or orphaned items. |
| `scan_system_components` | Scan services, drivers, and uninstall entries for issues. |
| `find_orphaned_entries` | Find registry entries pointing to non-existent files. |
| `get_registry_health` | Overall registry health assessment. |
| `scan_security_risks` | Scan registry for potential security risks. |

---

## Standalone Collector (for remote clients)

If you need diagnostics from a client machine that doesn't have the MCP server installed, use the standalone collector. The client runs one file and emails you the result.

**`collect-diagnostics.bat`** — double-click launcher (handles execution policy automatically)
**`collect-diagnostics.ps1`** — the collector script (do not run directly on non-technical machines)

**Workflow:**
1. Send the client both files (zip them together)
2. Client double-clicks `collect-diagnostics.bat`
3. A window runs for ~60 seconds showing progress
4. A JSON report file appears on their Desktop: `diag-PCNAME-YYYYMMDD-HHMM.json`
5. Client emails the file to you
6. Drop the file contents into Claude: *"Here's the diagnostic from [client] — what's wrong?"*

The collector runs all six remote support diagnostics and combines them into a single JSON blob. Nothing is uploaded — the file stays on the client's machine until they send it.

---

## Installation

### Prerequisites

- Windows 10/11 or Windows Server 2016+
- Node.js 18+
- PowerShell 5.1+ (built into Windows)
- Administrator privileges recommended for full event log and firewall log access

### Setup

```bash
git clone https://github.com/jackalterman/windows-diagnostic-mcp-server.git
cd windows-diagnostic-mcp-server
npm install
npm run build
```

### Configure Claude Desktop

Add to `%APPDATA%\Claude\claude_desktop_config.json`:

```json
{
  "mcpServers": {
    "windows-diagnostics": {
      "command": "node",
      "args": ["C:\\path\\to\\windows-diagnostic-mcp-server\\build\\index.js"],
      "env": {
        "NODE_ENV": "production"
      }
    }
  }
}
```

Run Claude Desktop as Administrator for full access to Security event log (firewall blocks) and some registry keys.

### PowerShell Execution Policy

If scripts are blocked, set the execution policy:

```powershell
Set-ExecutionPolicy -ExecutionPolicy RemoteSigned -Scope CurrentUser
```

---

## Real-World Validation

On first test run, the tools diagnosed a live **STOP 0x50 PAGE_FAULT_IN_NONPAGED_AREA** BSOD on a Surface Pro 7+. The sequence `get_hardware_summary` → `get_pending_reboot` → `get_disk_health` → `get_windows_updates` followed by event log queries for IDs 41/1001/6008/1000 identified the root cause — `BluetoothMouseThemeNotification.exe` crashing in a user-mode loop and destabilising the kernel driver — in a single pass, without TeamViewer or manual log review.

---

## Troubleshooting

**Scripts blocked by execution policy:**
```
File cannot be loaded. The file is not digitally signed.
```
Run with `-ExecutionPolicy Bypass` or set `RemoteSigned` for the current user. The `.bat` launcher handles this automatically.

**Access denied on event logs:**
Run Claude Desktop as Administrator. Security log (Event ID 5157) and some System log entries require elevation. The tools handle this gracefully — `BlockLogError` will contain the denial message rather than crashing.

**JSON parse errors:**
Never use `Write-Host` in scripts that emit JSON — it writes to stdout and corrupts the output. Use `Write-Error` for diagnostics (goes to stderr) or append to `$Results.Errors`. See `Adding New Tools.md` for details.

**`Get-PhysicalDisk` hangs:**
The disk health tool runs `Get-PhysicalDisk` inside a background job with a 30-second timeout. On virtual machines or machines with unresponsive drives it will fall back to WMI (`Win32_DiskDrive`) automatically.

**Traceroute times out:**
`get_network_diagnostics` runs the traceroute in a background job with a 45-second timeout. `Traceroute.TimedOut` will be `true` in the output; all other network data is still returned.

---

## Development

```bash
npm run build    # compile TypeScript + copy PS1 files to build/
```

See `Adding New Tools.md` for the full guide on adding new diagnostic tools, including PowerShell script patterns, background job usage, the structured-data principle, and tool description guidelines.

See `CONTRIBUTING.md` for contribution policy including AI-assisted development disclosure.

---

## Changelog

### v2.1.0 — Remote Support Tools
- Added `get_hardware_summary`, `get_disk_health`, `get_network_status`, `get_network_diagnostics`, `get_windows_updates`, `get_pending_reboot`
- Added standalone `collect-diagnostics.ps1` / `collect-diagnostics.bat` for diagnosing machines without the MCP server installed
- Improved descriptions on `get_system_diagnostics`, `analyze_system_stability`, `scan_security_risks`, `analyze_startup_programs` — WHEN/WHAT/HOW/CAVEATS pattern
- PowerShell robustness: `-ErrorAction` discipline, 30s/45s background job timeouts, WMI fallbacks, `Write-Host` warning in docs
- Added `CONTRIBUTING.md`

### v2.0.0
- Added comprehensive registry diagnostic tools
- Registry search, startup analysis, component scanning, orphaned entry detection, health assessment, security risk scanning

### v1.0.0
- Initial release: event log diagnostics, BSOD detection, stability scoring, MCP integration
