MaiaChat Desktop for macOS (Universal — Apple Silicon & Intel, macOS 15+)
=========================================================================

1. INSTALL
----------
- Open MaiaChat-mac-universal.dmg.
- Drag MaiaChat.app into the Applications folder shortcut.
- Eject the disk image and open MaiaChat from /Applications.

2. FIRST LAUNCH (AD-HOC SIGNED BUILD)
-------------------------------------
If you built MaiaChat locally without an Apple Developer ID notarization
certificate, macOS Gatekeeper may block it on first open:

  Option A (System Settings — recommended):
  1. Double-click MaiaChat in /Applications (dismiss the warning dialog).
  2. Open System Settings -> Privacy & Security.
  3. Scroll to the Security section and click "Open Anyway" next to MaiaChat.
  4. Authenticate with Touch ID or your Mac password and confirm Open.

  Option B (Terminal one-liner to clear the download quarantine flag):
    xattr -dr com.apple.quarantine /Applications/MaiaChat.app

3. ZERO-SETUP STARTUP (LOCAL OR CLOUD)
--------------------------------------
MaiaChat launches cleanly on a brand-new Mac with zero pre-installed AI tools:
- Local Apple Silicon models: click Open Local Studio, then open Local Engines
  to install or start oMLX, Ollama, LM Studio, or llama.cpp. Models live in
  ~/AI-Models/.
- Cloud / BYOK API keys: open Settings -> API Keys (e.g. OpenRouter) or sign in
  optionally to MaiaChat Cloud / a self-hosted server.
- Multi-Model Specialist Roster: open Code Studio -> Agent Settings (sliders
  icon) to assign separate Planner, Coder, Computer Operator, and Fast Utility
  models.

4. OPTIONAL LOCAL TOOLS & COMPUTER CONTROL PERMISSIONS
------------------------------------------------------
Inside Code Studio / Computer Use you can optionally install isolated local tools:
- NVIDIA NOCA         -> installs into ~/.maiachat/tools/noca/ (requires uv)
- Dexter Computer Use -> installs into ~/.maiachat/tools/dexter/ (requires uv)
- Sculta 3D           -> installs into ~/.maiachat/tools/sculta/ (requires Node.js)

If you enable Local Computer Control, macOS requires two explicit permissions:
  1. System Settings -> Privacy & Security -> Accessibility -> enable MaiaChat
  2. System Settings -> Privacy & Security -> Screen & System Audio Recording -> enable MaiaChat

Tip: Press Control + Option + Escape at any time to immediately halt local
Computer Control.
