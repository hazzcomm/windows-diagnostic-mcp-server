import { runPowerShellScript } from '../utils.js';
import * as fs from 'fs';
import * as path from 'path';
import { fileURLToPath } from 'url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const SCRIPT_PATH = path.resolve(__dirname, '../powershell_scripts/windows_updates.ps1');
const SCRIPT = fs.readFileSync(SCRIPT_PATH, 'utf-8');

export async function getWindowsUpdates(args: {
    lastN?: number;
    checkPending?: boolean;
    includeDriverUpdates?: boolean;
} = {}) {
    const params: Record<string, string | number | boolean> = {
        LastN: args.lastN ?? 10,
    };
    // Default checkPending to true — it's cheap and nearly always useful
    if (args.checkPending !== false) params.CheckPending = true;
    if (args.includeDriverUpdates)   params.IncludeDriverUpdates = true;

    const result = await runPowerShellScript(SCRIPT, params) as any;

    const updateLines = (result.InstalledUpdates || []).map((u: any) =>
        `- **${u.HotFixID}** — ${u.Description} (${u.InstalledOn})`
    ).join('\n');

    const failedLines = (result.FailedUpdates || []).map((u: any) =>
        `- ⚠️ **${u.Title}** — failed on ${u.Date} (code ${u.ResultCode})`
    ).join('\n');

    const rebootMsg = result.PendingReboot
        ? `⚠️ **PENDING REBOOT**: ${result.PendingRebootReason}. Advise client to restart before installing software.`
        : '✅ No reboot pending from Windows Update.';

    const lines: string[] = [
        `# Windows Update Status`,
        rebootMsg,
        '',
        `## Last ${args.lastN ?? 10} Installed Updates`,
        updateLines || '- No update history found (may require admin rights, or no updates installed)',
    ];

    if (failedLines) {
        lines.push('', `## Failed Updates`, failedLines);
    }

    if (result.Errors?.length) {
        lines.push('', `## Errors`, ...result.Errors.map((e: string) => `- ${e}`));
    }

    return {
        content: [{ type: 'text', text: lines.join('\n') }],
    };
}
