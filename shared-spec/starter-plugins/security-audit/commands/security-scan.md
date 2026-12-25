---
name: security-scan
description: Run a static security and secrets audit across the current workspace or modified files.
---
Audit the current workspace (focusing on API routes, auth handlers, file/shell tools, and recent git changes) for OWASP Top 10 vulnerabilities, path traversal, SSRF, missing authorization checks, and leaked secrets. Output findings ordered by severity with file:line references.
