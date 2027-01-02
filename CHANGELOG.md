# Changelog

All notable changes to **MaiaChat Desktop** are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [2.3.16] - 2027-01-02 (Build 32)

### Fixed
- **Eliminated Phantom GGUF Rows Under Empty Ollama & Fixed HTTP 404 `model not found` Routing (`LocalEngineScanner`, `LocalEngineStore`, `DesktopInferenceService`, `StudioRoutePickerView`, `WorkspaceStudioStore`, `LocalEngineHubView`, `WorkspaceStudioView`):**
  - Removed `.ollama` and `.mlxServe` from `LocalEngineScanner.compatibleEngines(for: .gguf)` because raw `.gguf` files on disk cannot be loaded by Ollama's `/api/generate` or `/v1/chat/completions` endpoints without first importing them as Ollama registry tags.
  - Added `LocalEngineStore.usesServerCatalogOnly(_:)` and `resolvedDefaultModelID(for:)` so catalog-backed daemons (`.ollama`, `.omlx`, `.lmstudio`) never fabricate a fake clickable model row from unrelated `~/AI-Models/gguf/` files when they have zero installed models; empty catalog daemons now show a non-clickable `"No models installed in Ollama"` status and disable the engine card's **Code** button.
  - Added fail-fast catalog validation in `DesktopInferenceService.localEndpoint` for `.ollama`, `.omlx`, and `.lmstudio` (supporting Ollama `:latest` shorthand) and automatic route repair in `WorkspaceStudioStore.syncDefaultEngineSelection(from:)` so stale sessions pointing an empty catalog daemon at a downloaded GGUF model automatically re-target the model's native engine (e.g. `llama.cpp`).
  - Verified `started.isLive` in `LocalEngineController.loadModel` for single-model servers so launch failures surface explicit log diagnostics instead of falsely reporting success.

### Added
- **1-Click "On Disk · Ready to Load" Section in Code Studio Model Picker (`StudioRoutePickerView`):**
  - Surfaced downloaded chat-capable local models whose native engine is installed but currently stopped (such as `Agnes-3.1-Pro-MI50-96G-IQ4_XS` on `llama.cpp`) directly inside the Code Studio Model Picker with their native engine name, size, and a 1-click **Load** button that starts the engine with its Best Speed preset and selects it automatically.

## [2.3.15] - 2027-01-01 (Build 31)

### Fixed
- **Prevented Surprise Background Cold-Loading of Huge Unloaded Local Models (`LocalEngineController`, `LocalEngineStore`, `ArchonStore`, `WorkspaceStudioStore`, `WorkspaceStudioStore+Archon`, `ColabStore`, `NOCAStore`):**
  - Added strict resident-only route resolution (`LocalEngineController.loadedChatModelID` / `preferredLoadedLocalRoutes` and `LocalEngineStore.liveEnginesWithLoadedChatModels`) so background automation (Archon Tier-1 triage, Tier-2 fallback, session compaction, and Colab idle advisor) **only** reuses already-loaded local models (ordered lightest footprint first) and never picks an unloaded model from an idle multi-model daemon like `oMLX` (preventing unsolicited 100+ GB cold-loads on top of an active model).
- **Fixed Eject Button for Externally Launched Single-Model Servers & Mid-Load Aborts (`LocalEngineController`, `LocalEngineStore`, `LoadedModelsPopover`):**
  - Updated `LocalEngineController.stopEngine(_:)` so clicking **Eject** on an externally started single-model server (such as `llama-server` on `:8080`, `mlx-serve`, `splash`, `tensorfold`, `sushi`, `qwg`, or `dankattn`) locates the listening PID on that port, verifies the binary name matches the engine, gracefully terminates it (`SIGTERM` → 3 s drain → `SIGKILL`), and raises an explicit error in `unloadModel(_:on:)` if the process could not be stopped instead of silently reporting success.
  - Added **Abort** / **Eject** support for in-flight `loadingModelIDs` in `LoadedModelsPopover`, `LocalEngineStore.unloadAllModels()`, and `LocalEngineController.releaseCompetingGPUSlots(except:)`.
