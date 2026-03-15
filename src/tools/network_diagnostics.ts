import { runPowerShellScript } from '../utils.js';
import * as fs from 'fs';
import * as path from 'path';
import { fileURLToPath } from 'url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const SCRIPT_PATH = path.resolve(__dirname, '../powershell_scripts/network_diagnostics.ps1');
const SCRIPT = fs.readFileSync(SCRIPT_PATH, 'utf-8');

export async function getNetworkDiagnostics() {
    const result = await runPowerShellScript(SCRIPT, {}) as any;

    // --- Adapters ---
    const adapterLines = (result.Adapters || []).map((a: any) => {
        const status  = a.Status === 'Up' ? '🟢' : '🔴';
        const rxGB    = a.BytesReceived != null ? `${(a.BytesReceived / 1e9).toFixed(2)} GB` : 'n/a';
        const txGB    = a.BytesSent     != null ? `${(a.BytesSent     / 1e9).toFixed(2)} GB` : 'n/a';
        const errors  = (a.InErrors || 0) + (a.OutErrors || 0);
        const errStr  = errors > 0 ? ` ⚠️ ${errors} errors` : '';
        const discStr = a.InDiscards > 0 ? ` ⚠️ ${a.InDiscards} discards` : '';

        let line = `- ${status} **${a.Name}** (${a.Type}): ${a.IPv4Address || 'no IP'} | GW: ${a.DefaultGateway || 'none'} | ${a.LinkSpeedMbps} Mbps | ↓${rxGB} ↑${txGB}${errStr}${discStr}`;
        if (a.DNSServers?.length) line += `\n  DNS: ${a.DNSServers.join(', ')}`;

        if (a.WiFi) {
            const sig = a.WiFi.SignalPercent != null
                ? (a.WiFi.SignalPercent >= 70 ? '✅' : a.WiFi.SignalPercent >= 40 ? '⚠️' : '❌') + ` ${a.WiFi.SignalPercent}%`
                : 'unknown';
            line += `\n  WiFi: SSID="${a.WiFi.SSID}" | Signal: ${sig} | Auth: ${a.WiFi.Authentication || 'unknown'} | Channel: ${a.WiFi.Channel ?? 'n/a'}`;
        }
        return line;
    }).join('\n');

    // --- DNS probes ---
    const dnsLines = (result.DnsProbes || []).map((p: any) => {
        const icon  = p.Resolved ? '✅' : '❌';
        const label = p.IsServerProbe ? `DNS server (${p.Host}) query for google.com` : p.Host;
        const lat   = p.LatencyMs != null ? `${p.LatencyMs}ms` : 'n/a';
        const ip    = p.IP ? ` → ${p.IP}` : '';
        const err   = p.Error ? ` [${p.Error}]` : '';
        return `- ${icon} **${label}**: ${p.Resolved ? lat : 'failed'}${ip}${err}`;
    }).join('\n');

    // --- Traceroute ---
    let traceLines = '';
    const tr = result.Traceroute || {};
    if (tr.TimedOut) {
        traceLines = '- ⏱️ Traceroute timed out after 45 seconds — network may be severely impaired';
    } else if ((tr.Hops || []).length === 0) {
        traceLines = '- No hop data returned';
    } else {
        traceLines = (tr.Hops || []).map((h: any) => {
            const ip  = h.IP || '*';
            const lat = h.Reachable ? `${h.LatencyMs ?? '?'}ms` : 'no reply';
            return `- Hop ${h.Hop}: ${ip} — ${lat}`;
        }).join('\n');
    }

    // --- TCP connections ---
    const connLines = (result.Connections || []).length === 0
        ? '- None'
        : (result.Connections || []).map((c: any) =>
            `- **${c.ProcessName || 'unknown'}** (PID ${c.ProcessId}): :${c.LocalPort} → ${c.RemoteIP}:${c.RemotePort} [${c.State}]`
        ).join('\n');

    // --- SMB ---
    const smbStatus = result.SmbStatus || {};
    const smbIcon   = smbStatus.FilePrinterSharingRunning ? '✅' : '🔴';
    const driveLines = (smbStatus.MappedDrives || []).length === 0
        ? '- None'
        : (smbStatus.MappedDrives || []).map((d: any) => {
            const ok = d.Status === 'OK' ? '✅' : '⚠️';
            return `- ${ok} **${d.DriveLetter}** → ${d.UNCPath} (${d.Status})`;
        }).join('\n');

    // --- Firewall ---
    const fw = result.Firewall || {};
    const profileLines = (fw.Profiles || []).map((p: any) => {
        const icon = p.Enabled ? '✅' : '🔴 DISABLED';
        return `- ${icon} **${p.Name}**: inbound=${p.DefaultInboundAction}, outbound=${p.DefaultOutboundAction}, log-blocked=${p.LogBlocked}`;
    }).join('\n');

    let blockLines = '';
    if (fw.BlockLogError) {
        blockLines = `- Cannot read Security log: ${fw.BlockLogError} (requires admin or audit policy must be enabled)`;
    } else if ((fw.RecentBlocks || []).length === 0) {
        blockLines = '- No firewall blocks logged in the past hour';
    } else {
        blockLines = (fw.RecentBlocks || []).map((b: any) =>
            `- ${b.TimeCreated} | ${b.SourceIP}:${b.SourcePort} → ${b.DestIP}:${b.DestPort} (proto ${b.Protocol})`
        ).join('\n');
    }

    const lines: string[] = [
        `# Network Diagnostics`,
        '',
        `## Adapters`,
        adapterLines || '- No adapters found',
        '',
        `## DNS Probes`,
        dnsLines || '- No probe data',
        '',
        `## Traceroute → 8.8.8.8 (first 8 hops)`,
        traceLines,
        '',
        `## Active TCP Connections (ESTABLISHED, top 20)`,
        connLines,
        '',
        `## SMB / File & Printer Sharing`,
        `${smbIcon} File and Printer Sharing service: ${smbStatus.FilePrinterSharingRunning ? 'Running' : 'Stopped'}`,
        '',
        `### Mapped Drives`,
        driveLines,
        '',
        `## Windows Firewall`,
        profileLines || '- Could not read firewall profiles',
        '',
        `### Blocks (last 1 hour)`,
        blockLines,
    ];

    if (result.Errors?.length) {
        lines.push('', `## Errors`, ...result.Errors.map((e: string) => `- ${e}`));
    }

    return {
        content: [{ type: 'text', text: lines.join('\n') }],
    };
}
