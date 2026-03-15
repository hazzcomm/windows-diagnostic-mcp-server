#!/usr/bin/env node
import { Server } from '@modelcontextprotocol/sdk/server/index.js';
import { StdioServerTransport } from '@modelcontextprotocol/sdk/server/stdio.js';
import { CallToolRequestSchema, ListToolsRequestSchema, } from '@modelcontextprotocol/sdk/types.js';
import * as diagnostics from './tools/diagnostics.js';
import * as registry from './tools/registry.js';
import * as eventViewer from './tools/event_viewer.js';
import * as apps from './tools/apps_and_processes.js';
import { hardwareMonitor } from './tools/hardware_monitor.js';
import * as driverScanner from './tools/driver_scanner.js';
import * as wmiQuery from './tools/wmi_query.js';
import * as usageGuide from './tools/usage_guide_and_administrator_check.js';
import { getHardwareSummary } from './tools/hardware_summary.js';
import { getDiskHealth } from './tools/disk_health.js';
import { getNetworkStatus } from './tools/network_status.js';
import { getWindowsUpdates } from './tools/windows_updates.js';
import { getPendingReboot } from './tools/pending_reboot.js';
import { getNetworkDiagnostics } from './tools/network_diagnostics.js';
class WindowsDiagnosticsServer {
    server;
    constructor() {
        this.server = new Server({
            name: 'windows-diagnostics',
            version: '0.1.0',
        }, {
            capabilities: {
                tools: {},
            },
        });
        this.setupToolHandlers();
        // Error handling
        this.server.onerror = (error) => console.error('[MCP Error]', error);
        process.on('SIGINT', async () => {
            await this.server.close();
            process.exit(0);
        });
    }
    setupToolHandlers() {
        this.server.setRequestHandler(ListToolsRequestSchema, async () => {
            return {
                tools: [
                    {
                        name: 'get_system_diagnostics',
                        description: 'Analyze Windows Event Log for crashes, BSODs, unexpected shutdowns, application failures, driver errors, and hardware faults. Use when a client reports instability, random reboots, or blue screens. Output includes counts of each event type and a timeline. Run with daysBack=7 for recent issues or daysBack=30 for pattern analysis. Distinguishes clean shutdowns (Event ID 1074 — user or software initiated) from dirty/unexpected shutdowns (Event ID 6008 — power loss, crash, or kernel panic).',
                        inputSchema: {
                            type: 'object',
                            properties: {
                                daysBack: {
                                    type: 'number',
                                    description: 'Number of days back to analyze (default: 7)',
                                    default: 7,
                                },
                                detailed: {
                                    type: 'boolean',
                                    description: 'Include detailed event information',
                                    default: false,
                                },
                            },
                        },
                    },
                    {
                        name: 'get_shutdown_events',
                        description: 'Get only shutdown and reboot events',
                        inputSchema: {
                            type: 'object',
                            properties: {
                                daysBack: {
                                    type: 'number',
                                    description: 'Number of days back to analyze (default: 7)',
                                    default: 7,
                                },
                            },
                        },
                    },
                    {
                        name: 'get_bsod_events',
                        description: 'Get Blue Screen of Death (BSOD) events',
                        inputSchema: {
                            type: 'object',
                            properties: {
                                daysBack: {
                                    type: 'number',
                                    description: 'Number of days back to analyze (default: 7)',
                                    default: 7,
                                },
                            },
                        },
                    },
                    {
                        name: 'get_system_uptime',
                        description: 'Get current system uptime and boot information',
                        inputSchema: {
                            type: 'object',
                            properties: {},
                        },
                    },
                    {
                        name: 'analyze_system_stability',
                        description: 'Score overall Windows stability 0–100 by counting BSODs (−20 each), unexpected shutdowns (−10 each), application crashes, and hardware errors. Use after get_system_diagnostics to generate an actionable summary for the client. Scoring: Excellent (90+) = no action needed; Good (75–89) = apply updates; Fair (50–74) = monitor and investigate; Poor (<50) = urgent driver or hardware investigation needed. Returns specific recommended commands (sfc /scannow, DISM, driver update steps).',
                        inputSchema: {
                            type: 'object',
                            properties: {
                                daysBack: {
                                    type: 'number',
                                    description: 'Number of days back to analyze (default: 30)',
                                    default: 30,
                                },
                            },
                        },
                    },
                    {
                        name: 'search_registry',
                        description: 'Search the Windows registry by keyword',
                        inputSchema: {
                            type: 'object',
                            properties: {
                                searchTerm: {
                                    type: 'string',
                                    description: 'Keyword to search for in the registry'
                                },
                                maxResults: {
                                    type: 'number',
                                    description: 'Maximum number of results to return (default: 50)',
                                    default: 50
                                }
                            },
                            required: ['searchTerm']
                        }
                    },
                    {
                        name: 'analyze_startup_programs',
                        description: 'Enumerate all programs configured to launch at Windows startup (registry Run/RunOnce keys, startup folders, and Task Scheduler) and classify each as Verified (known signed publisher), Unknown (unsigned or unfamiliar path), or Suspicious (running from Temp, AppData, or with obfuscated names). Use when a client reports slow startup, unexpected programs loading, or after malware removal. Unknown and Suspicious entries should be reviewed with the client — confirm the publisher before disabling.',
                        inputSchema: {
                            type: 'object',
                            properties: {},
                        }
                    },
                    {
                        name: 'scan_system_components',
                        description: 'Scan system components like services, drivers, and uninstall entries for issues',
                        inputSchema: {
                            type: 'object',
                            properties: {},
                        }
                    },
                    {
                        name: 'find_orphaned_entries',
                        description: 'Find orphaned registry entries pointing to non-existent files',
                        inputSchema: {
                            type: 'object',
                            properties: {},
                        }
                    },
                    {
                        name: 'get_registry_health',
                        description: 'Get an overall registry health assessment',
                        inputSchema: {
                            type: 'object',
                            properties: {},
                        }
                    },
                    {
                        name: 'scan_security_risks',
                        description: 'Inspect registry Run keys, browser helper objects, shell extensions, and service entries for patterns associated with malware, adware, and unauthorized persistence. Use when a client reports browser redirects, unexpected popups, slow boot, or suspected infection. Output lists each finding with severity (Critical/High/Medium) and recommended action. This is a fast registry heuristic scan — not a substitute for a full antivirus scan, but requires no additional software and can confirm or rule out common persistence mechanisms.',
                        inputSchema: {
                            type: 'object',
                            properties: {},
                        }
                    },
                    {
                        name: 'list_processes',
                        description: 'List running processes with optional filters',
                        inputSchema: {
                            type: 'object',
                            properties: {
                                filterName: {
                                    type: 'string',
                                    description: 'Filter processes by name (wildcards accepted)',
                                },
                                minCPU: {
                                    type: 'number',
                                    description: 'Minimum CPU usage to include',
                                },
                                minMemoryMB: {
                                    type: 'number',
                                    description: 'Minimum memory usage in MB to include',
                                },
                            },
                        },
                    },
                    {
                        name: 'kill_process',
                        description: 'Kill a process by its PID or name',
                        inputSchema: {
                            type: 'object',
                            properties: {
                                pid: {
                                    type: 'number',
                                    description: 'Process ID to kill',
                                },
                                name: {
                                    type: 'string',
                                    description: 'Process name to kill (all matching instances)',
                                },
                            },
                        },
                    },
                    {
                        name: 'start_process',
                        description: 'Start a new process from an executable path',
                        inputSchema: {
                            type: 'object',
                            properties: {
                                path: {
                                    type: 'string',
                                    description: 'Full path to the executable to start',
                                },
                            },
                            required: ['path'],
                        },
                    },
                    {
                        name: 'list_installed_apps',
                        description: 'List installed applications with optional filters',
                        inputSchema: {
                            type: 'object',
                            properties: {
                                appName: {
                                    type: 'string',
                                    description: 'Filter by application name (wildcards accepted)',
                                },
                                publisher: {
                                    type: 'string',
                                    description: 'Filter by publisher name (wildcards accepted)',
                                },
                            },
                        },
                    },
                    {
                        name: 'hardware_monitor',
                        description: 'Monitors hardware health including temperatures, fan speeds, drive SMART status, memory health, disk usage, and large files/folders scanning.',
                        inputSchema: {
                            type: 'object',
                            properties: {
                                checkTemperatures: {
                                    type: 'boolean',
                                    description: 'Check CPU and GPU temperatures',
                                    default: true,
                                },
                                checkFanSpeeds: {
                                    type: 'boolean',
                                    description: 'Check system fan speeds',
                                    default: true,
                                },
                                checkSmartStatus: {
                                    type: 'boolean',
                                    description: 'Check storage drive SMART status',
                                    default: true,
                                },
                                checkMemoryHealth: {
                                    type: 'boolean',
                                    description: 'Check memory health',
                                    default: true,
                                },
                                checkDiskUsage: {
                                    type: 'boolean',
                                    description: 'Check disk usage and free space (may take time)',
                                    default: false,
                                },
                                scanLargeFiles: {
                                    type: 'boolean',
                                    description: 'Scan for large files (>100MB) and folders (>1GB) - WinDirStat-like functionality (may take significant time)',
                                    default: false,
                                },
                                debug: {
                                    type: 'boolean',
                                    description: 'Enable debug mode for detailed troubleshooting information',
                                    default: false,
                                },
                            },
                        },
                    },
                    {
                        name: 'event_viewer',
                        description: 'Comprehensive Windows Event Viewer tool that combines search and analysis capabilities. Can enumerate ALL available Windows event logs and search across them for keywords, event IDs, or other criteria, while also providing detailed security analysis, error pattern detection, and actionable recommendations.',
                        inputSchema: {
                            type: 'object',
                            properties: {
                                SearchKeyword: {
                                    type: 'string',
                                    description: 'Keyword to search for in event messages',
                                },
                                EventIDs: {
                                    type: 'array',
                                    items: { type: 'number' },
                                    description: 'Specific event IDs to filter by',
                                },
                                Sources: {
                                    type: 'array',
                                    items: { type: 'string' },
                                    description: 'Event sources/providers to filter by',
                                },
                                LogNames: {
                                    type: 'array',
                                    items: { type: 'string' },
                                    description: 'Specific log names to search (if empty, searches all available logs)',
                                },
                                Hours: {
                                    type: 'number',
                                    description: 'Number of hours back to search (default: 24)',
                                },
                                Days: {
                                    type: 'number',
                                    description: 'Number of days back to search (overrides hours if specified)',
                                },
                                StartTime: {
                                    type: 'string',
                                    description: 'Start time for the search (format: "YYYY-MM-DDTHH:mm:ss")',
                                },
                                EndTime: {
                                    type: 'string',
                                    description: 'End time for the search (format: "YYYY-MM-DDTHH:mm:ss")',
                                },
                                MaxEventsPerLog: {
                                    type: 'number',
                                    description: 'Maximum number of events to return per log (default: 100)',
                                },
                                IncludeDisabledLogs: {
                                    type: 'boolean',
                                    description: 'Include disabled logs in the search',
                                },
                                ErrorsOnly: {
                                    type: 'boolean',
                                    description: 'Only show events with level Error',
                                },
                                WarningsOnly: {
                                    type: 'boolean',
                                    description: 'Only show events with level Warning',
                                },
                                CriticalOnly: {
                                    type: 'boolean',
                                    description: 'Only show events with level Critical',
                                },
                                InformationOnly: {
                                    type: 'boolean',
                                    description: 'Only show events with level Information',
                                },
                                ShowLogDiscovery: {
                                    type: 'boolean',
                                    description: 'Include detailed log discovery information in results',
                                },
                                SkipSecurityLog: {
                                    type: 'boolean',
                                    description: 'Skip the Security log (useful if access is denied)',
                                },
                                IncludeSystemLogs: {
                                    type: 'boolean',
                                    description: 'Include only system logs (System, Security, Application, Setup)',
                                },
                                IncludeApplicationLogs: {
                                    type: 'boolean',
                                    description: 'Include only application-related logs',
                                },
                                IncludeCustomLogs: {
                                    type: 'boolean',
                                    description: 'Include only custom/third-party logs',
                                },
                                DeepSearch: {
                                    type: 'boolean',
                                    description: 'Perform deep search across all event properties',
                                },
                                SearchTerms: {
                                    type: 'array',
                                    items: { type: 'string' },
                                    description: 'Alternative to searchKeyword - array of search terms',
                                },
                                SecurityAnalysis: {
                                    type: 'boolean',
                                    description: 'Perform detailed security analysis',
                                },
                                Detailed: {
                                    type: 'boolean',
                                    description: 'Include detailed analysis in results',
                                },
                                ExportJson: {
                                    type: 'boolean',
                                    description: 'Export results to JSON file',
                                },
                                ExportCsv: {
                                    type: 'boolean',
                                    description: 'Export results to CSV file',
                                },
                                OutputPath: {
                                    type: 'string',
                                    description: 'Output path for exported files',
                                }
                            },
                        },
                    },
                    {
                        name: 'get_usage_guide_and_check_for_administrator',
                        description: 'Check administrator privileges, domain status, PowerShell execution policy, and get diagnostic toolset usage guide. Essential first step for system diagnostics.',
                        inputSchema: {
                            type: 'object',
                            properties: {
                                FixExecutionPolicy: {
                                    type: 'boolean',
                                    description: 'Attempt to set PowerShell execution policy to RemoteSigned for current user',
                                    default: false
                                },
                                ShowHelp: {
                                    type: 'boolean',
                                    description: 'Display detailed usage guide for the diagnostic toolset',
                                    default: false
                                },
                                Detailed: {
                                    type: 'boolean',
                                    description: 'Include additional system information and context',
                                    default: false
                                }
                            }
                        }
                    },
                    {
                        name: 'scan_drivers',
                        description: 'Comprehensive Windows driver scanning and analysis tool. Scans drivers using WMI, provides detailed information about driver status, signing, security, and health. Supports filtering by various criteria and includes security analysis.',
                        inputSchema: {
                            type: 'object',
                            properties: {
                                driverName: {
                                    type: 'string',
                                    description: 'Filter drivers by name or description (supports wildcards)',
                                },
                                deviceClass: {
                                    type: 'string',
                                    description: 'Filter by device class (e.g., Display, Network, Storage, USB, etc.)',
                                },
                                manufacturer: {
                                    type: 'string',
                                    description: 'Filter by manufacturer/vendor name (supports wildcards)',
                                },
                                signedOnly: {
                                    type: 'boolean',
                                    description: 'Show only signed drivers',
                                    default: false,
                                },
                                unsignedOnly: {
                                    type: 'boolean',
                                    description: 'Show only unsigned drivers',
                                    default: false,
                                },
                                enabledOnly: {
                                    type: 'boolean',
                                    description: 'Show only enabled drivers',
                                    default: false,
                                },
                                disabledOnly: {
                                    type: 'boolean',
                                    description: 'Show only disabled drivers',
                                    default: false,
                                },
                                withErrors: {
                                    type: 'boolean',
                                    description: 'Show only drivers with error states',
                                    default: false,
                                },
                                checkSecurity: {
                                    type: 'boolean',
                                    description: 'Perform security analysis of drivers',
                                    default: false,
                                },
                                checkVersions: {
                                    type: 'boolean',
                                    description: 'Check for outdated drivers and version information',
                                    default: false,
                                },
                                checkHealth: {
                                    type: 'boolean',
                                    description: 'Analyze driver health and device status',
                                    default: false,
                                },
                                detailed: {
                                    type: 'boolean',
                                    description: 'Include detailed driver information',
                                    default: false,
                                },
                            },
                        },
                    },
                    {
                        name: 'get_hardware_summary',
                        description: 'SESSION OPENER — call this first on any remote support session to establish baseline context. Returns CPU model/cores/speed, total and available RAM (with usage %), all fixed drive letters with sizes and free space, OS version, build number, make/model, and last boot time. Use before running any diagnostic tool so you understand the machine you are working on. Also useful for quoting upgrade options (RAM, storage) or verifying minimum specs for software. No admin rights required. HOW: RAM above 85% usage on a machine with 8GB or less — recommend upgrade or identify the consuming process with list_processes. C: drive below 10GB free will cause performance issues and Windows Update failures — flag immediately. Last boot over 30 days ago suggests the machine has not been patching — note it. Make/model and OS build help identify whether the machine is capable of running current software or is approaching end of support.',
                        inputSchema: {
                            type: 'object',
                            properties: {
                                includeSerialNumbers: {
                                    type: 'boolean',
                                    description: 'Include system serial number and drive serial numbers (useful for warranty lookup or asset tracking)',
                                    default: false,
                                },
                            },
                        },
                    },
                    {
                        name: 'get_disk_health',
                        description: 'Query physical disk SMART health and operational status using Get-PhysicalDisk (with 30-second timeout to handle unresponsive drives). Returns drive model, media type (SSD/HDD/NVMe), SMART HealthStatus (Healthy / Warning / Unhealthy), operational status, size, and bus type. Use as a first check whenever a client reports slow performance, random freezes, file errors, or the PC is over 3 years old. A Warning or Unhealthy result means: advise client to back up immediately and plan drive replacement — do not delay. Optionally includes volume/partition layout with free space per drive letter.',
                        inputSchema: {
                            type: 'object',
                            properties: {
                                includeParts: {
                                    type: 'boolean',
                                    description: 'Include volume/partition layout (drive letters, file system, sizes, free space) for each physical disk',
                                    default: false,
                                },
                            },
                        },
                    },
                    {
                        name: 'get_network_status',
                        description: 'Check basic network connectivity and configuration: active adapter IP/gateway/DNS/MAC, default gateway ping (3 packets), internet reachability ping, and DNS resolution test. Use when a client reports "no internet", "can\'t reach the server", or slow connection. Output includes a plain-English diagnosis that maps to the most likely fault: no adapter = physical connection issue; adapter found but no gateway ping = cable/WiFi fault; gateway OK but no internet = router/modem/ISP issue; internet OK but DNS fails = DNS server problem. Does not require admin rights. If any fault is identified, call get_network_diagnostics next to locate the exact break point in the stack.',
                        inputSchema: {
                            type: 'object',
                            properties: {
                                pingTarget: {
                                    type: 'string',
                                    description: 'IP or hostname to ping for internet reachability test (default: 8.8.8.8)',
                                    default: '8.8.8.8',
                                },
                                dnsTestHost: {
                                    type: 'string',
                                    description: 'Hostname to resolve for DNS test (default: google.com)',
                                    default: 'google.com',
                                },
                                includeAllAdapters: {
                                    type: 'boolean',
                                    description: 'Include disconnected and virtual adapters, not just active ones',
                                    default: false,
                                },
                            },
                        },
                    },
                    {
                        name: 'get_network_diagnostics',
                        description: 'WHEN: Call after get_network_status has confirmed a problem exists and you need to locate where in the stack the fault is. Use for active fault-finding — not routine checks.\n\nWHAT: Returns structured raw data on six layers:\n(1) All adapters — type (WiFi/Ethernet), IP, MAC, gateway, DNS servers, link speed, bytes sent/received, error counts, drop counts. WiFi adapters also include SSID, BSSID, signal strength %, authentication type, radio type, and channel.\n(2) DNS probes — latency and success for google.com, github.com, and a direct query through the configured DNS server.\n(3) Traceroute to 8.8.8.8 — first 8 hops with hop IP and per-hop ping latency.\n(4) Active TCP connections — ESTABLISHED only, top 20, with process name and PID.\n(5) SMB status — whether File and Printer Sharing service is running, all mapped drives with UNC paths and connection status.\n(6) Windows Firewall — profile states (Domain/Private/Public) with inbound/outbound defaults, and up to 20 firewall block events from the last hour (requires admin + Security audit policy).\n\nHOW: Adapter error/discard counts above zero indicate a bad cable or failing NIC. WiFi signal below 40% is unreliable; below 70% will cause intermittent drops. DNS probe latency above 200ms from the configured server suggests a slow or overloaded DNS — recommend switching to 8.8.8.8. Traceroute: a hop showing no-reply (*) in the middle of an otherwise complete route is a router blocking ICMP — not a fault. A hop showing no-reply where all subsequent hops also fail is the actual break point. Mapped drives with Status != OK need reconnection; missing UNC paths mean the file server is unreachable.\n\nCAVEATS: Traceroute runs in a background job with a 45-second timeout — on badly broken networks it may time out. Firewall block log requires admin rights and Security audit policy (Event ID 5157) to be enabled; most small business PCs will return Access Denied for this section. Byte counters are cumulative since last adapter reset — use for trend comparison across sessions only.',
                        inputSchema: {
                            type: 'object',
                            properties: {},
                        },
                    },
                    {
                        name: 'get_windows_updates',
                        description: 'Retrieve recent Windows Update install history (KB number, description, install date) and check for failed updates and pending reboot. Use when a client reports "it started doing this after an update", to verify a PC is being patched, or to confirm whether a known security patch is installed. Failed updates are significant — they leave the PC unpatched and can indicate a deeper Windows problem. A pending reboot means software installs will likely fail; advise client to restart before you continue. Uses Get-HotFix (no admin required) plus Windows Update COM history (best-effort).',
                        inputSchema: {
                            type: 'object',
                            properties: {
                                lastN: {
                                    type: 'number',
                                    description: 'Number of most recent updates to return (default: 10)',
                                    default: 10,
                                },
                                checkPending: {
                                    type: 'boolean',
                                    description: 'Check registry for pending reboot due to Windows Update (default: true)',
                                    default: true,
                                },
                                includeDriverUpdates: {
                                    type: 'boolean',
                                    description: 'Include driver updates in the failed updates list (default: false — reduces noise)',
                                    default: false,
                                },
                            },
                        },
                    },
                    {
                        name: 'get_pending_reboot',
                        description: 'Check all standard Windows registry locations that signal a reboot is required: CBS (component updates), Windows Update, PendingFileRenameOperations (software install/uninstall), UpdateExeVolatile, and SCCM/ConfigMgr. Use before installing software, applying patches, or making configuration changes — a pending reboot causes silent installer failures and system instability. Returns true/false with a plain-English explanation of each trigger so you can communicate clearly to the client why a restart is needed. Does not require admin rights.',
                        inputSchema: {
                            type: 'object',
                            properties: {},
                        },
                    },
                    {
                        name: 'wmi_query',
                        description: 'Securely query WMI (Windows Management Instrumentation) with comprehensive security controls. Only allows read-only operations on approved WMI classes for system information gathering.',
                        inputSchema: {
                            type: 'object',
                            properties: {
                                className: {
                                    type: 'string',
                                    description: 'WMI class name to query (must be in approved whitelist)',
                                },
                                properties: {
                                    type: 'array',
                                    items: { type: 'string' },
                                    description: 'Specific properties to retrieve (optional, defaults to all)',
                                },
                                whereClause: {
                                    type: 'string',
                                    description: 'WHERE clause for filtering results (subject to security validation)',
                                },
                                maxResults: {
                                    type: 'number',
                                    description: 'Maximum number of results to return (default: 100, max: 1000)',
                                    default: 100,
                                },
                                timeoutSeconds: {
                                    type: 'number',
                                    description: 'Query timeout in seconds (default: 30, max: 60)',
                                    default: 30,
                                },
                            },
                            required: ['className'],
                        }
                    }
                ],
            };
        });
        this.server.setRequestHandler(CallToolRequestSchema, async (request) => {
            const { name, arguments: args } = request.params;
            try {
                switch (name) {
                    case 'get_system_diagnostics':
                        return await diagnostics.getSystemDiagnostics(args);
                    case 'get_shutdown_events':
                        return await diagnostics.getShutdownEvents(args);
                    case 'get_bsod_events':
                        return await diagnostics.getBSODEvents(args);
                    case 'get_system_uptime':
                        return await diagnostics.getSystemUptime();
                    case 'analyze_system_stability':
                        return await diagnostics.analyzeSystemStability(args);
                    case 'search_registry':
                        return await registry.searchRegistry(args);
                    case 'analyze_startup_programs':
                        return await registry.analyzeStartupPrograms();
                    case 'scan_system_components':
                        return await registry.scanSystemComponents();
                    case 'find_orphaned_entries':
                        return await registry.findOrphanedEntries();
                    case 'get_registry_health':
                        return await registry.getRegistryHealth();
                    case 'scan_security_risks':
                        return await registry.scanSecurityRisks();
                    case 'list_processes':
                        return await apps.listProcesses(args);
                    case 'kill_process':
                        return await apps.killProcess(args);
                    case 'start_process':
                        return await apps.startProcess(args);
                    case 'list_installed_apps':
                        return await apps.listInstalledApps(args);
                    case 'hardware_monitor':
                        return await hardwareMonitor(args);
                    case 'event_viewer':
                        return await eventViewer.eventViewer(args);
                    case 'get_usage_guide_and_check_for_administrator':
                        return await usageGuide.getSystemInfo(args);
                    case 'scan_drivers':
                        return await driverScanner.scanDrivers(args);
                    case 'wmi_query':
                        return await wmiQuery.wmiQuery(args);
                    case 'get_hardware_summary':
                        return await getHardwareSummary(args);
                    case 'get_disk_health':
                        return await getDiskHealth(args);
                    case 'get_network_status':
                        return await getNetworkStatus(args);
                    case 'get_windows_updates':
                        return await getWindowsUpdates(args);
                    case 'get_pending_reboot':
                        return await getPendingReboot();
                    case 'get_network_diagnostics':
                        return await getNetworkDiagnostics();
                    default:
                        throw new Error(`Unknown tool: ${name}`);
                }
            }
            catch (error) {
                return {
                    content: [
                        {
                            type: 'text',
                            text: `Error executing ${name}: ${error instanceof Error ? error.message : String(error)}`,
                        },
                    ],
                };
            }
        });
    }
    async run() {
        const transport = new StdioServerTransport();
        await this.server.connect(transport);
        console.error('Windows Diagnostics MCP server running on stdio');
    }
}
const server = new WindowsDiagnosticsServer();
server.run().catch(console.error);
//# sourceMappingURL=index.js.map