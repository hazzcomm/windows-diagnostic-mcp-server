import { runPowerShellScript } from '../utils.js';
import * as fs from 'fs';
import * as path from 'path';
import { fileURLToPath } from 'url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const SCRIPT_PATH = path.resolve(__dirname, '../powershell_scripts/disk_health.ps1');
const SCRIPT = fs.readFileSync(SCRIPT_PATH, 'utf-8');

export async function getDiskHealth(args: { includeParts?: boolean } = {}) {
    const params: Record<string, boolean> = {};
    if (args.includeParts) params.IncludeParts = true;

    const result = await runPowerShellScript(SCRIPT, params) as any;

    const diskLines = (result.PhysicalDisks || []).map((d: any) => {
        const icon = d.HealthStatus === 'Healthy' || d.HealthStatus?.startsWith('Healthy')
            ? '✅' : d.HealthStatus === 'Warning' ? '⚠️' : '❌';
        return `- ${icon} **${d.FriendlyName}** (${d.MediaType}, ${d.SizeGB} GB, ${d.BusType}) — Health: **${d.HealthStatus}**, Status: ${d.OperationalStatus}`;
    }).join('\n');

    const volLines = (result.Volumes || []).map((v: any) => {
        const used = v.SizeGB > 0 ? Math.round(((v.SizeGB - v.FreeGB) / v.SizeGB) * 100) : 0;
        const warn = used >= 90 ? ' ⚠️ FULL' : used >= 75 ? ' ⚠️ nearly full' : '';
        return `- **${v.DriveLetter}:** ${v.Label || ''} — ${v.SizeGB} GB total, ${v.FreeGB} GB free (${used}% used)${warn} [${v.HealthStatus}]`;
    }).join('\n');

    const summary = result.HealthSummary || {};
    const alertMsg = summary.ActionRequired
        ? `\n⚠️ **ACTION REQUIRED** — ${summary.WarningDisks || 0} drive(s) Warning, ${summary.UnhealthyDisks || 0} Unhealthy. Advise client to back up data immediately and plan drive replacement.`
        : '\n✅ All drives report Healthy status.';

    const lines: string[] = [
        `# Disk Health Report`,
        alertMsg,
        '',
        `## Physical Disks (${summary.TotalDisks || 0} found)`,
        diskLines || '- No physical disk data returned (Storage cmdlets may be unavailable — WMI fallback used)',
    ];

    if (volLines) {
        lines.push('', `## Volumes`, volLines);
    }

    if (result.Errors?.length) {
        lines.push('', `## Errors`, ...result.Errors.map((e: string) => `- ${e}`));
    }

    return {
        content: [{ type: 'text', text: lines.join('\n') }],
    };
}
