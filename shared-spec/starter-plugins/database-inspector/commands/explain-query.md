---
name: explain-query
description: Analyze a SQL query or Drizzle query builder call for index usage, N+1 patterns, and lock hazards.
---
Inspect the referenced SQL or Drizzle query in the workspace. Explain the expected query plan, missing indexes, N+1 pitfalls, and transaction isolation hazards, then propose the minimal index or query rewrite.
