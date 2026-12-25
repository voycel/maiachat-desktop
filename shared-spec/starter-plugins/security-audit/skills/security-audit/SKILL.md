---
name: security-audit
description: Static application security auditor covering authentication boundaries, authorization/IDOR, path traversal, SSRF, injection, cryptographic verification, and hardcoded secrets.
---

# Security Audit Protocol

1. Map trust boundaries: unauthenticated public routes, authenticated session routes, API-key routes, webhook handlers, and filesystem/shell tools.
2. Check every boundary systematically:
   - **AuthN / AuthZ:** verify ownership checks (`userId`) on every read/write/delete query.
   - **Webhooks & Crypto:** verify raw-body HMAC signatures and replay/idempotency protection.
   - **Filesystem & Shell:** verify canonical path confinement (`realpath`), symlink escape blocking, and argument-array spawning (no shell interpolation).
   - **SSRF & Network:** verify scheme allowlists and loopback/IMDS/private-IP blocking on user-supplied URLs.
   - **Secrets & Privacy:** scan for hardcoded API keys, tokens, private keys, or personal `/Users/` paths.
3. Report findings with severity (`Critical / High / Medium / Low`), exact `file:line`, exploit scenario, and concrete patch.
