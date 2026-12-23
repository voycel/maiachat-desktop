# Security Policy

## Reporting a Vulnerability

Please **do not** open a public GitHub issue for security vulnerabilities, credential leaks, remote code execution, safety-guard bypasses, or privilege escalation bugs.

Instead, report security issues privately via **GitHub Security Advisories** ("Report a vulnerability" in the Security tab of this repository).

Please include:
- A clear description of the vulnerability and affected component(s)
- Minimal reproduction steps or proof of concept
- Any suggested mitigation or patch

## Security Boundaries in MaiaChat Desktop

- **Local-only listeners:** The Local API Server and NVIDIA NOCA bridges bind exclusively to loopback (`127.0.0.1`) with authentication tokens stored securely (Keychain or `0600` local files).
- **Signed media engine catalog:** `Sources/MaiaChat/Resources/MediaCatalog/catalog.json` is verified with Ed25519 (`CryptoKit`) against compiled public keys before installing or upgrading local media engines.
- **Computer Control & Orchestration safety:** Both `ComputerUseSafetyGuard` and `ArchonSafetyGuard` enforce explicit approval gates and a global Panic-Stop (`⌃⌥⎋`) for local desktop control.
- **No secrets in source control:** Private signing keys, API keys, and OAuth client secrets are never stored in this repository.
