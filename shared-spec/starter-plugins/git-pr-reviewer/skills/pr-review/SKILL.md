---
name: pr-review
description: Structured Git diff and pull request code reviewer that identifies correctness bugs, missing edge-case tests, security regressions, and API contract drift.
---

# Git & PR Review Protocol

1. Inspect the full diff (`git_diff`) and read surrounding context of every modified file (`read_file`) before commenting.
2. Categorize findings strictly by severity:
   - **Blocker:** correctness bugs, data loss, race conditions, auth bypasses, broken public contracts.
   - **Important:** missing tests for new branches, unchecked error paths, performance cliffs.
   - **Nit:** readability or style issues (keep brief).
3. Cite exact file paths and line numbers for every finding and propose a minimal concrete fix.
4. End with a clear verdict (`Approve`, `Approve with nits`, or `Request changes`) and list the verification commands that should run.
