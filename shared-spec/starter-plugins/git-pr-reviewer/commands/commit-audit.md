---
name: commit-audit
description: Check staged changes for leaked secrets, debug logs, stray files, and draft a clean conventional commit message.
---
Inspect the staged and unstaged git diff (`git_diff`). Verify there are no `.env` secrets, API keys, personal home paths, or stray debug statements, then draft a concise conventional commit message summarizing why the change was made.
