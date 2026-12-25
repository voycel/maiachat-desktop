import { invoke } from '@tauri-apps/api/core';

export interface GpuTelemetry {
  vendor: string;
  name: string;
  totalVramGb: number;
  usedVramGb: number;
  utilizationPct: number | null;
  temperatureC: number | null;
  backend: string;
}

export interface HardwareSnapshot {
  os: string;
  arch: string;
  cpuBrand: string;
  cpuCores: number;
  totalRamGb: number;
  usedRamGb: number;
  availableRamGb: number;
  gpus: GpuTelemetry[];
  effectiveModelMemoryGb: number;
}

export interface EngineSpec {
  id: string;
  name: string;
  category: string;
  platforms: string[];
  defaultPort: number;
  healthPath: string;
  apiDialect: string;
  description: string;
}

export interface EngineProbeStatus {
  spec: EngineSpec;
  live: boolean;
  baseUrl: string;
  loadedModels: string[];
}

export interface HfPresetModel {
  id: string;
  name: string;
  format: string;
  estimatedRamGb: number;
  recommendedUse: string;
  cloudBurstModelId: string | null;
}

export interface WorkspaceFileEntry {
  path: string;
  isDir: boolean;
  sizeBytes: number;
}

export interface StarterPluginEntry {
  id: string;
  name: string;
  version: string;
  description: string;
  author: string;
  license: string;
  homepage: string;
  permissions: {
    filesystem: string;
    network: boolean;
    shell: boolean;
  };
  skills: string[];
  commands: string[];
}

export interface InstalledPluginInfo {
  manifest: {
    id: string;
    name: string;
    version: string;
    description: string;
    permissions: {
      filesystem: string;
      network: boolean;
      shell: boolean;
    };
  };
  scope: string;
  directory: string;
  manifestDigestSha256: string;
  enabled: boolean;
  trusted: boolean;
  skills: string[];
  commands: string[];
}

export interface LocalApiServerStatus {
  running: boolean;
  bindAddress: string;
  port: number;
  keyCount: number;
}

export interface LocalApiKeyMeta {
  id: string;
  label: string;
  keyPrefix: string;
  active: boolean;
}

export interface CloudWalletSnapshot {
  planTier: string;
  planStatus: string;
  balanceCredits: number;
  balanceUsd: number;
  uncensoredUnlocked: boolean;
}

export interface ChatCompletionOutput {
  content: string;
  model: string;
  creditsCharged: number | null;
  creditsRemaining: number | null;
}

export function isTauriRuntime(): boolean {
  return typeof window !== 'undefined' && '__TAURI_INTERNALS__' in window;
}

export function redactForRecording(value: string, recordingMode: boolean): string {
  if (!recordingMode) return value;
  return value
    .replace(/\/Users\/[^/\s]+/g, '~')
    .replace(/\/home\/[^/\s]+/g, '~')
    .replace(/[A-Za-z]:\\Users\\[^\\\s]+/g, '~')
    .replace(/(mc_live_|maia_local_|sk-)[A-Za-z0-9_-]{8,}/g, '$1••••••••');
}

export function exceedsLocalCapacity(estimatedRamGb: number, effectiveMemoryGb: number): boolean {
  return estimatedRamGb > Math.max(8, effectiveMemoryGb) * 0.85;
}

export async function getHardwareSnapshot(): Promise<HardwareSnapshot> {
  if (!isTauriRuntime()) {
    return {
      os: 'preview',
      arch: 'x86_64',
      cpuBrand: 'Preview Mode CPU',
      cpuCores: 16,
      totalRamGb: 64,
      usedRamGb: 18.4,
      availableRamGb: 45.6,
      gpus: [
        {
          vendor: 'NVIDIA',
          name: 'RTX 4090 (Preview)',
          totalVramGb: 24,
          usedVramGb: 4.2,
          utilizationPct: 12,
          temperatureC: 44,
          backend: 'CUDA',
        },
      ],
      effectiveModelMemoryGb: 24,
    };
  }
  return invoke<HardwareSnapshot>('get_hardware_snapshot');
}

export async function probeLocalEngines(): Promise<EngineProbeStatus[]> {
  if (!isTauriRuntime()) return [];
  return invoke<EngineProbeStatus[]>('probe_local_engines');
}

export async function getHfPresets(): Promise<HfPresetModel[]> {
  if (!isTauriRuntime()) return [];
  return invoke<HfPresetModel[]>('get_hf_presets');
}

export async function listWorkspaceFiles(workspacePath: string): Promise<WorkspaceFileEntry[]> {
  return invoke<WorkspaceFileEntry[]>('list_workspace_files', { workspacePath });
}

export async function readWorkspaceFile(workspacePath: string, relativePath: string): Promise<string> {
  return invoke<string>('read_workspace_file', { workspacePath, relativePath });
}

export async function getWorkspaceGitDiff(workspacePath: string): Promise<string> {
  return invoke<string>('get_workspace_git_diff', { workspacePath });
}

export async function getStarterPlugins(): Promise<StarterPluginEntry[]> {
  if (!isTauriRuntime()) return [];
  return invoke<StarterPluginEntry[]>('get_starter_plugins');
}

export async function listInstalledPlugins(workspacePath?: string): Promise<InstalledPluginInfo[]> {
  if (!isTauriRuntime()) return [];
  return invoke<InstalledPluginInfo[]>('list_installed_plugins', {
    workspacePath: workspacePath ?? null,
  });
}

export async function installStarterPlugin(
  starterId: string,
  trustApproved: boolean
): Promise<InstalledPluginInfo> {
  return invoke<InstalledPluginInfo>('install_starter_plugin', {
    starterId,
    trustApproved,
  });
}

export async function uninstallPlugin(pluginId: string): Promise<void> {
  return invoke<void>('uninstall_plugin', { pluginId });
}

export async function getLocalApiStatus(): Promise<LocalApiServerStatus> {
  if (!isTauriRuntime()) {
    return { running: false, bindAddress: '127.0.0.1', port: 11435, keyCount: 0 };
  }
  return invoke<LocalApiServerStatus>('get_local_api_status');
}

export async function startLocalApiServer(port: number): Promise<LocalApiServerStatus> {
  return invoke<LocalApiServerStatus>('start_local_api_server', { port });
}

export async function stopLocalApiServer(): Promise<LocalApiServerStatus> {
  return invoke<LocalApiServerStatus>('stop_local_api_server');
}

export async function createLocalApiKey(label: string): Promise<[string, LocalApiKeyMeta]> {
  return invoke<[string, LocalApiKeyMeta]>('create_local_api_key', { label });
}

export async function listLocalApiKeys(): Promise<LocalApiKeyMeta[]> {
  if (!isTauriRuntime()) return [];
  return invoke<LocalApiKeyMeta[]>('list_local_api_keys');
}

export async function revokeLocalApiKey(id: string): Promise<boolean> {
  return invoke<boolean>('revoke_local_api_key', { id });
}

export async function fetchCloudWallet(
  serverOrigin: string,
  apiKey: string
): Promise<CloudWalletSnapshot> {
  return invoke<CloudWalletSnapshot>('fetch_cloud_wallet', { serverOrigin, apiKey });
}

export async function runChatCompletion(input: {
  endpointBaseUrl: string;
  apiKey?: string;
  model: string;
  messages: Array<{ role: string; content: string }>;
}): Promise<ChatCompletionOutput> {
  return invoke<ChatCompletionOutput>('run_chat_completion', {
    endpointBaseUrl: input.endpointBaseUrl,
    apiKey: input.apiKey ?? null,
    model: input.model,
    messages: input.messages,
  });
}
