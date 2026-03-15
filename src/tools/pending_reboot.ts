import { runPowerShellScript } from '../utils.js';
import * as fs from 'fs';
import * as path from 'path';
import { fileURLToPath } from 'url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const SCRIPT_PATH = path.resolve(__dirname, '../powershell_scripts/pending_reboot.ps1');
const SCRIPT = fs.readFileSync(SCRIPT_PATH, 'utf-8');

export async function getPendingReboot() {
    const result = await runPowerShellScript(SCRIPT, {}) as any;

    const icon   = result.PendingReboot ? '⚠️' : '✅';
    const status = result.PendingReboot
        ? `**REBOOT REQUIRED** — ${result.Triggers?.length || 0} trigger(s) active`
        : '**No reboot pending**';

    const triggerLines = (result.Triggers || []).map((t: string) => `- ${t}`).join('\n');

    const advice = result.PendingReboot
        ? 'Windows is waiting for a restart to finish applying changes. Installing software before rebooting can cause install failures or system instability. Ask the client to save their work and restart now before you continue.'
        : 'No pending reboot signals found. Safe to install software or make system changes.';

    const lines: string[] = [
        `# Pending Reboot Check`,
        `${icon} ${status}`,
        '',
        `## What This Means`,
        advice,
    ];

    if (triggerLines) {
        lines.push('', `## Active Triggers`, triggerLines);
    }

    if (result.Errors?.length) {
        lines.push('', `## Errors`, ...result.Errors.map((e: string) => `- ${e}`));
    }

    return {
        content: [{ type: 'text', text: lines.join('\n') }],
    };
}