- **Agnes 3.1 Pro Thinking Compatibility & PLE CPU Offload (`LocalDirectClient`, `LocalEngineController`, `EngineDescriptor`):**
  - Normalized `reasoning_effort` (`high` / `max` → `xhigh`) for `agnes` checkpoints whose Jinja template strictly accepts `low`, `medium`, or `xhigh`, plus added automatic one-shot HTTP 400 recovery (`supportedReasoningEffortFallback`) for any local server advertising supported effort levels.
  - Automatically passes `-ot per_layer_token_embd.weight=CPU` whenever `llama-server` launches with `--ple` (keeping massive 51B PLE n-gram tables in host mmap instead of GPU wired RAM) and configures Agnes models with `131072` context and F16/auto KV cache by default.

## [2.3.14] - 2027-01-01 (Build 30)

### Fixed
- **Eliminated 100% CPU Main-Thread Freeze / Spinning Beachball on Launch in Code Studio (`ArchonStore`, `WorkspaceStudioStore+Archon`):**
  - Fixed an infinite SwiftUI `@Observable` render feedback loop where `WorkspaceStudioView.centerChatPane` called `ArchonStore.discoveryOffer(for:)` during `body` evaluation while `config.offerInlineDelegate` was enabled, and `discoveryOffer(for:)` unconditionally wrote to `@ObservationTracked var watchedSessions` via `refreshWatchedSessionsIfStale()`.
  - Made `ArchonStore.discoveryOffer(for:)` completely side-effect-free and `O(1)` by computing a pure single-session snapshot via `WorkspaceStudioStore.watchedSessionSnapshot(for:)` instead of mutating `watchedSessions` or rescanning all sessions and cloud tasks on every SwiftUI frame.
  - Added equality guards in `ArchonStore.refreshWatchedSessions()` and `recomputeUnreadDigest()`, and replaced `Date()` with deterministic task timestamps in `watchedSessionSnapshots(cloudApprovals:)` so unchanged refreshes never trigger redundant SwiftUI view invalidations.
  - Added `ArchonStoreObservationTests` verifying with `withObservationTracking` that `discoveryOffer(for:)` triggers zero `@Observable` invalidations across repeated render passes and `refreshWatchedSessions()` is idempotent when state has not changed.

## [2.3.13] - 2026-12-30 (Build 29)

### Fixed
- **Non-Blocking Folder & File Pickers Across Sheets and Main Windows (`PanelPresenter`, `NewProjectSheet`, `WorkspaceStudioStore`, `WorkspaceStudioView`, `PluginsSettingsTab`, `ScheduledTasksView`, `ModelLoaderSheet`, `HarnessView`, `MediaStudioStore`, `MediaStudioView`, `VideoEditor`):**
  - Replaced all synchronous `NSOpenPanel.runModal()` calls with centralized asynchronous `@MainActor` `PanelPresenter.open(...)` using `beginSheetModal(for:)` on top-level windows and non-blocking `begin(_:)` when already inside a SwiftUI `.sheet` (such as **New Project**), eliminating nested modal runloop hangs and beachballs when clicking **Choose…**, **Open Existing Folder…**, or **Open Folder…**.
  - Added launch-time bundle fingerprint tracking (`PanelPresenter.recordLaunchBundleFingerprint()`) so if `/Applications/MaiaChat.app` is replaced on disk while an older window stays open, MaiaChat detects the stale bundle immediately and offers a 1-click **Relaunch Now** prompt instead of hanging macOS's `openAndSavePanelService` XPC broker.
  - Made the **Parent folder** path field directly editable (with `~` expansion) in **New Project** alongside the async **Choose…** picker.
- **Automated 1-Click Local Engine Updates for oMLX, TensorFold, Ollama & CLI Engines (`LocalEngineController`, `LocalEngineScanner`, `EngineDescriptor`, `LocalEngineStore`):**
  - Replaced browser-only `open https://...` stubs for **oMLX** and **TensorFold** (and `open -a Ollama` for **Ollama**) with real native updaters: **oMLX** now fetches the matching macOS `.dmg` (macOS 26/27 vs macOS 15 Sequoia) from `jundot/omlx`, gracefully stops running `oMLX`, atomically swaps `/Applications/oMLX.app` with rollback protection, and relaunches; **TensorFold** downloads the `macos-arm64.tar.gz` release, verifies `.sha256`, installs into `~/.local/opt/tensorfold-<ver>/`, and atomically updates `~/.local/bin/tensorfold`; **Ollama** upgrades via Homebrew if brew-managed or atomically updates `/Applications/Ollama.app`.
  - Added `~/.magnitude/cli/current`, `~/.unsloth/studio/unsloth_studio/bin`, and `~/.local/share/strata/terminal/current/bin` to the updater `PATH`, cleared `HOMEBREW_NO_AUTO_UPDATE` for Homebrew upgrades, fixed dot-separated prerelease version parsing (e.g. `v0.8.10.dev2`), cleared the update checker cache immediately after updates finish, and stopped falsely reporting `"Updating finished cleanly (exit 0)."` for browser-only links.

