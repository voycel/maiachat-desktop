import Foundation

/// Embedded copy of the 5 official Apache-2.0 starter plugins matching `shared-spec/starter-plugins/`
/// so 1-click installs work 100% offline inside MaiaChat Desktop.
public struct StarterPluginDefinition: Identifiable, Hashable, Sendable {
    public var id: String { manifest.id }
    public let manifest: PluginManifest
    public let files: [String: String]

    public init(manifest: PluginManifest, files: [String: String]) {
        self.manifest = manifest
        self.files = files
    }
}

public enum StarterPluginsCatalog {
    public static let all: [StarterPluginDefinition] = [
        StarterPluginDefinition(
            manifest: PluginManifest(
                schemaVersion: 1,
                id: "git-pr-reviewer",
                name: "Git & PR Reviewer",
                version: "1.0.0",
                description: "Structured diff review, regression spotting, commit hygiene checks, and /review-pr slash command.",
                author: "MaiaChat",
                license: "Apache-2.0",
                homepage: "https://github.com/voycel/maiachat-desktop",
                capabilities: PluginCapabilities(
                    skills: ["skills/*/SKILL.md"],
                    commands: ["commands/*.md"]
                ),
                permissions: PluginPermissions(filesystem: .readOnly, network: false, shell: false)
            ),
            files: [
                "skills/pr-review/SKILL.md": """
                ---
                name: pr-review
                description: Structured Git diff and pull request code reviewer that identifies correctness bugs, missing edge-case tests, security regressions, and API contract drift.
                ---

                # Git & PR Review Protocol

                1. Inspect the full diff (`git_diff`) and read surrounding context of every modified file (`read_file`) before commenting.
                2. Categorize findings strictly by severity: Blocker, Important, Nit.
                3. Cite exact file paths and line numbers for every finding and propose a minimal concrete fix.
                4. End with a clear verdict and verification commands.
                """,
                "commands/review-pr.md": """
                ---
                name: review-pr
                description: Review the current working tree or staged git diff for bugs, security risks, and missing tests.
                ---
                Inspect the current workspace diff using `git_diff` and read modified files for context. Report findings grouped by Blocker / Important / Nit with exact file paths, line numbers, concrete fixes, and missing test cases.
                """,
                "commands/commit-audit.md": """
                ---
                name: commit-audit
                description: Check staged changes for leaked secrets, debug logs, stray files, and draft a clean conventional commit message.
                ---
                Inspect the staged and unstaged git diff (`git_diff`). Verify there are no `.env` secrets, API keys, personal home paths, or stray debug statements, then draft a concise conventional commit message.
                """,
            ]
        ),
        StarterPluginDefinition(
            manifest: PluginManifest(
                schemaVersion: 1,
                id: "web-research-fetch",
                name: "Web Research & Synthesis",
                version: "1.0.0",
                description: "Primary-source technical research workflow with citation verification and /research slash command.",
                author: "MaiaChat",
                license: "Apache-2.0",
                homepage: "https://github.com/voycel/maiachat-desktop",
                capabilities: PluginCapabilities(
                    skills: ["skills/*/SKILL.md"],
                    commands: ["commands/*.md"]
                ),
                permissions: PluginPermissions(filesystem: .none, network: true, shell: false)
            ),
            files: [
                "skills/web-research/SKILL.md": """
                ---
                name: web-research
                description: Primary-source technical research methodology for verifying current package versions, API specs, pricing, and architecture trade-offs with explicit dates and source links.
                ---

                # Web Research & Verification Protocol

                1. Prioritize official documentation, release notes, OpenAPI specs, and primary repositories over secondary summaries.
                2. Record exact dates and version numbers for every live fact.
                3. Separate verified facts from estimates or assumptions.
                4. Synthesize findings into a concise comparison table with pros, cons, and links.
                """,
                "commands/research.md": """
                ---
                name: research
                description: Conduct structured primary-source research on a topic and output a comparison matrix with verified facts.
                ---
                Research the requested topic using primary documentation and current specs. Return: (1) Executive answer, (2) Side-by-side comparison table, (3) Risks and edge cases, and (4) Recommended next step.
                """,
            ]
        ),
        StarterPluginDefinition(
            manifest: PluginManifest(
                schemaVersion: 1,
                id: "database-inspector",
                name: "Database Schema Inspector",
                version: "1.0.0",
                description: "Read-only PostgreSQL/SQLite schema review, migration safety audit, and EXPLAIN ANALYZE guidance.",
                author: "MaiaChat",
                license: "Apache-2.0",
                homepage: "https://github.com/voycel/maiachat-desktop",
                capabilities: PluginCapabilities(
                    skills: ["skills/*/SKILL.md"],
                    commands: ["commands/*.md"]
                ),
                permissions: PluginPermissions(filesystem: .workspaceOnly, network: false, shell: false)
            ),
            files: [
                "skills/sql-inspector/SKILL.md": """
                ---
                name: sql-inspector
                description: Read-only PostgreSQL, Drizzle, and SQLite schema inspector for auditing migrations, index coverage, lock risks, foreign keys, and query performance.
                ---

                # Database Schema & Migration Audit Protocol

                1. Inspect Drizzle schema files and SQL migrations in the workspace (`search_files`, `read_file`).
                2. Flag destructive operations (`DROP TABLE`, `TRUNCATE`), locking `ADD COLUMN ... NOT NULL` without default, and missing unique idempotency indexes.
                3. Verify foreign-key `ON DELETE` rules, check constraints, and composite index ordering.
                4. Propose safe additive SQL improvements without mutating live databases.
                """,
                "commands/explain-query.md": """
                ---
                name: explain-query
                description: Analyze a SQL query or Drizzle query builder call for index usage, N+1 patterns, and lock hazards.
                ---
                Inspect the referenced SQL or Drizzle query in the workspace. Explain the expected query plan, missing indexes, N+1 pitfalls, and transaction isolation hazards, then propose the minimal rewrite.
                """,
                "commands/schema-audit.md": """
                ---
                name: schema-audit
                description: Audit database schema and pending SQL migrations for idempotency, constraints, and zero-downtime safety.
                ---
                Audit the workspace schema and recent SQL migrations for additive safety, idempotency (`IF NOT EXISTS`), missing foreign keys or check constraints, and high-lock operations.
                """,
            ]
        ),
        StarterPluginDefinition(
            manifest: PluginManifest(
                schemaVersion: 1,
                id: "security-audit",
                name: "Security & Secrets Auditor",
                version: "1.0.0",
                description: "OWASP Top 10 static audit, auth/SSRF/injection checks, and credential-leak verification.",
                author: "MaiaChat",
                license: "Apache-2.0",
                homepage: "https://github.com/voycel/maiachat-desktop",
                capabilities: PluginCapabilities(
                    skills: ["skills/*/SKILL.md"],
                    commands: ["commands/*.md"]
                ),
                permissions: PluginPermissions(filesystem: .readOnly, network: false, shell: false)
            ),
            files: [
                "skills/security-audit/SKILL.md": """
                ---
                name: security-audit
                description: Static application security auditor covering authentication boundaries, authorization/IDOR, path traversal, SSRF, injection, cryptographic verification, and hardcoded secrets.
                ---

                # Security Audit Protocol

                1. Map trust boundaries: public routes, session routes, API keys, webhooks, and filesystem/shell tools.
                2. Verify ownership checks (`userId`), raw-body webhook signatures, canonical path confinement, argument-array process spawning, SSRF blocking, and zero hardcoded secrets.
                3. Report findings by severity (Critical / High / Medium / Low) with exact `file:line` and concrete patches.
                """,
                "commands/security-scan.md": """
                ---
                name: security-scan
                description: Run a static security and secrets audit across the current workspace or modified files.
                ---
                Audit the current workspace (focusing on API routes, auth handlers, file/shell tools, and recent git changes) for OWASP Top 10 vulnerabilities, path traversal, SSRF, missing authorization checks, and leaked secrets.
                """,
            ]
        ),
        StarterPluginDefinition(
            manifest: PluginManifest(
                schemaVersion: 1,
                id: "local-benchmark-runner",
                name: "Local LLM Benchmark Runner",
                version: "1.0.0",
                description: "Repeatable tok/s, TTFT, and unified memory / VRAM benchmark protocol for local inference engines.",
                author: "MaiaChat",
                license: "Apache-2.0",
                homepage: "https://github.com/voycel/maiachat-desktop",
                capabilities: PluginCapabilities(
                    skills: ["skills/*/SKILL.md"],
                    commands: ["commands/*.md"]
                ),
                permissions: PluginPermissions(filesystem: .workspaceOnly, network: true, shell: true)
            ),
            files: [
                "skills/local-benchmark/SKILL.md": """
                ---
                name: local-benchmark
                description: Standardized local LLM benchmarking methodology measuring cold/warm TTFT, prompt processing speed, decode tok/s, and unified memory / VRAM usage on realistic code and prose workloads.
                ---

                # Local LLM Benchmark Protocol

                1. Record exact hardware & runtime metadata: total UMA/VRAM, engine version, model ID, quantization, and context length.
                2. Confirm no competing background model servers are holding memory.
                3. Run both Code Generation and Long-Context Analysis workloads (1 warmup + 3 timed passes).
                4. Report median TTFT (ms), prefill tok/s, decode tok/s, and peak resident memory (GB).
                """,
                "commands/bench-local.md": """
                ---
                name: bench-local
                description: Benchmark an active local inference server on code generation and report median TTFT, tok/s, and memory usage.
                ---
                Discover the active local OpenAI-compatible server on localhost (oMLX :8000, LM Studio :1234, Ollama :11434, llama-server :8081), run 1 warmup + 3 timed code-generation prompts, and output a clean Markdown table of TTFT (ms), decode tok/s, and memory telemetry.
                """,
            ]
        ),
    ]

