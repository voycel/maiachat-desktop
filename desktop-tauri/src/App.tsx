import { useCallback, useEffect, useState } from 'react';
import {
  Cloud,
  Code2,
  Cpu,
  Download,
  EyeOff,
  FolderOpen,
  GitBranch,
  Key,
  Layers,
  MonitorPlay,
  Moon,
  Plug,
  RefreshCw,
  Send,
  Server,
  ShieldCheck,
  Sun,
  Trash2,
} from 'lucide-react';

import {
  createLocalApiKey,
  exceedsLocalCapacity,
  fetchCloudWallet,
  getHardwareSnapshot,
  getHfPresets,
  getLocalApiStatus,
  getStarterPlugins,
  getWorkspaceGitDiff,
  installStarterPlugin,
  listInstalledPlugins,
  listLocalApiKeys,
  listWorkspaceFiles,
  probeLocalEngines,
  readWorkspaceFile,
  redactForRecording,
  revokeLocalApiKey,
  runChatCompletion,
  startLocalApiServer,
  stopLocalApiServer,
  uninstallPlugin,
  type CloudWalletSnapshot,
  type EngineProbeStatus,
  type HardwareSnapshot,
  type HfPresetModel,
  type InstalledPluginInfo,
  type LocalApiKeyMeta,
  type LocalApiServerStatus,
  type StarterPluginEntry,
  type WorkspaceFileEntry,
} from './lib/tauri-bridge';

type WorkspaceTab =
  | 'code-studio'
  | 'engines'
  | 'models'
  | 'archon'
  | 'media'
  | 'plugins'
  | 'api-cloud';

interface ChatTurn {
  id: string;
  role: 'user' | 'assistant';
  content: string;
  meta?: string;
}

const NAV_ITEMS: Array<{ id: WorkspaceTab; label: string; icon: typeof Code2 }> = [
  { id: 'code-studio', label: 'Code Studio', icon: Code2 },
  { id: 'engines', label: 'Local Engines', icon: Cpu },
  { id: 'models', label: 'Model Library', icon: Download },
  { id: 'archon', label: 'Archon', icon: Layers },
  { id: 'media', label: 'Media Studio', icon: MonitorPlay },
  { id: 'plugins', label: 'Plugins', icon: Plug },
  { id: 'api-cloud', label: 'Local API & Cloud', icon: Server },
];