## [2.3.12] - 2026-12-29 (Build 28)

### Added
- **Automatic `--ple` Engram / Per-Layer Embedding GGUF Support for `llama.cpp` (`LocalEngineScanner`, `LocalEngineController`, `EngineDescriptor`, `ModelLoaderSheet`):**
  - Automatically detects sibling (or parent-repo) `*Engram*.gguf` and `*PLE*.gguf` lookup-table shards (e.g. `ISTA-DASLab/Hy4.1-flash-GSQ-RCO-GGUF`'s `Hy4.1-flash-Engram-BF16.gguf`, `DeepSeek-V4.1-Flash-Engram`, `Qwen4-PLE`) and attaches `--ple <path>` alongside `--mmproj` when launching `llama-server`, preferring family-matching shards and highest lookup precision (`BF16 > F16 > Q8_0 > Q6_K > IQ4/Q4`).
  - Added a **Companion shards (llama.cpp)** card in `ModelLoaderSheet` showing auto-detected `--ple` Engram/PLE and `--mmproj` vision projector files with sizes, plus an optional **Choose…** file picker to point `--ple` at an Engram file stored on an external SSD while keeping active GPU weights on the internal NVMe SSD.
  - Updated UMA memory fit messaging so SSD-mmap'd Engram/PLE shards do not inflate active Metal GPU memory estimates.

### Fixed
- **Clean Companion GGUF Filtering (`LocalEngineScanner`, `EngineDescriptor`):**
  - Filtered standalone `*Engram*.gguf` and `*PLE*.gguf` shards out of the runnable model library (matching `mmproj*.gguf` handling) using strict token matching so ordinary names never false-positive, and classified `dfly-*` speculative drafter GGUFs as draft models rather than standalone chat models.

## [2.3.11] - 2026-12-28 (Build 27)

### Added
- **Single-Place "Memory & Loaded Models" Popover (`LoadedModelsPopover`, `WorkspaceStudioView`, `ChatView`, `SidebarView`):**
  - Added a clickable **Loaded (N) · X GB free** pill in the Code Studio / Chat composer bar right beside **Computer Use**, made the top-right UMA memory HUD clickable in both Code Studio and Chat, and made the bottom-left sidebar UMA readout clickable from anywhere in the app.
  - Shows a live proportional Apple Silicon UMA memory bar, every model currently loaded or loading across all live local engines (with exact per-model RAM size, engine name/port, origin such as `Started by MaiaChat` vs `Running on Mac`, and `Idle` vs active request count), 1-click **Eject** / **Eject All**, and a **Quick Load** section for running multi-model engines.

### Fixed
- **Real-Time Loaded-Model Sync Across Local Engines (`EngineDescriptor`, `LocalEngineScanner`, `LocalEngineStore`, `StudioRoutePickerView`, `WorkspaceStudioStore`):**
  - Added lightweight loopback-only `refreshLiveEngines()` (zero disk I/O, zero CLI spawns, ~20ms) that tracks per-model `actual_size` / `size_vram` and `is_loading` status from oMLX and Ollama, polling every ~12s in background monitoring, immediately when opening the Model Picker or Memory & Loaded Models popover, and immediately after local runs finish — fixing stale `0 loaded` states after on-demand engine model loads.
- **Eliminated Unexpected External USB Drive Prompts During Background Scans (`MediaModelScanner`, `MediaStudioStore`):**
  - Added pure `readlink` detection (`externalVolumeRoot(forSymlinkAt:)` / `filterUnenabledExternalSymlinkRoots`) so symlinks inside `~/AI-Models/` targeting `/Volumes/<Drive>/...` (such as `~/AI-Models/media/video`) are never dereferenced during Media Studio or Code Studio tool scans unless that external drive is explicitly enabled.

## [2.3.10] - 2026-12-28 (Build 26)

### Added
- **Multi-Select & Batch Delete in Media Studio Library (`MediaGeneration`, `MediaStudioView`):**
  - Added **Select** mode with checkbox overlays on every Library thumbnail, **All** / **None** quick toggles, `⌘`-click multi-select, `⇧`-click range selection, and confirmation-gated **Delete Selected (N)** backed by `MediaJobQueue.deleteMany(_:)` so whole project batches delete from disk in one step.
  - Added a dedicated **Refresh (`↻`)** button inside the Library header.

### Fixed
- **Automatic Library Sync, Orphan Cleanup & Missing-File Deletion (`MediaGeneration`, `MediaStudioView`):**
  - Library now reloads automatically from disk when opening or switching Media Studio tabs, clicking either **Refresh (`↻`)** button, or returning focus to MaiaChat after deleting files or the Library folder in Finder — immediately clearing stale placeholders.
  - `MediaLibrary.read(pruneOrphans: true)` automatically removes orphaned `<uuid>.json` metadata files (and orphaned video poster thumbnails) when the underlying `.png`/`.mp4` was deleted externally, and `MediaJobQueue.reload()` clears finished queue history if the Library folder itself was deleted.
  - `MediaLibrary.delete(_:)` now handles already-missing `.png`/`.mp4` files gracefully without failing.

## [2.3.9] - 2026-12-28 (Build 25)

### Added
- **Full MFLUX 0.25 Flagship Architecture Support (`MediaEngines`, `MediaModelScanner`, `MediaGeneration`):**
  - Expanded MFLUX 0.25 engine discovery, component validation, CLI routing, and per-model step/guidance/reference-image handling for **FLUX 3 Image Klein**, **FLUX.2 Klein 9B / 4B**, **Krea-2 Turbo / Raw**, **Ideogram 4**, **FLUX.1 Krea-dev**, **MOSS-Image SFT / Base**, **FIBO / FIBO 2**, **Anima**, **Iris**, **Ming**, **Boogu**, and **Lens** (including FLUX 3's embedded `text_encoder/tokenizer.json`, Krea-2's root transformer shards, Ideogram 4's `unconditional_transformer`, and omitting `--guidance` on distilled models so MFLUX never exits with a parser error).
- **Expanded Curated Catalog & Live Top 50 Hugging Face Discovery (`MediaModelCatalog`, `MediaModelDownloaderSheet`):**
  - Expanded the **Verified Curated** catalog to 20 verified local MFLUX image models (putting FLUX 3 Image Klein Q8, FLUX.2 Klein 9B BF16/Q8, Krea-2 Turbo Q8, Ideogram 4 8-bit, Full Qwen-Image 2.1 8-bit, FLUX.1 Krea-dev Q8, Z-Image Turbo BF16/Q8, and MOSS-Image SFT 8-bit at the top) plus 5 targeted video bundles.
  - Added a **Popular on HF (Top 50)** live browser for both **Images** and **Video**, sortable by **Most Downloads** or **Most Likes**, with live search, rank numbers (`#1`–`#50`), download/like metrics, `Verified` / `On Disk` / `HF Gated` badges, Move to Trash actions, and automatic preflight compatibility checks before downloading.
- **Delete & Clear Queue Controls (`MediaGeneration`, `MediaStudioView`):**
  - Added `removeJob(_:)`, `clearFinishedJobs()`, and `clearAllJobs()` on `MediaJobQueue` (always preserving saved images and videos in the Library).
  - Added per-job **Delete** (`trash`) buttons on completed, failed, and cancelled queue entries, **Clear Finished** and **Clear All** controls in the Queue header, and an active job count badge on the Queue tab.

### Improved
- **Inline Image Generation Progress in the Images Tab (`MediaStudioStore`, `MediaStudioView`):**
  - Clicking **Generate** now stays in the **Images** tab instead of switching to **Queue**.
  - Displays live progress (`%`, stage/ETA, elapsed seconds, and **Cancel**) both right above the **Generate** button and on the right-hand **Canvas**, automatically displaying the newly generated image in place on completion with quick **Copy image**, **Reveal in Finder**, and **View in Library** actions.

## [2.3.8] - 2026-12-28 (Build 24)

### Added
- **In-app Model Deletion (Move to Trash) across Media Studio & Local Engines (`MediaModelScanner`, `MediaStudioStore`, `MediaModelControls`, `MediaModelDownloaderSheet`, `LocalEngineStore`, `LocalEngineHubView`):**
  - Added confirmation-gated **Delete** (`trash`) buttons directly in the Media Studio model selector (for any local Ready, Missing, or Unsupported model), inside the **Download Local Image & Video Models** sheet next to `On Disk` models, in **Media Engines → Discovered models**, and on unloaded internal-SSD models in **Local Engines → Model Library**.
  - Safely resolves nested video weight files and Hugging Face cache snapshots to their exact model folder (`~/AI-Models/media/{images,video}/<model>`, legacy `~/AI-Models/{images,video}/<model>`, `~/AI-Models/hf-cache/hub/models--*`, or `~/AI-Models/{mlx,gguf,stq,hf}/<model>` including split-shard GGUFs) and moves them to macOS Trash while blocking active queue/loaded models, hidden runtime dirs, and external drives.

### Fixed
- **Removed non-official MFLUX fork Qwen-Image 2.1 models & added weight-map validation (`MediaModelCatalog`, `MediaModelScanner`):**
  - Removed `vanch007/Qwen-Image-2.1-Heretic-mlx-4bit` and `8bit` from the curated catalog (exported by a custom MFLUX fork without `language_model.norm.weight`, which fails official MFLUX 0.25's `_validate_weights`).
  - Added `isIncompleteQwen21TextEncoderWeightMap(_:)` checks in both `MediaModelScanner` and custom-repo preflight so any fork-exported Qwen-Image 2.1 checkpoint missing `norm.weight` is immediately flagged `Unsupported` instead of appearing `Ready`.
- **Sanitized engine diagnostics in Media Studio Queue (`MediaGeneration`):**
  - `LocalEngineController.runMediaCommand` now surfaces a path-redacted exception headline (e.g. `ValueError: text_encoder checkpoint mismatch`) on non-zero engine exits instead of only showing a generic exit code.

## [2.3.7] - 2026-12-28 (Build 23)

### Fixed
- **Verified runnable Media Studio model catalog & targeted file bundles (`MediaModelCatalog`):**
  - Replaced incompatible multi-quantization packs (such as the 59-file / 187 GB `chatrlabs/Qwen-Image-2.1-Uncensored-Omni-Quantized`, 304 GB `unsloth/LTX-2-GGUF`, 175 GB `DoorZekor` GGUF pack, and HTTP 401 dead repos) with live-verified, locally runnable single-model **MFLUX** image pipelines (including `VisualInference/ChatR-Omni-Image-2.1-Uncensored-MLX-8bit`, `EvolMonkey/Sakura-Qwen-Image-2.1-Turbo-Uncensored-mflux-4bit`, `vanch007/Qwen-Image-2.1-Heretic-mlx-4bit`/`8bit`, Z-Image Turbo Q4, FLUX.2 Klein 4B Q4/Q8, ERNIE-Image Turbo Q4, FLUX.1 Schnell 4-bit, and Qwen-Image 2.1 Turbo Q4/8-bit) and targeted multi-file video bundles (`Anes1032/Wan2.2-TI2V-5B-mlx-q8` + offline UMT5 tokenizer, LTX-Video 2B 0.9.8, Wan 2.2 TI2V 5B FP16 & GGUF Q4_K_M, and MiniMax H3 Turbo) that download only required weights.
  - Added Hugging Face Hub API preflight compatibility checks (`inspectRemoteRepo` / `evaluateRemoteRepoFiles`) before downloading custom-pasted repo IDs so multi-quant packs or missing-pipeline repos are caught upfront.
- **Expanded MFLUX 0.25 detection & collapsed multi-file weight packs (`MediaModelScanner`, `MediaEngines`, `MediaGeneration`):**
  - Added `flux2-klein-4b`/`9b` (`mflux-generate-flux2`), `ernie-image-turbo`/`ernie-image` (`mflux-generate-ernie-image-turbo`), `processor/` detection without `model_index.json`, and `mflux_model.json` / `mflux_model_config.json` / `transformer/config.json` parsing.
  - Collapsed top-level multi-file folders containing only non-ready standalone weights into a single folder-level entry instead of spamming the dropdown with 20+ individual broken files.
- **Clean Media Studio model selector & safe Trash cleanup (`MediaModelControls`, `MediaModelDownloaderSheet`, `MediaStudioStore`, `MediaStudioView`):**
  - Filtered the primary `Image model` / `Video model` dropdown to runnable models when at least one runnable model exists, moving unavailable folders into a collapsible **Unavailable on disk** disclosure with **Reveal** and a confirmation-gated **Move to Trash…** action (strictly scoped to `~/AI-Models/media/{images,video}/`).
  - Auto-selects newly downloaded ready models immediately after scan completion.

## [2.3.6] - 2026-12-28 (Build 22)

### Added
- **Full Chat Export, Per-Message Save/Copy, and Multi-Message Selection (`ChatExport`, `ExportFileSaver`, `WorkspaceStudioView`, `ChatView`, `MessageView`, `SidebarView`):**
  - Export an entire conversation as a Markdown (`.md`) or Plain Text (`.txt`) file — or copy the entire chat as clean Markdown — from the Code Studio toolbar, Chat toolbar, and Sidebar thread context menu (including an option to include model reasoning).
  - Added 1-click **Copy**, **Save…** (`.md` / `.txt` format picker), and **Select** actions on every message card.
  - Added **Multi-Message Selection Mode** with checkboxes, Shift-click range selection, quick presets (**Last 5 Agent**, **All Agent**, **All**, **Clear**), and 1-click **Copy Selected** / **Save Selected…** (expanding collapsed silent tool-only groups automatically while selecting).
- **Automatic Code Block Language Detection & Save as File (`CodeFileTypeDetector`, `CodeBlock`):**
  - Detects 35+ code languages from fence labels and content heuristics (HTML with `<title>` filename extraction, SVG, XML, Python, Swift, JS/TS/TSX, JSON, SQL, CSS, Shell, Dockerfile, etc.) and adds a 1-click **Save `.ext`** button directly on every code block header so generated files (e.g. `.html`, `.py`) save with the right extension.
- **Model Eject & Multi-Model Co-Loading (`LocalEngineController`, `LocalEngineStore`, `StudioRoutePickerView`, `LocalEngineHubView`):**
  - Added inline **Eject** (`eject.fill`) icon buttons with live spinners on every loaded model inside the **Models** route picker (`StudioRoutePickerPopover`), every live **Engine Card**, and the **Model Library**, plus a live UMA free-memory strip with **Eject / Eject All**.
  - Added inline co-load (`arrow.down.circle`) controls in the Models picker (`exclusiveGPUSlot: false`) and smart UMA headroom detection in Local Engines so multiple small models can stay co-resident on multi-model engines (oMLX, Ollama, LM Studio) without evicting each other.
  - Extended oMLX unload polling to 10s so large 100+ GB models finish unwiring Metal memory cleanly before UMA telemetry refreshes.

### Improved
- **Smooth Cross-Paragraph Text Selection (`Markdown.groupedSegments`, `MarkdownView`):**
  - Consecutive prose blocks (headings, paragraphs, bullet/numbered lists, blockquotes, and rules) now render as a single unified `AttributedString` inside one selectable `Text` view, fixing the limitation where dragging to select text stopped at a single paragraph boundary.

## [2.3.5] - 2026-12-27 (Build 21)

### Fixed
- **Read-only `run_command` spin-loop detection (`AgentDoomLoopGuard` in `LocalAgentLoopRunner`):**
  - Added conservative shell inspection classification (`isReadOnlyShellCommand(_:)`) so read-only `run_command` calls (`ls`, `find`, `cat`, `grep`, `sed -n`, `curl` GET/HEAD, `tar -t`/`-O`, read-only `sqlite3`, `git status`/`diff`/`log`, `dig`, `nc`, `lsof`, `openssl s_client`) no longer falsely reset `consecutiveNoProgressTurns` while real build/test/edit commands (`swift test`, `npm run build`, `git commit`, `sed -i`, file redirections) continue counting as forward progress.
  - Added interleaved non-failing duplicate detection inside the 12-call rolling window to catch 2-calls-per-turn A/B inspection loops on Turn 3.
  - Added a read-only (`Plan`) mode wrap-up guard (nudge at 16 consecutive read-only turns, pause at 22) and clarified the 10-turn wrap-up nudge so audit/analysis tasks stop exploring and deliver their complete final report instead of looping indefinitely.

## [2.3.4] - 2026-12-27 (Build 20)

### Improved
- **Persistent agent progress narration in Code Studio (`StudioMessageStreamGrouper`, `WorkspaceStudioView`, `LocalAgentLoopRunner`):**
  - Assistant turns that include user-facing progress narration (such as *"Let me pull..."*, *"Let me check..."*, *"Let me review..."*) are no longer swallowed into collapsed `StudioToolPhaseGroupView` pills after 3 turns — they stay visible in chronological order as the chat scrolls down so you always have the full picture of what the agent did, while raw shell commands and file contents remain hidden (showing only compact deduplicated tool-name chips such as `read_file ×3`).
  - Only consecutive silent tool-only turns (empty narrative, and reasoning hidden or empty) collapse into a quiet phase summary pill.
  - Preserved the full uncompacted user-facing transcript (all earlier narration turns and reasoning) in `LocalAgentLoopRunner` even when mid-run context compaction triggers during long audits.
- **Persistent Reasoning visibility toggle (`WorkspaceStudioStore`, `StudioPersistedSettings`, `WorkspaceStudioView`):**
  - Added a 1-click **Reasoning** visibility toggle (`showReasoning`, persisted across restarts) in the Code Studio toolbar so model reasoning can stay expanded across both live streaming turns and completed message cards (with per-turn expand/collapse still supported, and manually expanded live reasoning staying open across turns).

## [2.3.3] - 2026-12-27 (Build 19)

### Fixed
- **Swift Law-of-Exclusivity crash on local agent completion (`WorkspaceStudioStore`):** Fixed a deterministic `SIGABRT` (`_swift_reportExclusivityConflict` / simultaneous modify + read on `@Observable` `sessionRuntimes`) in `WorkspaceStudioStore.handleAgentEvent(_:forSessionID:)` when handling `.completed` events (`sessionRuntimes[sid]?.status = sessionRuntimes[sid]?.pausedRunNotice != nil ? .paused : .idle`). Multi-field `sessionRuntimes` updates now use a copy-modify-write helper (`updateSessionRuntime(_:_:)`), avoiding overlapping accesses while keeping token-streaming `+=` appends in-place.
- **App-layer regression tests (`MaiaChatTests`):** Added a `MaiaChatTests` test target in `Package.swift` with `WorkspaceStudioStoreExclusivityTests` covering normal `.completed`, paused `.completed`, and background session lifecycle + `.failed` transitions.

## [2.3.2] - 2026-12-25 (Build 18)

### Added
- **Google Colab GPU Integration (`Sources/MaiaCore/Colab/`, `Sources/MaiaChat/Colab/`):**
  - First-class **Colab** source tab in the Model Route Picker (`StudioRouteCategory.googleColab`), dedicated **Google Colab Studio** workspace, Settings tab, and Local Engines summary card.
  - Wraps Google's official Apache-2.0 `google-colab-cli` with verified paid Compute Unit gating (`currentBalance > 0`), live CU/hr telemetry, automatic GPU fallback (RTX PRO 6000 G4 96 GB / H100 / A100 / L4 / T4), Ed25519 SSH key generation, and a loopback-only (`127.0.0.1`) multiplexed SSH tunnel.
  - Ships a self-contained authenticated Python worker (`ColabWorkerScript`) serving `/v1/chat/completions`, `/v1/images/generations`, `/v1/videos/*`, `/v1/colab/models/*`, `/v1/colab/drive/sync`, and `/v1/colab/exec` with `hf_transfer` acceleration and optional Google Drive weight persistence.
  - Multi-layer idle Compute Unit protection (`ColabIdleWatchdog` + `ColabIdleWarningBanner`): deterministic activity tracking (including Archon v2 supervision heartbeats), optional Local Small-Model Idle Advisor, global 5-minute countdown banner, and automatic `colab stop` on idle expiry or app quit.
- **Media Model Catalog & Downloader (`MediaModelCatalog`, `MediaModelDownloaderSheet`):** Added curated model catalog discovery and an in-app model downloader for local Media Studio workflows.
- **Sidebar, Plugins & Sign-In Improvements (`SidebarView`, `PluginManager`, `StarterPluginsCatalog`, `SignInView`):** Added expandable project-grouped session tree, session rename/archive/split/copy transcript actions, starter plugins catalog, and improved Sign-In / API error diagnostics.

### Changed
- **Archon v2 — Clean-Room Neuro-Symbolic Policy Kernel (`Sources/MaiaCore/Archon/`, `Sources/MaiaChat/Archon/`):** Replaced the legacy polling/prose-lesson orchestrator completely with an original, event-driven 3-tier architecture:
  - **Tier 0 Symbolic Policy Engine (`<5ms`, 0 tokens):** Deterministic `ArchonSafetyGuard`, compiled user policies synced to portable `~/.maiachat/policies.json` (`shared-spec/archon-policy-schema.json`), Per-Capability Trust Matrix (7 orthogonal capabilities with permanently hard-locked destructive/secret/GUI tier), deterministic transient-error retry budgets, and 1-click **"Approve & Compile Auto-Rule"** cards.
  - **Mechanical Verification Gate (`MechanicalVerificationGate`):** Inspects real `git status`/`git diff` and executes vetted workspace build/test checks to catch false completion claims deterministically at 0 LLM tokens.
  - **Tier 1 Fast Local Triage & Tier 2 Deep Steering (`DecisionPacketBuilder`, `ArchonSupervisionKernel`):** Stateless per-incident JSON-schema packets (zero endless chat thread, zero context rot) supporting Local Engines, Subscription CLIs, Cloud APIs, MaiaChat Cloud Credits, and Colab routes with ordered failover and rate-limit cooldowns.
  - **Immutable Audit Ledger (`ArchonPersistenceStore`):** Appends every decision receipt to `0600` `archon-decisions.jsonl` and displays live Tier-0 ratio, tokens saved, and verification receipts in the upgraded Studio Graphite Command Center.
- **Notices & Licensing (`NOTICE`, `README.md`):** Removed the Cloudroom notice after completing the clean-room Archon v2 replacement with zero remaining third-party orchestrator code.

## [2.2.3] - 2026-12-24 (Build 15)

### Added
- **Split-shard GGUF collapsing in Model Library (`LocalEngineScanner`):** Multi-part GGUF releases (such as `*-00001-of-00002.gguf` / `*-00002-of-00002.gguf`, including Tencent `Hy4.1-flash` builds with a shared 35.6 GB Engram shard) now collapse into a single Model Library entry with summed disk size instead of listing each shard separately.
- **Automatic sibling `mmproj` multimodal projector wiring (`LocalEngineController`):** When launching `llama-server` for a GGUF model whose folder contains a sibling `mmproj*.gguf` projector (preferring `Q8_0` → `BF16` → `F16`), MaiaChat Desktop automatically passes `--mmproj <path>` alongside `-b 2048 -ub 2048` so 1080p vision prompts do not trip default `-ub 512` chunk errors.
- **Hybrid-MLA Best Speed preset (`EngineDescriptor`):** Added tailored `llama.cpp` acceleration defaults for hybrid-MLA architectures (`Hy4`, `Hunyuan`, `DeepSeek-V4`): `65,536` context window, automatic KV precision (`kvQuant: .auto`), Flash Attention (`-fa on`), single slot (`-np 1`), `--jinja`, and `--alias`.
- **Regression test coverage (`LocalEngineCatalogTests`):** Added `shouldCollapseSplitGGUFShardsAndPassJinjaAndMMProjToLlamaServer` verifying split-shard collapsing, summed byte sizing, binary priority, and `llama-server` argument assembly.

### Changed
- **`llama-server` binary discovery priority (`EngineDescriptor`):** Checks `~/.local/bin/llama-server` ahead of `/opt/homebrew/bin/llama-server` and `/usr/local/bin/llama-server` so newer source-built `llama.cpp` releases (e.g. `b13681+` / `b13683` required for `Hy4.1-flash`) are selected automatically.
- **Default build metadata (`scripts/build-app.sh`, `README.md`):** Updated default bundle version to `2.2.3` (build `15`).

## [2.2.2] - 2026-12-23 (Build 13)

### Added
- Initial public open-source release of **MaiaChat Desktop** for macOS 15+ (Apple Silicon & Intel).
- Native Swift 6 / SwiftUI Local Studio supporting 14 local AI engines, unified `~/AI-Models/` library, 3-pane Code Studio, Archon autonomous orchestrator, Local Media Studio, optional local Computer Use (NOCA / Dexter), local OpenAI-compatible API server, Recording Mode (`⌘⇧B`), and one-click CLI launchers.

### Fixed
- Eliminated stdout chunk race in `LocalAgentLoopRunner.runShellCommand`.
- Improved Swift 6.3 CI compatibility (`#expect` boolean locals, `Toggle` binding closure, `ChatActiveCardsView` type-checking).