    /// Popular verified open-source plugin & Agent Skills GitHub repositories (Claude Code, Hermes Agent,
    /// Anthropic Skills, engineering workflows) that MaiaChat Desktop imports directly via GitHub preview.
    public struct CommunityPluginRepository: Identifiable, Hashable, Sendable {
        public let id: String
        public let name: String
        public let repoURL: String
        public let ecosystem: String
        public let license: String
        public let summary: String

        public init(
            id: String,
            name: String,
            repoURL: String,
            ecosystem: String,
            license: String,
            summary: String
        ) {
            self.id = id
            self.name = name
            self.repoURL = repoURL
            self.ecosystem = ecosystem
            self.license = license
            self.summary = summary
        }
    }

    public static let communityRepositories: [CommunityPluginRepository] = [
        CommunityPluginRepository(
            id: "anthropics-skills",
            name: "Anthropic Agent Skills",
            repoURL: "https://github.com/anthropics/skills",
            ecosystem: "Claude Code · SKILL.md",
            license: "Apache-2.0",
            summary: "Official document & engineering skills (pdf, docx, pptx, xlsx, frontend-design, mcp-builder, skill-creator)"
        ),
        CommunityPluginRepository(
            id: "anthropics-claude-plugins-official",
            name: "Claude Code Official Plugins",
            repoURL: "https://github.com/anthropics/claude-plugins-official",
            ecosystem: "Claude Code",
            license: "Apache-2.0",
            summary: "Anthropic's official Claude Code plugin directory (commands, agents, MCP integrations, plugin-dev)"
        ),
        CommunityPluginRepository(
            id: "nous-hermes-agent",
            name: "Nous Hermes Agent Skills",
            repoURL: "https://github.com/NousResearch/hermes-agent",
            ecosystem: "Hermes Agent · SKILL.md",
            license: "MIT",
            summary: "200+ open-source SKILL.md workflows shipped with Nous Research's Hermes Agent"
        ),
        CommunityPluginRepository(
            id: "nous-hermes-official-plugins",
            name: "Hermes Official Plugins",
            repoURL: "https://github.com/NousResearch/hermes-official-plugins",
            ecosystem: "Hermes Agent",
            license: "MIT",
            summary: "First-party plugins maintained by Nous Research (Home Assistant, Spotify, integrations)"
        ),
        CommunityPluginRepository(
            id: "addyosmani-agent-skills",
            name: "Addy Osmani Agent Skills",
            repoURL: "https://github.com/addyosmani/agent-skills",
            ecosystem: "Agent Skills",
            license: "MIT",
            summary: "Senior-engineer workflow skills (/spec, /plan, /build, /test, /review, /ship)"
        ),
        CommunityPluginRepository(
            id: "mattpocock-skills",
            name: "Matt Pocock Engineering Skills",
            repoURL: "https://github.com/mattpocock/skills",
            ecosystem: "Agent Skills",
            license: "MIT",
            summary: "TDD, systematic bug diagnosis, and TypeScript/code-review agent skills"
        ),
        CommunityPluginRepository(
            id: "anthropics-knowledge-work",
            name: "Anthropic Knowledge Work Plugins",
            repoURL: "https://github.com/anthropics/knowledge-work-plugins",
            ecosystem: "Claude Code",
            license: "Apache-2.0",
            summary: "Role-based plugins for sales, legal, data analysis, product, and engineering"
        ),
    ]
}