export function App() {
  const [tab, setTab] = useState<WorkspaceTab>('code-studio');
  const [dark, setDark] = useState(true);
  const [recordingMode, setRecordingMode] = useState(false);

  // Telemetry & engines
  const [hardware, setHardware] = useState<HardwareSnapshot | null>(null);
  const [engines, setEngines] = useState<EngineProbeStatus[]>([]);
  const [hfPresets, setHfPresets] = useState<HfPresetModel[]>([]);
  const [probing, setProbing] = useState(false);

  // Code Studio state
  const [workspacePath, setWorkspacePath] = useState('');
  const [files, setFiles] = useState<WorkspaceFileEntry[]>([]);
  const [selectedFile, setSelectedFile] = useState<string | null>(null);
  const [selectedFileContent, setSelectedFileContent] = useState('');
  const [gitDiff, setGitDiff] = useState('');
  const [routeMode, setRouteMode] = useState<'local' | 'cloud'>('local');
  const [activeModel, setActiveModel] = useState('qwen2.5-coder:14b');
  const [draft, setDraft] = useState('');
  const [turns, setTurns] = useState<ChatTurn[]>([]);
  const [sending, setSending] = useState(false);
  const [studioError, setStudioError] = useState<string | null>(null);

  // Plugins state
  const [starterPlugins, setStarterPlugins] = useState<StarterPluginEntry[]>([]);
  const [installedPlugins, setInstalledPlugins] = useState<InstalledPluginInfo[]>([]);
  const [pendingTrustPlugin, setPendingTrustPlugin] = useState<StarterPluginEntry | null>(null);

  // Local API & Cloud Credits state
  const [apiStatus, setApiStatus] = useState<LocalApiServerStatus>({
    running: false,
    bindAddress: '127.0.0.1',
    port: 11435,
    keyCount: 0,
  });
  const [apiKeys, setApiKeys] = useState<LocalApiKeyMeta[]>([]);
  const [newKeyLabel, setNewKeyLabel] = useState('Cursor / OpenCode');
  const [revealedKey, setRevealedKey] = useState<string | null>(null);
  const [cloudOrigin, setCloudOrigin] = useState('https://maiachat.com');
  const [cloudApiKey, setCloudApiKey] = useState('');
  const [cloudWallet, setCloudWallet] = useState<CloudWalletSnapshot | null>(null);
  const [archonAuthority, setArchonAuthority] = useState<'read-only' | 'safe-workspace' | 'ask'>('safe-workspace');

  const refreshSystem = useCallback(async () => {
    setProbing(true);
    try {
      const [hw, eng, presets, starters, installed, status, keys] = await Promise.all([
        getHardwareSnapshot(),
        probeLocalEngines(),
        getHfPresets(),
        getStarterPlugins(),
        listInstalledPlugins(workspacePath || undefined),
        getLocalApiStatus(),
        listLocalApiKeys(),
      ]);
      setHardware(hw);
      setEngines(eng);
      setHfPresets(presets);
      setStarterPlugins(starters);
      setInstalledPlugins(installed);
      setApiStatus(status);
      setApiKeys(keys);
    } finally {
      setProbing(false);
    }
  }, [workspacePath]);

  useEffect(() => {
    void refreshSystem();
  }, [refreshSystem]);

  useEffect(() => {
    document.documentElement.classList.toggle('light', !dark);
    document.documentElement.classList.toggle('dark', dark);
  }, [dark]);

  const loadWorkspace = async () => {
    if (!workspacePath.trim()) return;
    setStudioError(null);
    try {
      const [entries, diff] = await Promise.all([
        listWorkspaceFiles(workspacePath.trim()),
        getWorkspaceGitDiff(workspacePath.trim()).catch(() => ''),
      ]);
      setFiles(entries);
      setGitDiff(diff);
    } catch (err) {
      setStudioError(String(err));
    }
  };

  const openFile = async (relPath: string) => {
    setSelectedFile(relPath);
    try {
      const content = await readWorkspaceFile(workspacePath.trim(), relPath);
      setSelectedFileContent(content);
    } catch (err) {
      setSelectedFileContent(String(err));
    }
  };

  const sendMessage = async () => {
    const prompt = draft.trim();
    if (!prompt || sending) return;
    setDraft('');
    setStudioError(null);
    const userTurn: ChatTurn = { id: crypto.randomUUID(), role: 'user', content: prompt };
    const nextTurns = [...turns, userTurn];
    setTurns(nextTurns);
    setSending(true);

    try {
      const liveEngine = engines.find((e) => e.live && e.spec.category === 'llm');
      const endpointBaseUrl =
        routeMode === 'cloud'
          ? `${cloudOrigin.replace(/\/+$/, '')}/api/v1`
          : `${liveEngine?.baseUrl ?? 'http://127.0.0.1:11434'}/v1`;

      const res = await runChatCompletion({
        endpointBaseUrl,
        apiKey: routeMode === 'cloud' ? cloudApiKey : undefined,
        model: activeModel,
        messages: nextTurns.map((t) => ({ role: t.role, content: t.content })),
      });

      setTurns((prev) => [
        ...prev,
        {
          id: crypto.randomUUID(),
          role: 'assistant',
          content: res.content,
          meta:
            res.creditsCharged != null
              ? `${res.model} · ${res.creditsCharged.toFixed(2)} cr`
              : `${res.model} · $0 local`,
        },
      ]);
    } catch (err) {
      setStudioError(String(err));
    } finally {
      setSending(false);
    }
  };

  const connectCloudWallet = async () => {
    if (!cloudApiKey.trim()) return;
    setStudioError(null);
    try {
      const wallet = await fetchCloudWallet(cloudOrigin, cloudApiKey.trim());
      setCloudWallet(wallet);
    } catch (err) {
      setStudioError(String(err));
    }
  };

  const primaryGpu = hardware?.gpus[0];
  const installedIds = new Set(installedPlugins.map((p) => p.manifest.id));

  return (
    <div className="flex h-screen overflow-hidden" style={{ background: 'var(--bg)', color: 'var(--text)' }}>
      {/* Quiet Studio Graphite Sidebar */}
      <aside
        className="flex w-60 shrink-0 flex-col justify-between border-r p-3"
        style={{ background: 'var(--sidebar)', borderColor: 'var(--hairline)' }}
      >
        <div className="space-y-4">
          <div className="flex items-center justify-between px-2 py-1">
            <div className="flex items-center gap-2">
              <span
                className="flex h-6 w-6 items-center justify-center rounded-md text-xs font-semibold text-white"
                style={{ background: 'var(--accent)' }}
              >
                M
              </span>
              <div>
                <div className="text-sm font-medium leading-tight">MaiaChat</div>
                <div className="font-mono text-[10px]" style={{ color: 'var(--text-muted)' }}>
                  Desktop · Apache 2.0
                </div>
              </div>
            </div>
            <button
              type="button"
              onClick={() => void refreshSystem()}
              aria-label="Refresh hardware and engines"
              className="rounded-md p-1.5 hover:opacity-80"
              style={{ color: 'var(--text-secondary)' }}
            >
              <RefreshCw className={`h-3.5 w-3.5 ${probing ? 'animate-spin' : ''}`} />
            </button>
          </div>

          <nav className="space-y-1" aria-label="Workbench navigation">
            {NAV_ITEMS.map((item) => {
              const Icon = item.icon;
              const active = tab === item.id;
              return (
                <button
                  key={item.id}
                  type="button"
                  onClick={() => setTab(item.id)}
                  className="flex h-9 w-full items-center gap-2.5 rounded-lg px-2.5 text-left text-sm transition-colors"
                  style={{
                    background: active ? 'var(--raised)' : 'transparent',
                    color: active ? 'var(--text)' : 'var(--text-secondary)',
                  }}
                >
                  <Icon className="h-4 w-4 shrink-0" />
                  <span className="truncate">{item.label}</span>
                </button>
              );
            })}
          </nav>
        </div>

        {/* Bottom Hardware Telemetry HUD + Controls */}
        <div className="space-y-2 border-t pt-3" style={{ borderColor: 'var(--hairline)' }}>
          <div
            className="rounded-lg border p-2.5 text-xs space-y-1.5"
            style={{ background: 'var(--card)', borderColor: 'var(--hairline)' }}
          >
            <div className="flex items-center justify-between">
              <span style={{ color: 'var(--text-muted)' }}>
                {primaryGpu ? primaryGpu.backend : 'System RAM'}
              </span>
              <span className="font-mono tabular-nums" style={{ color: 'var(--done)' }}>
                {engines.filter((e) => e.live).length} live
              </span>
            </div>
            <div className="truncate font-mono text-[11px]" style={{ color: 'var(--text)' }}>
              {primaryGpu
                ? `${primaryGpu.name}`
                : `${hardware?.cpuCores ?? 0} cores · ${hardware?.os ?? ''}`}
            </div>
            <div className="font-mono text-[11px] tabular-nums" style={{ color: 'var(--text-secondary)' }}>
              {primaryGpu
                ? `VRAM ${primaryGpu.usedVramGb.toFixed(1)} / ${primaryGpu.totalVramGb.toFixed(1)} GB`
                : `RAM ${hardware?.usedRamGb.toFixed(1) ?? '0'} / ${hardware?.totalRamGb.toFixed(1) ?? '0'} GB`}
            </div>
          </div>

          {cloudWallet && (
            <div
              className="rounded-lg border px-2.5 py-2 font-mono text-xs tabular-nums"
              style={{ background: 'var(--card)', borderColor: 'var(--hairline)' }}
            >
              <div style={{ color: 'var(--accent-ink)' }}>
                {Math.round(cloudWallet.balanceCredits).toLocaleString('en-US')} cr
              </div>
              <div className="text-[11px]" style={{ color: 'var(--text-muted)' }}>
                ${cloudWallet.balanceUsd.toFixed(2)} · {cloudWallet.planTier}
              </div>
            </div>
          )}

          <div className="flex items-center gap-1.5">
            <button
              type="button"
              onClick={() => setRecordingMode((v) => !v)}
              className="flex flex-1 items-center justify-center gap-1.5 rounded-lg border px-2 py-1.5 text-xs"
              style={{
                borderColor: recordingMode ? 'var(--working)' : 'var(--hairline)',
                color: recordingMode ? 'var(--working)' : 'var(--text-secondary)',
                background: 'var(--card)',
              }}
            >
              <EyeOff className="h-3.5 w-3.5" />
              <span>{recordingMode ? 'Clean On' : 'Clean Mode'}</span>
            </button>
            <button
              type="button"
              onClick={() => setDark((d) => !d)}
              aria-label="Toggle theme"
              className="rounded-lg border p-1.5"
              style={{
                borderColor: 'var(--hairline)',
                background: 'var(--card)',
                color: 'var(--text-secondary)',
              }}
            >
              {dark ? <Sun className="h-3.5 w-3.5" /> : <Moon className="h-3.5 w-3.5" />}
            </button>
          </div>
        </div>
      </aside>

      {/* Main Fluid Content */}
      <main className="flex min-w-0 flex-1 flex-col overflow-hidden">
        {studioError && (
          <div
            role="alert"
            className="flex items-center justify-between border-b px-4 py-2 text-xs"
            style={{ background: 'var(--card)', borderColor: 'var(--danger)', color: 'var(--danger)' }}
          >
            <span className="truncate">{redactForRecording(studioError, recordingMode)}</span>
            <button type="button" onClick={() => setStudioError(null)} className="ml-4 underline">
              Dismiss
            </button>
          </div>
        )}

        {tab === 'code-studio' && (
          <div className="grid min-h-0 flex-1 grid-cols-12 divide-x" style={{ borderColor: 'var(--hairline)' }}>
            {/* Pane 1: Workspace Files */}
            <section className="col-span-3 flex min-h-0 flex-col p-3 gap-3" style={{ borderColor: 'var(--hairline)' }}>
              <div className="flex gap-1.5">
                <input
                  value={redactForRecording(workspacePath, recordingMode)}
                  onChange={(e) => setWorkspacePath(e.target.value)}
                  placeholder="Workspace path..."
                  className="min-w-0 flex-1 rounded-lg border px-2.5 py-1.5 font-mono text-xs outline-none"
                  style={{ background: 'var(--card)', borderColor: 'var(--hairline)' }}
                />
                <button
                  type="button"
                  onClick={() => void loadWorkspace()}
                  className="rounded-lg border px-2.5 py-1.5 text-xs"
                  style={{ background: 'var(--raised)', borderColor: 'var(--hairline)' }}
                >
                  <FolderOpen className="h-3.5 w-3.5" />
                </button>
              </div>
              <div className="min-h-0 flex-1 overflow-y-auto space-y-0.5 font-mono text-xs">
                {files.length === 0 ? (
                  <p className="p-2 text-xs" style={{ color: 'var(--text-muted)' }}>
                    Enter a repository folder to browse files and inspect Git diffs.
                  </p>
                ) : (
                  files.map((f) => (
                    <button
                      key={f.path}
                      type="button"
                      disabled={f.isDir}
                      onClick={() => void openFile(f.path)}
                      className="block w-full truncate rounded px-2 py-1 text-left transition-colors"
                      style={{
                        background: selectedFile === f.path ? 'var(--raised)' : 'transparent',
                        color: f.isDir ? 'var(--text-muted)' : 'var(--text)',
                      }}
                    >
                      {f.isDir ? `${f.path}/` : f.path}
                    </button>
                  ))
                )}
              </div>
            </section>

            {/* Pane 2: Agent Thread & Route Switch */}
            <section className="col-span-5 flex min-h-0 flex-col p-4 gap-3" style={{ borderColor: 'var(--hairline)' }}>
              <div className="flex flex-wrap items-center justify-between gap-2 border-b pb-3" style={{ borderColor: 'var(--hairline)' }}>
                <div className="inline-flex rounded-lg border p-0.5 text-xs" style={{ borderColor: 'var(--hairline)', background: 'var(--card)' }}>
                  <button
                    type="button"
                    onClick={() => {
                      setRouteMode('local');
                      setActiveModel('qwen2.5-coder:14b');
                    }}
                    className="rounded-md px-2.5 py-1"
                    style={{
                      background: routeMode === 'local' ? 'var(--raised)' : 'transparent',
                      color: routeMode === 'local' ? 'var(--text)' : 'var(--text-secondary)',
                    }}
                  >
                    Local ($0)
                  </button>
                  <button
                    type="button"
                    onClick={() => {
                      setRouteMode('cloud');
                      setActiveModel('maiachat/deepseek-v4.1-flash-unrestricted');
                    }}
                    className="rounded-md px-2.5 py-1"
                    style={{
                      background: routeMode === 'cloud' ? 'var(--accent)' : 'transparent',
                      color: routeMode === 'cloud' ? '#ffffff' : 'var(--text-secondary)',
                    }}
                  >
                    Cloud Credits (ZDR)
                  </button>
                </div>

                <input
                  value={activeModel}
                  onChange={(e) => setActiveModel(e.target.value)}
                  aria-label="Active model ID"
                  className="w-56 rounded-lg border px-2.5 py-1 font-mono text-xs outline-none"
                  style={{ background: 'var(--card)', borderColor: 'var(--hairline)' }}
                />
              </div>

              <div className="min-h-0 flex-1 overflow-y-auto space-y-3">
                {turns.length === 0 ? (
                  <div className="rounded-xl border p-4 text-xs leading-6" style={{ background: 'var(--card)', borderColor: 'var(--hairline)', color: 'var(--text-secondary)' }}>
                    Run local models offline via Ollama, LM Studio, llama.cpp, or vLLM at $0, or
                    flip to MaiaChat Cloud Credits when a model exceeds local VRAM.
                  </div>
                ) : (
                  turns.map((turn) => (
                    <div
                      key={turn.id}
                      className="rounded-xl border p-3.5 text-sm leading-6 space-y-1.5"
                      style={{
                        background: turn.role === 'user' ? 'var(--raised)' : 'var(--card)',
                        borderColor: 'var(--hairline)',
                      }}
                    >
                      <div className="flex items-center justify-between font-mono text-[11px]" style={{ color: 'var(--text-muted)' }}>
                        <span>{turn.role === 'user' ? 'You' : 'MaiaChat'}</span>
                        {turn.meta && <span>{turn.meta}</span>}
                      </div>
                      <div className="whitespace-pre-wrap">{turn.content}</div>
                    </div>
                  ))
                )}
              </div>

              <div className="flex gap-2 border-t pt-3" style={{ borderColor: 'var(--hairline)' }}>
                <input
                  value={draft}
                  onChange={(e) => setDraft(e.target.value)}
                  onKeyDown={(e) => {
                    if (e.key === 'Enter' && !e.shiftKey) {
                      e.preventDefault();
                      void sendMessage();
                    }
                  }}
                  placeholder="Ask, edit code, or type /review-pr..."
                  className="flex-1 rounded-lg border px-3 py-2 text-sm outline-none"
                  style={{ background: 'var(--card)', borderColor: 'var(--hairline)' }}
                />
                <button
                  type="button"
                  disabled={sending}
                  onClick={() => void sendMessage()}
                  className="inline-flex items-center gap-1.5 rounded-lg px-4 py-2 text-sm font-medium text-white disabled:opacity-50"
                  style={{ background: 'var(--accent)' }}
                >
                  <Send className="h-4 w-4" />
                  <span>{sending ? 'Running' : 'Send'}</span>
                </button>
              </div>
            </section>

            {/* Pane 3: File Inspector & Git Diff */}
            <section className="col-span-4 flex min-h-0 flex-col p-3 gap-3" style={{ borderColor: 'var(--hairline)' }}>
              <div className="flex items-center justify-between text-xs font-mono" style={{ color: 'var(--text-secondary)' }}>
                <span className="inline-flex items-center gap-1.5 truncate">
                  <GitBranch className="h-3.5 w-3.5" />
                  <span>{selectedFile ?? 'Git Diff'}</span>
                </span>
              </div>
              <pre
                className="min-h-0 flex-1 overflow-auto rounded-xl border p-3 font-mono text-xs leading-5"
                style={{ background: 'var(--code)', borderColor: 'var(--hairline)' }}
              >
                {selectedFile ? selectedFileContent : gitDiff || 'No uncommitted diff in workspace.'}
              </pre>
            </section>
          </div>
        )}

        {tab === 'engines' && (
          <div className="flex-1 overflow-y-auto p-6 space-y-6">
            <div className="flex items-center justify-between">
              <div>
                <h1 className="text-xl font-medium">Local Engine Hub</h1>
                <p className="text-sm" style={{ color: 'var(--text-secondary)' }}>
                  Shared declarative catalog across macOS, Windows (CUDA/Vulkan), and Linux (ROCm/CUDA).
                </p>
              </div>
              <button
                type="button"
                onClick={() => void refreshSystem()}
                className="inline-flex items-center gap-2 rounded-lg border px-3 py-1.5 text-sm"
                style={{ background: 'var(--card)', borderColor: 'var(--hairline)' }}
              >
                <RefreshCw className={`h-4 w-4 ${probing ? 'animate-spin' : ''}`} />
                <span>Probe Engines</span>
              </button>
            </div>

            <div className="grid gap-3 md:grid-cols-2">
              {engines.map((entry) => (
                <div
                  key={entry.spec.id}
                  className="rounded-xl border p-4 space-y-2"
                  style={{ background: 'var(--card)', borderColor: 'var(--hairline)' }}
                >
                  <div className="flex items-center justify-between">
                    <span className="font-medium text-sm">{entry.spec.name}</span>
                    <span
                      className="font-mono text-xs"
                      style={{ color: entry.live ? 'var(--done)' : 'var(--text-muted)' }}
                    >
                      {entry.live ? `Live :${entry.spec.defaultPort}` : `Stopped :${entry.spec.defaultPort}`}
                    </span>
                  </div>
                  <p className="text-xs leading-5" style={{ color: 'var(--text-secondary)' }}>
                    {entry.spec.description}
                  </p>
                  {entry.loadedModels.length > 0 && (
                    <div className="font-mono text-[11px]" style={{ color: 'var(--accent-ink)' }}>
                      Loaded: {entry.loadedModels.join(', ')}
                    </div>
                  )}
                </div>
              ))}
            </div>
          </div>
        )}

        {tab === 'models' && (
          <div className="flex-1 overflow-y-auto p-6 space-y-6">
            <div>
              <h1 className="text-xl font-medium">Model Library &amp; VRAM Fit</h1>
              <p className="text-sm" style={{ color: 'var(--text-secondary)' }}>
                Effective model memory: <span className="font-mono tabular-nums">{hardware?.effectiveModelMemoryGb ?? 0} GB</span>.
                Giant weights that exceed local VRAM offer 1-click MaiaChat Cloud Burst.
              </p>
            </div>

            <div className="space-y-3">
              {hfPresets.map((preset) => {
                const tooBig = exceedsLocalCapacity(
                  preset.estimatedRamGb,
                  hardware?.effectiveModelMemoryGb ?? 24
                );
                return (
                  <div
                    key={preset.id}
                    className="rounded-xl border p-4 space-y-3"
                    style={{ background: 'var(--card)', borderColor: 'var(--hairline)' }}
                  >
                    <div className="flex flex-wrap items-center justify-between gap-2">
                      <div>
                        <div className="font-medium text-sm">{preset.name}</div>
                        <div className="font-mono text-xs" style={{ color: 'var(--text-muted)' }}>
                          {preset.id} · ~{preset.estimatedRamGb} GB {preset.format.toUpperCase()}
                        </div>
                      </div>
                      <span
                        className="rounded-md px-2 py-0.5 font-mono text-xs"
                        style={{
                          background: tooBig ? 'var(--accent-subtle)' : 'var(--raised)',
                          color: tooBig ? 'var(--accent-ink)' : 'var(--done)',
                        }}
                      >
                        {tooBig ? 'Cloud Burst Recommended' : 'Fits Locally ($0)'}
                      </span>
                    </div>
                    <p className="text-xs" style={{ color: 'var(--text-secondary)' }}>
                      {preset.recommendedUse}
                    </p>
                    {tooBig && preset.cloudBurstModelId && (
                      <div className="flex items-center justify-between rounded-lg border px-3 py-2 text-xs" style={{ borderColor: 'var(--hairline)', background: 'var(--bg)' }}>
                        <span className="inline-flex items-center gap-1.5" style={{ color: 'var(--text-secondary)' }}>
                          <Cloud className="h-3.5 w-3.5" style={{ color: 'var(--accent-ink)' }} />
                          <span>Too big for local VRAM → Run {preset.cloudBurstModelId} on MaiaChat Cloud</span>
                        </span>
                        <button
                          type="button"
                          onClick={() => {
                            setRouteMode('cloud');
                            setActiveModel(preset.cloudBurstModelId!);
                            setTab('code-studio');
                          }}
                          className="rounded-md px-2.5 py-1 font-medium text-white"
                          style={{ background: 'var(--accent)' }}
                        >
                          Use Cloud Model
                        </button>
                      </div>
                    )}
                  </div>
                );
              })}
            </div>
          </div>
        )}

        {tab === 'archon' && (
          <div className="flex-1 overflow-y-auto p-6 space-y-6">
            <div className="flex flex-wrap items-center justify-between gap-3">
              <div>
                <h1 className="text-xl font-medium">Archon Orchestrator</h1>
                <p className="text-sm" style={{ color: 'var(--text-secondary)' }}>
                  Coordinate parallel coding worktrees with strict safety authority and hard destructive-command blocks.
                </p>
              </div>
              <div className="inline-flex rounded-lg border p-0.5 text-xs" style={{ borderColor: 'var(--hairline)', background: 'var(--card)' }}>
                {(['read-only', 'ask', 'safe-workspace'] as const).map((mode) => (
                  <button
                    key={mode}
                    type="button"
                    onClick={() => setArchonAuthority(mode)}
                    className="rounded-md px-3 py-1.5"
                    style={{
                      background: archonAuthority === mode ? 'var(--raised)' : 'transparent',
                      color: archonAuthority === mode ? 'var(--text)' : 'var(--text-secondary)',
                    }}
                  >
                    {mode}
                  </button>
                ))}
              </div>
            </div>
            <div className="rounded-xl border p-5 text-sm space-y-2" style={{ background: 'var(--card)', borderColor: 'var(--hairline)' }}>
              <div className="flex items-center gap-2 font-medium">
                <ShieldCheck className="h-4 w-4" style={{ color: 'var(--done)' }} />
                <span>Safety guard active ({archonAuthority})</span>
              </div>
              <p className="text-xs leading-6" style={{ color: 'var(--text-secondary)' }}>
                All workspace mutations stay strictly confined inside canonical project roots.
                Destructive commands (`rm -rf`, `sudo`, `git reset --hard`, `git push --force`) are
                blocked unconditionally in Rust before process spawn.
              </p>
            </div>
          </div>
        )}

        {tab === 'media' && (
          <div className="flex-1 overflow-y-auto p-6 space-y-4">
            <h1 className="text-xl font-medium">Media Studio</h1>
            <p className="text-sm" style={{ color: 'var(--text-secondary)' }}>
              Generate images and video locally via ComfyUI (:8188) / stable-diffusion.cpp (:8190),
              or burst to FLUX.2 Pro ZDR on MaiaChat Cloud when local VRAM is busy.
            </p>
            <div className="grid gap-3 md:grid-cols-2">
              {engines
                .filter((e) => e.spec.category === 'media')
                .map((e) => (
                  <div
                    key={e.spec.id}
                    className="rounded-xl border p-4 space-y-1.5"
                    style={{ background: 'var(--card)', borderColor: 'var(--hairline)' }}
                  >
                    <div className="flex items-center justify-between text-sm font-medium">
                      <span>{e.spec.name}</span>
                      <span className="font-mono text-xs" style={{ color: e.live ? 'var(--done)' : 'var(--text-muted)' }}>
                        {e.live ? 'Connected' : `Port ${e.spec.defaultPort}`}
                      </span>
                    </div>
                    <p className="text-xs" style={{ color: 'var(--text-secondary)' }}>
                      {e.spec.description}
                    </p>
                  </div>
                ))}
            </div>
          </div>
        )}

        {tab === 'plugins' && (
          <div className="flex-1 overflow-y-auto p-6 space-y-6">
            <div>
              <h1 className="text-xl font-medium">Portable Plugins (~/.maiachat/plugins)</h1>
              <p className="text-sm" style={{ color: 'var(--text-secondary)' }}>
                Identical portable plugin.json + SKILL.md + commands/*.md format shared with macOS
                Desktop and MaiaChat Web.
              </p>
            </div>

            {pendingTrustPlugin && (
              <div
                className="rounded-xl border p-5 space-y-4"
                style={{ background: 'var(--card)', borderColor: 'var(--accent)' }}
              >
                <div className="flex items-center gap-2 text-sm font-medium">
                  <ShieldCheck className="h-4 w-4" style={{ color: 'var(--accent-ink)' }} />
                  <span>Review permissions before installing {pendingTrustPlugin.name}</span>
                </div>
                <div className="grid grid-cols-3 gap-3 font-mono text-xs">
                  <div>Filesystem: {pendingTrustPlugin.permissions.filesystem}</div>
                  <div>Network: {String(pendingTrustPlugin.permissions.network)}</div>
                  <div>Shell: {String(pendingTrustPlugin.permissions.shell)}</div>
                </div>
                <div className="flex justify-end gap-2">
                  <button
                    type="button"
                    onClick={() => setPendingTrustPlugin(null)}
                    className="rounded-lg border px-3 py-1.5 text-xs"
                    style={{ borderColor: 'var(--hairline)' }}
                  >
                    Cancel
                  </button>
                  <button
                    type="button"
                    onClick={async () => {
                      await installStarterPlugin(pendingTrustPlugin.id, true);
                      setPendingTrustPlugin(null);
                      await refreshSystem();
                    }}
                    className="rounded-lg px-3 py-1.5 text-xs font-medium text-white"
                    style={{ background: 'var(--accent)' }}
                  >
                    Trust &amp; Install
                  </button>
                </div>
              </div>
            )}

            <div className="space-y-2">
              <h2 className="text-sm font-medium">Installed ({installedPlugins.length})</h2>
              {installedPlugins.map((p) => (
                <div
                  key={p.manifest.id}
                  className="flex items-center justify-between rounded-xl border p-4"
                  style={{ background: 'var(--card)', borderColor: 'var(--hairline)' }}
                >
                  <div>
                    <div className="text-sm font-medium">
                      {p.manifest.name}{' '}
                      <span className="font-mono text-xs" style={{ color: 'var(--text-muted)' }}>
                        v{p.manifest.version}
                      </span>
                    </div>
                    <div className="font-mono text-xs" style={{ color: 'var(--text-secondary)' }}>
                      {p.commands.join(' ')}
                    </div>
                  </div>
                  <button
                    type="button"
                    onClick={async () => {
                      await uninstallPlugin(p.manifest.id);
                      await refreshSystem();
                    }}
                    aria-label={`Uninstall ${p.manifest.name}`}
                    className="rounded-lg border p-2"
                    style={{ borderColor: 'var(--hairline)', color: 'var(--danger)' }}
                  >
                    <Trash2 className="h-4 w-4" />
                  </button>
                </div>
              ))}
            </div>

            <div className="space-y-2">
              <h2 className="text-sm font-medium">Official Starter Plugins</h2>
              {starterPlugins.map((p) => (
                <div
                  key={p.id}
                  className="flex items-center justify-between rounded-xl border p-4"
                  style={{ background: 'var(--card)', borderColor: 'var(--hairline)' }}
                >
                  <div className="space-y-1">
                    <div className="text-sm font-medium">{p.name}</div>
                    <div className="text-xs" style={{ color: 'var(--text-secondary)' }}>
                      {p.description}
                    </div>
                  </div>
                  {installedIds.has(p.id) ? (
                    <span className="font-mono text-xs" style={{ color: 'var(--done)' }}>
                      Installed
                    </span>
                  ) : (
                    <button
                      type="button"
                      onClick={() => setPendingTrustPlugin(p)}
                      className="rounded-lg border px-3 py-1.5 text-xs"
                      style={{ borderColor: 'var(--hairline)', background: 'var(--raised)' }}
                    >
                      Review &amp; Install
                    </button>
                  )}
                </div>
              ))}
            </div>
          </div>
        )}

        {tab === 'api-cloud' && (
          <div className="flex-1 overflow-y-auto p-6 space-y-6">
            <h1 className="text-xl font-medium">Local API Server &amp; MaiaChat Cloud Credits</h1>

            {/* Loopback Local API Server */}
            <section
              className="rounded-xl border p-5 space-y-4"
              style={{ background: 'var(--card)', borderColor: 'var(--hairline)' }}
            >
              <div className="flex items-center justify-between">
                <div>
                  <h2 className="text-sm font-medium">Built-in Local OpenAI Server (127.0.0.1 only)</h2>
                  <p className="font-mono text-xs" style={{ color: 'var(--text-muted)' }}>
                    http://{apiStatus.bindAddress}:{apiStatus.port}/v1
                  </p>
                </div>
                <button
                  type="button"
                  onClick={async () => {
                    const next = apiStatus.running
                      ? await stopLocalApiServer()
                      : await startLocalApiServer(apiStatus.port);
                    setApiStatus(next);
                  }}
                  className="rounded-lg px-3.5 py-1.5 text-xs font-medium text-white"
                  style={{ background: apiStatus.running ? 'var(--danger)' : 'var(--accent)' }}
                >
                  {apiStatus.running ? 'Stop Server' : 'Start Server'}
                </button>
              </div>

              <div className="flex gap-2">
                <input
                  value={newKeyLabel}
                  onChange={(e) => setNewKeyLabel(e.target.value)}
                  className="flex-1 rounded-lg border px-3 py-1.5 text-xs"
                  style={{ background: 'var(--bg)', borderColor: 'var(--hairline)' }}
                />
                <button
                  type="button"
                  onClick={async () => {
                    const [plain] = await createLocalApiKey(newKeyLabel);
                    setRevealedKey(plain);
                    setApiKeys(await listLocalApiKeys());
                  }}
                  className="inline-flex items-center gap-1.5 rounded-lg border px-3 py-1.5 text-xs"
                  style={{ background: 'var(--raised)', borderColor: 'var(--hairline)' }}
                >
                  <Key className="h-3.5 w-3.5" />
                  <span>Create Key</span>
                </button>
              </div>

              {revealedKey && (
                <div className="rounded-lg border p-3 font-mono text-xs" style={{ borderColor: 'var(--accent)', background: 'var(--bg)' }}>
                  {redactForRecording(revealedKey, recordingMode)}
                </div>
              )}

              {apiKeys.length > 0 && (
                <div className="divide-y rounded-lg border" style={{ borderColor: 'var(--hairline)' }}>
                  {apiKeys.map((k) => (
                    <div key={k.id} className="flex items-center justify-between px-3 py-2 text-xs">
                      <span className="font-mono">
                        {k.label} · {k.keyPrefix}...
                      </span>
                      {k.active ? (
                        <button
                          type="button"
                          onClick={async () => {
                            await revokeLocalApiKey(k.id);
                            setApiKeys(await listLocalApiKeys());
                          }}
                          style={{ color: 'var(--danger)' }}
                        >
                          Revoke
                        </button>
                      ) : (
                        <span style={{ color: 'var(--text-muted)' }}>Revoked</span>
                      )}
                    </div>
                  ))}
                </div>
              )}
            </section>

            {/* Optional MaiaChat Cloud Credits */}
            <section
              className="rounded-xl border p-5 space-y-4"
              style={{ background: 'var(--card)', borderColor: 'var(--hairline)' }}
            >
              <div>
                <h2 className="text-sm font-medium">MaiaChat Cloud Credits (Optional)</h2>
                <p className="text-xs" style={{ color: 'var(--text-secondary)' }}>
                  Paste an mc_live_ key from https://maiachat.com/settings/billing to burst to 1M-ctx
                  frontier and compliant uncensored ZDR models. Local Studio never requires this.
                </p>
              </div>
              <div className="grid gap-2 sm:grid-cols-2">
                <input
                  value={cloudOrigin}
                  onChange={(e) => setCloudOrigin(e.target.value)}
                  placeholder="https://maiachat.com"
                  className="rounded-lg border px-3 py-1.5 font-mono text-xs"
                  style={{ background: 'var(--bg)', borderColor: 'var(--hairline)' }}
                />
                <input
                  type="password"
                  value={cloudApiKey}
                  onChange={(e) => setCloudApiKey(e.target.value)}
                  placeholder="mc_live_..."
                  className="rounded-lg border px-3 py-1.5 font-mono text-xs"
                  style={{ background: 'var(--bg)', borderColor: 'var(--hairline)' }}
                />
              </div>
              <div className="flex items-center gap-3">
                <button
                  type="button"
                  onClick={() => void connectCloudWallet()}
                  className="rounded-lg px-3.5 py-1.5 text-xs font-medium text-white"
                  style={{ background: 'var(--accent)' }}
                >
                  Check Cloud Balance
                </button>
                <a
                  href={`${cloudOrigin.replace(/\/+$/, '')}/pricing?topup=10`}
                  target="_blank"
                  rel="noopener noreferrer"
                  className="text-xs underline"
                  style={{ color: 'var(--accent-ink)' }}
                >
                  Top up $10 Credits
                </a>
              </div>
            </section>
          </div>
        )}
      </main>
    </div>
  );
}
export default App;
