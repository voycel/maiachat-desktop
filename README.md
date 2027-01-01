# MaiaChat Desktop

**A native, local-first AI workbench for running local LLMs, autonomous coding agents, media generation, and computer control directly on your machine — with zero account required.**

> **Platform Status:** **macOS 15+ (Apple Silicon & Intel)** is open-source and available today. **Windows and Linux desktop versions are actively planned next** — and you can already offload inference and media generation to a Windows or Linux GPU PC over your local network using [Remote GPU Inference](Docs/remote-gpu-inference.md).

This repository contains the **standalone MaiaChat Desktop application** (`Sources/MaiaCore` + `Sources/MaiaChat`, written in pure Swift 6 & SwiftUI with zero external SwiftPM package dependencies). The hosted MaiaChat web platform and cloud backend are not part of this repository; optional MaiaChat Cloud or self-hosted server sign-in remains supported inside the app if you choose to connect it.

---

## Why MaiaChat Desktop?

Most AI desktop apps are thin Electron wrappers around a single cloud API. MaiaChat Desktop is built natively in Swift/SwiftUI for people who run **real local models** every day:

- **100% Local-First (Zero Account Required):** Launch straight into **Local Studio** with your own local models or BYOK API keys (OpenRouter, Anthropic, OpenAI, and more). No login wall.
- **14 Local Engine Integrations:** Auto-detect, monitor, load/unload, and route across **oMLX**, **Ollama**, **LM Studio**, **llama.cpp**, **Unsloth**, **Strata**, **TensorFold**, **Splash**, **Rapid-MLX**, **mlx-serve**, **Magnitude**, **Qwegn**, **Sushi**, and **DankAttn** — complete with Apple Silicon unified memory (UMA) telemetry and hardware-fit hints.
- **Unified Model Library (`~/AI-Models/`):** Manage MLX, GGUF, STQ, and Hugging Face weights across your internal SSD and external drives without duplicating files, plus a built-in Hugging Face downloader.
- **3-Pane Code Studio & Multi-Session Coding Agents:** Run concurrent local coding sessions side by side with workspace file tree, syntax-highlighted diffs, git worktree support, embedded terminal, live web preview, built-in 3D GLB/OBJ viewer, Specialist Roster routing (Planner / Coder / Computer Operator / Fast Utility), and automatic 3-stage context compaction (`/compact`).
- **Archon Policy Kernel (Event-Driven Neuro-Symbolic Orchestrator):** A clean-room 3-tier supervisor across concurrent coding sessions — **Tier 0** deterministic compiled policies (`~/.maiachat/policies.json`), Per-Capability Trust Matrix, `ArchonSafetyGuard` firewall, transient retries, and Mechanical Verification Gate (`git` + build/test checks at 0 tokens in `<5ms`); **Tier 1** fast structured-JSON local triage; and **Tier 2** stateless deep steering with ordered multi-route failover across Local Engines, Subscription CLIs, Cloud APIs, MaiaChat Cloud Credits, and Colab.
- **Google Colab GPUs (Google AI Plus / Pro / Ultra):** Use your paid Colab Compute Units directly inside MaiaChat Desktop across **T4 (16 GB)**, **L4 (24 GB)**, **G4 RTX PRO 6000 (96 GB)**, **A100**, and **H100** GPUs — powered by Google's official `google-colab-cli` over a loopback-only (`127.0.0.1`) SSH tunnel for Chat, Code Studio, Archon, Image Generation (FLUX / SDXL / SD 3.5), Video Generation (LTX-Video / Wan 2.1), and GPU Python execution, complete with optional Google Drive weight caching and a 5-minute idle auto-stop watchdog (with optional Local AI Idle Advisor).
- **Local Media Studio (Images & Video):** Generate images and videos locally using **MFLUX**, **Diffusers**, **stable-diffusion.cpp**, **ComfyUI**, and **mlx-video**, backed by an Ed25519-signed engine catalog (`Sources/MaiaChat/Resources/MediaCatalog/`), built-in model catalog & downloader, persistent queue, and hardware-fit checks.
- **Optional Local Computer Use:** Integrate native macOS desktop and browser control via optional out-of-process **NVIDIA NOCA** (`127.0.0.1` TLS + bearer auth) or **Dexter** bridges, protected by `ComputerUseSafetyGuard`, explicit approval cards, and a global **Panic-Stop (`⌃⌥⎋`)** shortcut.
- **Local OpenAI-Compatible API Server & Remote GPU:** Expose your loaded local chat/image/video models to other local tools on `127.0.0.1` with scoped API keys, or connect a remote Windows/Linux GPU server over HTTPS.
- **Recording Mode (`⌘⇧B`):** One-click privacy mode that masks personal paths, emails, API keys, and remote endpoints when recording videos or streaming.
- **One-Click CLI Launchers:** Launch `claude`, `codex`, `opencode`, `agy`, or `hermes` in Terminal pre-wired to your active local engine and model.

