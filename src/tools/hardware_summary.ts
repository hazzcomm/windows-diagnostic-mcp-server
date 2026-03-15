import { runPowerShellScript } from '../utils.js';
import * as fs from 'fs';
import * as path from 'path';
import { fileURLToPath } from 'url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const SCRIPT_PATH = path.resolve(__dirname, '../powershell_scripts/hardware_summary.ps1');
const SCRIPT = fs.readFileSync(SCRIPT_PATH, 'utf-8');

export async function getHardwareSummary(args: { includeSerialNumbers?: boolean } = {}) {
    const params: Record<string, boolean> = {};
    if (args.includeSerialNumbers) params.IncludeSerialNumbers = true;

    const result = await runPowerShellScript(SCRIPT, params) as any;

    const diskLines = (result.Disks || []).map((d: any) => {
        const label = d.Label ? ` (${d.Label})` : '';
        const warn  = d.UsagePercent >= 90 ? ' ⚠️ FULL' : d.UsagePercent >= 75 ? ' ⚠️ nearly full' : '';
        return `- **${d.DriveLetter}**${label}: ${d.TotalGB} GB total, ${d.FreeGB} GB free (${d.UsagePercent}% used)${warn}`;
    }).join('\n');

    const ramWarn = result.RAM?.UsagePercent >= 85 ? ' ⚠️ high usage' : '';

    const lines: string[] = [
        `# Hardware Summary — ${result.ComputerName}`,
        '',
        `## System`,
        `- **Make/Model**: ${result.Make || 'Unknown'} ${result.Model || ''}`,
        `- **OS**: ${result.OS?.Caption || 'Unknown'} (Build ${result.OS?.BuildNumber || '?'}, ${result.OS?.Architecture || ''})`,
        `- **Last Boot**: ${result.LastBootTime || 'Unknown'}`,
        '',
        `## CPU`,
        `- **Model**: ${result.CPU?.Name || 'Unknown'}`,
        `- **Cores / Threads**: ${result.CPU?.Cores ?? '?'} cores / ${result.CPU?.LogicalProcessors ?? '?'} logical processors`,
        `- **Max Clock**: ${result.CPU?.MaxClockSpeedMHz ?? '?'} MHz`,
        '',
        `## RAM`,
        `- **Total**: ${result.RAM?.TotalGB ?? '?'} GB`,
        `- **Available**: ${result.RAM?.AvailableGB ?? '?'} GB (${result.RAM?.UsagePercent ?? '?'}% in use)${ramWarn}`,
        result.RAM?.Modules ? `- **Modules**: ${result.RAM.Modules} slot(s) @ ${result.RAM.SpeedMHz ?? '?'} MHz` : '',
        '',
        `## Drives`,
        diskLines || '- No fixed drives detected',
    ];

    if (args.includeSerialNumbers && result.SerialNumber) {
        lines.push('', `## Serial Numbers`, `- **System Serial**: ${result.SerialNumber}`);
    }

    if (result.Errors?.length) {
        lines.push('', `## Errors`, ...result.Errors.map((e: string) => `- ${e}`));
    }

    return {
        content: [{ type: 'text', text: lines.filter((l: string) => l !== null).join('\n') }],
    };
}
