import { runPowerShellScript } from '../utils.js';
import * as fs from 'fs';
import * as path from 'path';
import { fileURLToPath } from 'url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const SCRIPT_PATH = path.resolve(__dirname, '../powershell_scripts/network_status.ps1');
const SCRIPT = fs.readFileSync(SCRIPT_PATH, 'utf-8');

export async function getNetworkStatus(args: {
    pingTarget?: string;
    dnsTestHost?: string;
    includeAllAdapters?: boolean;
} = {}) {
    const params: Record<string, string | boolean> = {};
    if (args.pingTarget)         params.PingTarget          = args.pingTarget;
    if (args.dnsTestHost)        params.DnsTestHost         = args.dnsTestHost;
    if (args.includeAllAdapters) params.IncludeAllAdapters  = true;

    const result = await runPowerShellScript(SCRIPT, params) as any;

    // Derive plain-English diagnosis from raw boolean fields — not from the script
    const dnsOk     = result.DnsResolution?.Resolved === true;
    const internetOk = result.InternetReachable === true;
    const gatewayOk  = result.GatewayReachable  === true;
    const hasAdapter = (result.Adapters || []).length > 0;

    const diagnosis = dnsOk       ? 'Internet connectivity working normally'
        : internetOk              ? 'IP connectivity OK but DNS resolution failed — check DNS server settings (try 8.8.8.8)'
        : gatewayOk               ? 'Local network OK but no internet — check router/modem or contact ISP'
        : hasAdapter              ? 'Adapter found but cannot reach default gateway — check network cable or WiFi connection'
        :                           'No active network adapters found — check physical connection';

    const adapterLines = (result.Adapters || []).map((a: any) => {
        const dns = a.DNSServers?.length ? ` | DNS: ${a.DNSServers.join(', ')}` : '';
        return `- **${a.Name}** (${a.Description}): ${a.IPv4Address || 'no IP'} | GW: ${a.DefaultGateway || 'none'} | ${a.LinkSpeedMbps} Mbps | MAC: ${a.MacAddress}${dns}`;
    }).join('\n');

    const gwIcon  = gatewayOk  ? '✅' : '❌';
    const netIcon = internetOk ? '✅' : '❌';
    const dnsIcon = dnsOk      ? '✅' : '❌';

    const gwText  = gatewayOk
        ? `reachable (${result.GatewayPingMs}ms avg)`
        : 'unreachable';
    const netText = internetOk
        ? `${result.InternetPingMs}ms avg`
        : 'failed';
    const dnsText = dnsOk
        ? `resolved → ${result.DnsResolution.IP}`
        : `failed — ${result.DnsResolution?.Error || 'no response'}`;

    const lines: string[] = [
        `# Network Status`,
        `**Diagnosis**: ${diagnosis}`,
        '',
        `## Connectivity Tests`,
        `- ${gwIcon} **Default Gateway**: ${gwText}`,
        `- ${netIcon} **Internet Ping** (${args.pingTarget || '8.8.8.8'}): ${netText}`,
        `- ${dnsIcon} **DNS** (${result.DnsResolution?.Host || args.dnsTestHost || 'google.com'}): ${dnsText}`,
        '',
        `## Active Adapters`,
        adapterLines || '- No active adapters found',
    ];

    if (result.Errors?.length) {
        lines.push('', `## Errors`, ...result.Errors.map((e: string) => `- ${e}`));
    }

    return {
        content: [{ type: 'text', text: lines.join('\n') }],
    };
}