---

## Cross-Platform Roadmap

- [x] **macOS (v2.3.14)** — Native Swift 6 / SwiftUI app for macOS 15+ (Apple Silicon & Intel)
- [x] **Remote Windows / Linux GPU Offloading** — Connect a Windows or Linux GPU machine to macOS MaiaChat Desktop today ([setup guide](Docs/remote-gpu-inference.md))
- [ ] **Windows Desktop App** — Planned next (native local-model hub, Code Studio, Media Studio, and Local API server for Windows/NVIDIA/AMD GPUs)
- [ ] **Linux Desktop App** — Planned alongside Windows for local CUDA/ROCm/Vulkan workflows

Follow releases or open a discussion/issue if you want to help shape or contribute to the Windows and Linux ports!

---

## Quick Start (macOS)

### Prerequisites

- **macOS 15 (Sequoia) or newer**
- **Swift 6.0+** (via Xcode 16+ or Apple Command Line Tools: `xcode-select --install`)
- At least one local inference runtime (optional, e.g. [oMLX](https://github.com/jundot/omlx), [Ollama](https://ollama.com), [LM Studio](https://lmstudio.ai), or [llama.cpp](https://github.com/ggml-org/llama.cpp)) **or** an API key (e.g. OpenRouter)

### Build & Run from Source

```bash
git clone https://github.com/voycel/maiachat-desktop.git
cd maiachat-desktop

# Run the full Swift test suite
swift test

# Build and launch MaiaChat Desktop
swift build -c release
swift run MaiaChat
```

### Build a Standalone `.app` & Universal `.dmg`

```bash
./scripts/build-app.sh 2.3.14 30
```

This creates:
- `dist/MaiaChat.app` (universal `arm64` + `x86_64`, ad-hoc signed by default)
- `dist/MaiaChat-mac-universal.dmg`

To sign with an Apple Developer ID for distribution, set `MAIACHAT_DEVELOPER_ID="Developer ID Application: ..."` before running the script. See [Docs/media-releases.md](Docs/media-releases.md) for offline catalog signing and Apple notarization details.

---

## Using Local Models

1. Launch MaiaChat and click **Open Local Studio** (no account needed).
2. Open **Local Engines** in the sidebar to see detected engines and live Apple Silicon memory headroom.
3. Place or download models into `~/AI-Models/`:
   - `~/AI-Models/mlx/` — MLX models (for oMLX, mlx-serve, Rapid-MLX, etc.)
   - `~/AI-Models/gguf/` — GGUF models (for llama.cpp, LM Studio, Ollama, etc.)
   - Or use the built-in **Hugging Face…** downloader inside the Model Library.
   - To scan an external drive, set `MAIACHAT_EXTERNAL_MODELS_DIR=/Volumes/<YourDrive>/LLM Models` (or click **Scan External** in the Model Library).
4. Load a model in your preferred engine, then switch to **Code Studio** or **Media Studio** and select it from the model picker.

---

## Optional Local Tools & Permissions

All optional local tools install into isolated directories under `~/.maiachat/tools/` only when you choose to install them:

| Tool | Install Location | Purpose |
| :--- | :--- | :--- |
| **NVIDIA NOCA** | `~/.maiachat/tools/noca/` | Local macOS desktop & Chromium browser control over loopback HTTPS (`127.0.0.1:18800/18801`) |
| **Dexter** | `~/.maiachat/tools/dexter/` | Local pointer/vision action runtime (`127.0.0.1:8765`) |
| **Sculta 3D** | `~/.maiachat/tools/sculta/` | Out-of-process parametric 3D mesh CLI (`sculta-3d`) |
| **Google Colab CLI** | Managed via `uv` / `pip3` (`colab`) | Official Apache-2.0 CLI for paid Colab GPU provisioning, live CU monitoring, and `127.0.0.1` SSH tunneling |

If you enable Local Computer Control, macOS requires granting **Accessibility** and **Screen & System Audio Recording** in *System Settings → Privacy & Security*. Press **`⌃⌥⎋` (Control + Option + Escape)** at any time to trigger Panic-Stop.

---

## Architecture Overview

```text
├── Package.swift                  # Swift 6.0 package (zero external SwiftPM dependencies)
├── Sources/
│   ├── MaiaCore/                  # Core non-UI library (Sendable, tested by MaiaCoreTests)
│   │   ├── Archon/                # Event-driven Neuro-Symbolic Policy Kernel, Verification Gate & 3-tier cascade
│   │   ├── Chat/                  # Streaming chat protocol & request types
│   │   ├── Colab/                 # Google Colab GPU controller, loopback worker script, idle watchdog
│   │   ├── LocalAPI/              # Loopback OpenAI-compatible HTTP server & scoped keys
│   │   ├── LocalEngines/          # 14-engine scanner/controller, agent loop, compactor, swarm, bridges
│   │   ├── Media/                 # Signed MediaEngineCatalog, image/video pipelines, hardware fit
│   │   ├── Models/                # Shared Codable domain models
│   │   ├── NOCA/                  # Native HTTPS/TLS bridge & runner for NVIDIA NOCA
│   │   ├── Network/               # Optional cloud/self-hosted API client, Keychain store, PKCE
│   │   ├── RemoteGPU/             # Remote Windows/Linux GPU inference client
│   │   ├── Text/                  # Markdown, syntax highlighting, scheduling utilities
│   │   └── Workspace/             # Git status/diff/worktree manager & dock layouts
│   └── MaiaChat/                  # Native SwiftUI macOS application
│       ├── App/                   # Entry point, windowing, hotkeys, menu bar, notifications
│       ├── Archon/                # Archon Command Workspace UI
│       ├── Colab/                 # Google Colab GPU Studio & global 5-minute idle countdown banner
│       ├── ComputerUse/           # NOCA Computer Control workspace UI
│       ├── LocalEngines/          # 14-Engine Hub & Model Library UI
│       ├── MediaStudio/           # Local Image & Video Studio UI
│       ├── Settings/              # API keys, Local API, Remote GPU, Appearance, Recording Mode
│       ├── Workspace/             # 3-pane Code Studio, Git Diff, Terminal, Web & 3D Preview
│       └── Resources/             # Signed MediaCatalog + Three.js 3D viewer bundle
├── Tests/MaiaCoreTests/           # Comprehensive Swift Testing suite
├── Docs/                          # Media release signing & Remote GPU guides
├── Assets/                        # App icon & DMG install guide
└── scripts/                       # Universal app/DMG build & offline catalog signing scripts
```

---

## Security & Privacy

- API keys, cloud tokens, and remote GPU tokens are stored in **macOS Keychain** — never written to plain-text config files.
- Local API Server and NOCA controllers bind strictly to loopback (`127.0.0.1`).
- Static portability tests enforce zero hardcoded developer paths in `Sources/` and `scripts/build-app.sh`.
- Please report security issues privately per [SECURITY.md](SECURITY.md).

---

## License & Acknowledgments

MaiaChat Desktop is licensed under the **Apache License 2.0** — see [LICENSE](LICENSE) and [NOTICE](NOTICE).

We believe in giving clear credit to the open-source projects whose work inspired or powers parts of this desktop app:

- **[Hermes Agent](https://github.com/NousResearch/hermes-agent)** (MIT) — Inspired the 3-stage context compaction architecture implemented in Swift in `Sources/MaiaCore/LocalEngines/SessionCompactor.swift`.
- **[Three.js](https://github.com/mrdoob/three.js)** (MIT) — Bundled in `Sources/MaiaChat/Resources/Studio3DViewer/viewer_bundle.js` for the local 3D mesh viewer.
- Optional out-of-process tools & ecosystems: [Google Colab CLI](https://github.com/googlecolab/google-colab-cli), [NVIDIA NOCA](https://github.com/NVIDIA/NOCA), [Steelman-Labs Dexter](https://github.com/Steelman-Labs/dexter), [oMLX](https://github.com/jundot/omlx), [llama.cpp](https://github.com/ggml-org/llama.cpp), [Ollama](https://ollama.com), [LM Studio](https://lmstudio.ai), [ComfyUI](https://github.com/Comfy-Org/ComfyUI), [MFLUX](https://github.com/filipstrand/mflux), and [stable-diffusion.cpp](https://github.com/leejet/stable-diffusion.cpp).

See [CONTRIBUTING.md](CONTRIBUTING.md) if you'd like to contribute fixes, new local engine adapters, or help with the upcoming Windows & Linux desktop versions!
