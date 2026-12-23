# Contributing to MaiaChat Desktop

Thank you for your interest in contributing to MaiaChat Desktop!

## Areas Where Contributions Are Welcome

- **Local Engine Adapters:** Supporting new Apple Silicon / macOS inference servers and model formats under `Sources/MaiaCore/LocalEngines/`.
- **Bug Fixes & UI Polish:** SwiftUI improvements, accessibility, performance, and Code Studio / Media Studio fixes.
- **Tests:** Expanding unit and integration tests in `Tests/MaiaCoreTests/`.
- **Windows & Linux Planning:** Architecture proposals, cross-platform core abstractions, and feature parity discussions for the upcoming Windows and Linux desktop ports.

## Development Workflow

1. Fork the repository and create a topic branch from `main`.
2. Ensure the project compiles cleanly and all Swift tests pass:
   ```bash
   swift build
   swift test
   ```
3. Follow existing Swift 6 strict concurrency conventions (`Sendable`, actor isolation, no `@unchecked Sendable` unless explicitly justified and lock-protected).
4. Never hardcode local machine paths (e.g., `/Users/...`), secrets, API keys, or personal Apple signing identities. The test suite includes static portability guards to enforce this.
5. If you adapt or incorporate third-party open-source code, ensure the license is compatible with Apache 2.0 and update `NOTICE` accordingly.

## Submitting a Pull Request

- Keep pull requests focused and explain *what* changed and *why*.
- Include test results (`swift test`) and screenshots or short recordings for UI changes.
- By submitting a contribution, you agree that your work will be licensed under the Apache License 2.0 (see `LICENSE`).
