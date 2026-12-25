---
name: schema-audit
description: Audit database schema and pending SQL migrations for idempotency, constraints, and zero-downtime safety.
---
Audit the workspace schema and recent SQL migrations for additive safety, idempotency (`IF NOT EXISTS`), missing foreign keys or check constraints, and high-lock operations.
