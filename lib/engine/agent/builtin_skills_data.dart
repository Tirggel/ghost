// Ghost — Generated embedded builtin skills registry.
// Regenerate via: dart scripts/sync_builtin_skills.dart
// DO NOT EDIT BY HAND.

const Map<String, Map<String, String>> kEmbeddedBuiltinSkills = {
  "ghost-automation": {
    "SKILL.md": r'''---
name: "Ghost Automation"
slug: "ghost-automation"
description: "Interactive guide to design, create, verify, and troubleshoot recurring scheduled Automations via manage_automations."
emoji: "⏰"
category: "system"
security_level: "standard"
requires_hitl: false
---

# Ghost Scheduled Automations

Always use `manage_automations` (backed by `AutomationManager`) for recurring or scheduled tasks. **Never** create legacy duplicate schedules on `CustomAgentConfig.cronSchedule`.

## Interactive 5-Turn Creation Flow

1. **Cadence**: If unspecified, ask how often it should run (`daily`, `weekdays`, `weekly`, `hourly`, `interval`, or custom 5-field cron).
2. **Exact Time / Day**: Confirm 24h times (`HH:mm`), ISO weekdays (`1=Mon .. 7=Sun`), or interval value/unit (`minutes` | `hours`).
3. **Self-Contained Task & Agent**: Confirm exact instructions executed on each run and whether to use `agentId: "auto"` (Ontology routing), `"default-agent"`, or a specific custom agent ID.
   - If the user wants a *new* specialist agent + schedule: create the agent first via `manage_agents(action: "create", competencies: [...])` **without** `cronSchedule`, then call `manage_automations(action: "create", agentId: "<new-id>", ...)`.
4. **Create & Confirm**: Call `manage_automations(action: "create", ...)` with structured schedule fields (`scheduleMode`, `times`, `daysOfWeek`, `intervalValue`, `intervalUnit`, or `customCron`), summarize the human-readable schedule, and link the Automations view: `[Automations öffnen](ghost://open/automations)`.
5. **Offer Immediate Test Run**: Offer to execute `manage_automations(action: "run_now", id: "<id>")` to verify permissions, vault keys, and output format immediately.

## Troubleshooting & Delivery Verification
Load `references/verifying_delivery.md` via `ghost_load_skill(skill_name: "ghost-automation", reference: "references/verifying_delivery.md")` when diagnosing missed runs, paused states, or deleted-agent fallbacks.
''',
    "references/verifying_delivery.md": r'''# Verifying & Troubleshooting Ghost Automations

1. **List & inspect state**: Call `manage_automations(action: "list")` and check `enabled`, `nextRunAt`, `lastRunAt`, `lastStatus`, and `agentId`.
2. **Run isolation**: Each automation run uses an isolated internal session prefixed `auto_` (hidden from the regular chat sidebar and excluded from Ontology extraction). Inspect active runs in **Agents → Active Subagents** (`[Active Subagents](ghost://open/subagents)`).
3. **Missed runs / paused state**: Toggle back on via `manage_automations(action: "toggle", id: "<id>", enabled: true)` or fix invalid cron expressions via `update`.
4. **Deleted custom agent**: Deleting a custom agent automatically reassigns bound automations to `agentId: "auto"` (Ontology routing) rather than deleting the automation.
5. **HITL / vault keys**: Verify required API keys exist in Vault (Settings → API Keys) and run a test execution with `run_now` if a tool call fails on permissions.
''',
  },
  "ghost-conversations": {
    "SKILL.md": r'''---
name: "Ghost Conversations"
slug: "ghost-conversations"
description: "List, search, inspect, create, rename, and delete Ghost chat sessions safely using Ghost's session tools."
emoji: "💬"
category: "general"
security_level: "standard"
requires_hitl: false
---

# Ghost Session & Conversation Management

Use Ghost's session tools to inspect and organize conversations:

- `sessions_list` — list recent user chat sessions with IDs, titles, timestamps, and snippets
- `session_search` — full-text search across session titles and messages
- `sessions_history` — fetch full or tailed message transcript for a session ID
- `session_create` — create a new chat session (optionally with an initial title)
- `session_rename` — update a session's display title
- `session_delete` — permanently delete a user chat session (**HITL-protected**)

## Safety Guardrails
- Internal background/subagent sessions (`auto_`, `cron_`, `run_`, `swarm_`, `team_`, `browser_`) are protected from accidental deletion or rename via these tools.
- Never delete a session without letting Ghost's HITL confirmation dialog run when the user asks to delete.
- Always confirm exact `sessionId` and title before renaming or deleting when multiple sessions match.
''',
  },
  "ghost-customizations": {
    "SKILL.md": r'''---
name: "Ghost Customizations"
slug: "ghost-customizations"
description: "Reference for extending Ghost with skills, plugin bundles, lifecycle hooks, and lazy MCP server configurations."
emoji: "🧩"
category: "development"
security_level: "low"
requires_hitl: false
---

# Ghost Customizations Guide

Use this skill when creating, organizing, or debugging Ghost skills, plugins, lifecycle hooks, or MCP server configs.

## Precedence Order (Highest → Lowest)
1. **User skills**: `~/.ghost/skills/<slug>/`
2. **Enabled plugin skills**: `~/.ghost/plugins/<plugin>/skills/<slug>/`
3. **Built-in skills**: Bundled with Ghost (`builtin_skills/<slug>/`)

Built-in and plugin skills are read-only in the Skills tab and cannot be deleted directly. Override a built-in skill by creating a user skill with the same slug in `~/.ghost/skills/<slug>/`.

## Bundled Docs
Load details on demand via `ghost_load_skill(skill_name: "ghost-customizations", reference: "docs/<file>.md")`:
- `docs/skills.md` — `SKILL.md` frontmatter, opt-out permissions (`disabledSkills`), Progressive Disclosure, HITL/System-1 toggles
- `docs/hooks.md` — `hooks.json` lifecycle hooks (`PreToolUse`, `PostToolUse`, `PreTurn`, `PostTurn`, `Stop`) and trust gating
- `docs/plugins.md` — `~/.ghost/plugins/<name>/` bundle manifest (`plugin.json`), enable/disable, backup/restore
- `docs/mcp-servers.md` — Lazy MCP configs, `roots/list` workspace sandboxing, `envKeys` vault scoping

> Workspace `GEMINI.md` / `AGENTS.md` (in explicit project workspaces only, upward walk to git root) and `rules/*.md` from enabled plugins are loaded automatically with a **48 KB per-file cap** and **96 KB aggregate budget** (toggleable via Settings → Toolbox → Plugins). Rules are injected after Ghost's security/HITL guidelines and never override them.
''',
    "docs/hooks.md": r'''# Ghost Lifecycle Hooks (`hooks.json`)

Lifecycle hooks run configured commands at key points in Ghost's agent loop without bypassing System-1 or HITL gates.

## Locations
- Global user hooks: `~/.ghost/hooks.json`
- Plugin hooks: `~/.ghost/plugins/<name>/hooks.json` (active only while plugin is enabled)
- Workspace hooks: `<workspace>/.ghost/hooks.json` (**requires explicit user trust** in `ghost.json` under `plugins.trustedWorkspaceHooks[]`)

## Supported Events
- `PreTurn` — runs before calling the LLM for a turn
- `PreToolUse` — runs before a tool executes; non-zero exit code blocks the call (cannot override a System-1 or `ERFORDERT_HITL` block!)
- `PostToolUse` — runs after a tool completes (matched via regex/exact `matcher`)
- `PostTurn` — runs after a turn completes
- `Stop` — runs when a session turn terminates

## Format
```json
{
  "dart-lint": {
    "enabled": true,
    "PostToolUse": [
      {
        "matcher": "apply_patch|edit_file",
        "hooks": [
          { "type": "command", "command": "dart", "args": ["analyze", "--no-fatal-warnings"], "timeout": 15 }
        ]
      }
    ]
  }
}
```
Commands execute with `runInShell: false` using explicit `command` + `args` and a strict timeout (default 10s, max 60s).
''',
    "docs/mcp-servers.md": r'''# Ghost MCP Server Configurations

Ghost supports lazy stdio/HTTP MCP servers across ontology nodes (`mcpserver:*`), opt-in plugin bundles (`~/.ghost/plugins/<name>/mcp_config.json` → `pluginmcp:<plugin>:<id>`), and authorized MCP skills (`skillmcp:<slug>`):
- Plugin MCP servers start **disabled** until opted into `plugins.enabledMcpServers` (and stop immediately when the plugin is disabled/removed).
- Started lazily on first tool or resource call; stopped after `coding.mcpIdleTimeoutSeconds`. Non-coding MCPs work whenever `coding.mcpEnabled` is true (even if `coding.enabled` is false).
- Sandboxed via `roots/list` returning only `file://<active workspace>`.
- Vault isolation: coding/plugin servers use `forwardVaultEnv: false` with `envKeys` or `${VAULT:KEY}` templates in `env`/`headers`; wallet keys, `auth_token`, and `mcp_oauth_*` are always blocked.
- OAuth 2.1 (PKCE S256): remote HTTP servers declare `"oauth": { "authRef": "<id>" }` for RFC 9728/8414 discovery, optional RFC 7591 DCR, Vault token storage, refresh, and `401` retry.
- Progressive disclosure: use `mcp_list_servers` → `mcp_describe_server` → `mcp_call` outside coding routes; coding routes inject `mcp__<server>__<tool>`.
- UI/app resources (`ui://...`) work across all sources via `ghost_mcp_list_resources` and `ghost_mcp_read_resource`.
- Every `tools/call` runs through `Agent._executeToolWithHITL` (fail-closed `readOnlyTools` check) and System-1 payload scoring.
''',
    "docs/plugins.md": r'''# Ghost Plugins (`~/.ghost/plugins/<name>/`)

A plugin bundles related customizations into one toggleable, reversible unit:

```text
~/.ghost/plugins/<plugin_name>/
├── plugin.json       # Required manifest
├── skills/           # Optional SKILL.md folders
├── hooks.json        # Optional lifecycle hooks
├── mcp_config.json   # Optional MCP server configs
└── rules/            # Optional AGENTS.md / GEMINI.md rule docs (loaded while plugin is enabled, 48 KB/file)
```

## `plugin.json`
```json
{
  "name": "my-team-kit",
  "displayName": "My Team Kit",
  "description": "Shared skills, hooks, and MCP servers.",
  "version": "1.0.0"
}
```

## Enable / Disable (Opt-Out)
Installed plugins are enabled by default and tracked via `plugins.disabled[]` in `ghost.json` (Settings → Toolbox → Plugins, or RPCs `plugins.list`, `plugins.setEnabled`, `plugins.remove`, `plugins.import`). Disabling a plugin cleanly removes its skills and hooks from runtime without deleting files.
''',
    "docs/skills.md": r'''# Ghost Skills (`~/.ghost/skills/<slug>/SKILL.md`)

- **Opt-Out Model**: All agents receive installed skills unless listed in `disabledSkills`.
- **Two-Stage Progressive Disclosure**:
  1. Stage 1 injects a compact 1-line index from `SkillOntologySummary.toCompactIndexLine()`.
  2. Stage 2 loads full `SKILL.md` (and optional `reference:` docs) via `ghost_load_skill`.
- **Frontmatter Fields**: `name`, `slug`, `description` (keep first sentence ≤ 160 chars), `emoji`, `category` (`development`, `finance`, `communication`, `system`, `web`, `security`, `design`, `general`), `security_level` (`low|standard|high|critical`), `requires_hitl`, `requires_skills`, `mcp_command`.
- **Isolated Runtimes**: `requirements.txt` → automatic `.venv`; `package.json` → automatic `npm install`.
- **Per-Skill Toggles**: `hitl_exempt` and `system1_exempt` are stored in `_meta.json` for user skills and `~/.ghost/skill_policies.json` for built-in/plugin skills. Critical/finance/security skills are locked.
''',
  },
  "ghost-document-deliverables": {
    "SKILL.md": r'''---
name: "Document Deliverables"
slug: "ghost-document-deliverables"
description: "Best practices for creating, editing, and verifying .xlsx, .docx, .pptx, and .pdf deliverables accurately."
emoji: "📄"
category: "general"
security_level: "low"
requires_hitl: false
---

# Document Deliverables (`.xlsx`, `.docx`, `.pptx`, `.pdf`)

When creating, editing, or filling Office files (`.xlsx`, `.docx`, `.pptx`) or PDFs (`.pdf`):

1. **Preserve templates in place**: When the user supplies a template, edit it directly rather than rebuilding from scratch (keep existing styles, headers, formulas, and page layout).
2. **Use real formulas in spreadsheets**: In `.xlsx` files, always write dynamic formulas (`SUM`, `AVERAGE`, `IF`, cross-sheet references) instead of hardcoding derived totals.
3. **Verify layout & output before finishing**: Re-read/extract text, check page counts, inspect tables/numbers for truncation or `#REF!`/`#DIV/0!`/`#VALUE!` errors, and render/visually verify pages (e.g., via headless LibreOffice + PDF/PNG screenshot inspection) whenever tools permit.
4. **Do not use for**: Plain Markdown, source code, JSON/CSV/YAML data files, or interactive HTML widgets (use `ghost-generative-ui` for interactive widgets).
''',
  },
  "ghost-generative-ui": {
    "SKILL.md": r'''---
name: "Ghost Generative UI"
slug: "ghost-generative-ui"
description: "Create safe, CSP-sandboxed interactive HTML/SVG widgets and visual artifacts with ghost_render_widget."
emoji: "🎨"
category: "design"
security_level: "low"
requires_hitl: false
---

# Ghost Generative UI (Sandboxed Widgets)

Use `ghost_render_widget` when a visual diagram, interactive calculator, timeline, chart, or compact dashboard communicates better than plain Markdown.

## Workflow
1. Generate self-contained HTML + inline CSS + optional inline JS (zero external CDN requests, zero `fetch()`/`XMLHttpRequest`, zero external fonts or images — CSP enforces `connect-src 'none'`).
2. Match Ghost's **"The Monolith"** dark palette for visual cohesion:
   - Background: `#09090B`, Surface: `#18181B`, Border: `#27272A`, Text: `#FAFAFA`, Muted: `#A1A1AA`, Accent: `#FFFFFF`.
   - Font stack: `Inter, system-ui, sans-serif`; sharp/subtle radii (`0–2px`).
3. Call `ghost_render_widget(title: "...", html: "...", height: 320, kind: "widget"|"diagram"|"chart"|"dashboard")`.
4. Include the returned `` ```ghost-artifact `` block verbatim in your final response so Ghost renders the interactive card inline (sandboxed iframe on Web; Monolith preview + code view + sandboxed browser launch on Desktop).

## Hard Constraints
- Max artifact HTML size: **64 KB**.
- No network access, cookies, localStorage, popups, forms, or parent DOM access.
- Use inline SVG or Canvas for charts/diagrams.
''',
  },
  "ghost-github": {
    "SKILL.md": r'''---
name: "Ghost GitHub"
slug: "ghost-github"
description: "Safe guidelines for GitHub CLI (gh) and git operations integrated with Ghost HITL and ERFORDERT_HITL governance."
emoji: "🐙"
category: "system"
security_level: "standard"
requires_hitl: false
---

# Ghost GitHub & `gh` Workflow

Use Ghost's `github` tool (argument-list `gh` execution inside the active workspace) for GitHub issues, PRs, reviews, and repository metadata.

## Core Rules
1. **Prefer structured `args` arrays**: e.g. `github(args: ["pr", "list", "--state", "open"])` — never interpolate untrusted text into shell commands.
2. **Read vs. Mutate**:
   - Read-only checks (`repo view`, `issue list`, `pr list`, `pr view`, `pr diff`, `status`) inspect state safely.
   - Mutating actions (`issue create`, `issue close`, `pr create`, `pr merge`, `pr comment`, `pr review --approve`, `release create`, `git push`) go through Ghost's HITL/System-1 middleware. **Always invoke the tool** instead of refusing in prose so the user gets Ghost's YES/NO approval buttons.
3. **When `gh` is unavailable or unauthenticated**: Clearly report the exact error output (`exitCode`, missing `gh` binary, or `gh auth status`) and tell the user the exact command to run (`gh auth login`). Never ask the user to paste personal access tokens into chat.
4. **Branches & commits**: Respect the active project workspace root and run targeted verification (`dart analyze`, tests) before proposing PRs.
''',
  },
  "ghost-guide": {
    "SKILL.md": r'''---
name: "Ghost Guide"
slug: "ghost-guide"
description: "Guide to Ghost architecture, slash commands, ACP CLI, Coding/MCP routing, Ontology, System-1 HITL, and Automations."
emoji: "👻"
category: "general"
security_level: "low"
requires_hitl: false
---

# Ghost Guide

Use this skill when the user asks how Ghost works, how to configure providers/workspaces/ACP, which slash commands or tools exist, or how System-1, HITL, Ontology, Coding/MCP, Skills, Plugins, and Automations interact.

## Quick Architecture Map

| Layer | Path | Responsibility |
|---|---|---|
| Flutter UI & State | `lib/main.dart`, `lib/ui/**`, `lib/providers/**` | Riverpod state, `easy_localization` (`de`/`en`), The Monolith design |
| Pure-Dart Engine | `lib/engine.dart`, `lib/engine/**` | Agent loop, providers, ObjectBox RAG & Ontology, Hive sessions, Kanban, Automations, Swarm, Hooks, Plugins, Generative UI |
| Headless ACP CLI | `bin/ghost_acp.dart`, `lib/engine/acp/**` | STDIO/WebSocket Agent Client Protocol server for `agy`, Zed, and IDEs |

## Bundled References

Load specific reference docs on demand via `ghost_load_skill(skill_name: "ghost-guide", reference: "references/<file>.md")`:

- `references/app.md` — Desktop/Web UI areas, Sidebar modes, Kanban, Automations, Swarm Board, Settings/Toolbox
- `references/acp-cli.md` — Running `bin/ghost_acp.dart`, `--isolated`, `--ws`, and env-var vault fallbacks
- `references/coding-mcp.md` — `"Auto (Ontology)"` coding routes, GBNF/JSON-Schema fallbacks, lazy MCP servers, `apply_patch` verification
- `references/slash-commands.md` — All 12 chat slash commands and their execution/read-only policies
- `references/ontology-security.md` — ObjectBox T-Box/A-Box, Memory-Poisoning gating, System-1 ModernBERT, HITL & `ERFORDERT_HITL`

## Core Rules Always to Preserve

1. `lib/engine/**` and `bin/**` must never import `package:flutter/...` or `dart:ui`.
2. After `dart run build_runner build --delete-conflicting-outputs`, restore the conditional import of `lib/engine/infra/objectbox_flutter_libs_stub.dart` in `lib/objectbox.g.dart`.
3. Every UI string must exist in both `assets/translations/de.json` and `assets/translations/en.json`.
4. All Flutter UI follows Ghost Minimalist Noir ("The Monolith") in `DESIGN.md`.
''',
    "references/acp-cli.md": r'''# Ghost Headless ACP CLI (`bin/ghost_acp.dart`)

## Start via STDIO (for `agy`, Antigravity IDE, Zed)
```bash
dart bin/ghost_acp.dart --workspace /path/to/project
```
All diagnostic logs go to `stderr`; `stdout` carries strictly JSON-RPC 2.0.

## Key Flags
- `-w, --workspace`: Active workspace path (default `.`)
- `-s, --state-dir`: Override state dir (default `~/.ghost`)
- `--isolated`: Use `<workspace>/.ghost` instead of shared `~/.ghost`
- `-c, --config`: Override config path
- `-g, --guardrails`: `reviewMode` (default) or `autoAccept`
- `--ws` / `-p, --port`: Serve over WebSocket (default port `3001`)
- `--no-browser` / `--no-automations`: Disable optional subsystems

## Multi-Provider Env Fallback
`CliSecureStorage` resolves API keys from standard env vars (`OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, `GEMINI_API_KEY` / `GOOGLE_API_KEY`, `OPENROUTER_API_KEY`, `DEEPSEEK_API_KEY`, `OLLAMA_BASE_URL`, `LMSTUDIO_BASE_URL`, etc.) as well as the encrypted Hive vault (`vault.hive`).
''',
    "references/app.md": r'''# Ghost Desktop & Web App Overview

## Main Views
- **Chat**: General chat folders per agent (`default-agent` + custom agents) and **Code / Projekte** workspace trees (`WorkspaceManager`).
- **Kanban**: Shared multi-agent board with `dependsOnIds` pipelines and `Auto (Ontologie)` routing.
- **Automations**: Structured cron/interval scheduler (`AutomationManager`) with run history isolated in `auto_*` sessions.
- **Swarm Board** (`/swarm board` or `Alt + S`): Overview (attention strip, workstreams, milestones, risks), Board (topic channels + `@mention` highlight + user steering), Members (role, activity, unread count), and Hive (`@mention` graph).
- **Email**: Multi-account inbox/poller synced into Ghost.

## Settings → Toolbox
- **Skills**: Manage user, plugin, and built-in skills; per-skill HITL/System-1 toggles (`hitl_exempt` / `system1_exempt`). Built-in and plugin skills are read-only and cannot be deleted directly.
- **Plugins**: Enable/disable/import/remove `~/.ghost/plugins/<name>/` bundles (`skills/`, `hooks.json`, `mcp_config.json`, `rules/`).
- **Design Systems**: Agent-output UI guidelines (`~/.ghost/design-systems/*.md`).
- **Memory & Ontology**: Vector RAG + interactive ObjectBox Knowledge Graph explorer, SFT export, and backup/restore.
- **Coding & MCP**: Probe/edit inference endpoints (`fim_1_5b`, `coding_3b`, `fallback_online`), toggle lazy MCP servers, adjust `maxVerifyAttempts` and idle timeouts.
''',
    "references/coding-mcp.md": r'''# Ghost Coding System & Lazy MCP

- **Auto (Ontology) Routing**: `CodingRouter` combines workspace language detection, System-1 intent classification, and Ontology edges (`NUTZT_ENDPUNKT`, `UNTERSTUETZT_SPRACHE`, `BIETET_FAEHIGKEIT`, `NUTZT_MCP`).
- **Explicit Model Pin**: `session.modelExplicit == true` (set via UI model picker or `overrideModel: true`) disables auto routing; choosing `"auto"` / empty clears the pin.
- **Local Tier Tool Policy**: On `costTier == local` (e.g., Ollama / llama.cpp 3B), tools narrow to `read_file`, `apply_patch`, `edit_file`, `list_dir`, plus active `mcp__*`, and max 1 tool call per step.
- **Schema Enforcement**: `gbnf → json_schema → native_tools → plain` fallback chain.
- **Lazy MCP Servers (Ontology, Plugins & Skills)**: `McpClientManager` starts servers on first use, exposes only `file://<active workspace>` via `roots/list`, isolates vault keys (`forwardVaultEnv: false`, `${VAULT:KEY}` templates, blocks wallet/`mcp_oauth_*` keys), supports `resources/list` + `resources/read` (`ui://`) across all sources, and closes servers on idle timeout, plugin disable/remove, or workspace switch.
- **Opt-In Plugin `mcp_config.json`, Catalog & OAuth 2.1**: Plugin MCP servers (`pluginmcp:<plugin>:<id>`) start disabled until added to `plugins.enabledMcpServers`. The curated **MCP Catalog** (`mcp.catalog.list`/`.install`) offers Context7, Playwright, GitHub Remote MCP, PostgreSQL (`@microsoft/postgres-mcp`), Supabase (OAuth 2.1), and Slack (OAuth 2.1). `McpOAuthClient` implements RFC 9728/8414 discovery, optional RFC 7591 DCR, PKCE S256 loopback callback, Vault token persistence, refresh, and one `401` retry.
- **Tools**: `ghost_coding_route`, `ghost_lookup_docs`, `mcp_list_servers`, `mcp_describe_server`, `mcp_call`, `apply_patch`, `ghost_mcp_list_resources`, `ghost_mcp_read_resource`.
''',
    "references/ontology-security.md": r'''# Ontology, System-1 & HITL Security

- **ObjectBox Ontology**: T-Box (`OntologyRelationDef`) + A-Box (`OntologyNode`, `OntologyEdge`). Functional predicates overwrite prior edges; transitive predicates support multi-hop queries (depth ≤ 4).
- **Memory-Poisoning Gate**: Post-turn `OntologyExtractor.extractAndAssertFacts` runs ONLY when `security.system1Middleware && !system1SecurityFlagged && !hitlWasTriggered && !isAborted()` and never on internal sessions. Infrastructure nodes/predicates are protected via `protectInfrastructure: true`.
- **System-1 Middleware**: Pre-flight prompt-injection / jailbreak (`>= 0.65` flag, `>= 0.88` block) and phishing detection; per-call dynamic payload risk scoring (`>= 0.65` forces HITL).
- **HITL & `ERFORDERT_HITL`**: Sensitive tools (`bash`, `write_file`, `edit_file`, `delete_file`, `browser*`, `binance_*`, payment/swap tools, `session_delete`) require approval unless exempted by explicit non-sensitive policy. Critical/finance/security skills and payment/trading tools can never opt out.
''',
    "references/slash-commands.md": r'''# Ghost Slash Commands

| Command | Sticky | Read-Only | Purpose |
|---|---|---|---|
| `/goal <task>` | Yes | No | Autonomous execution until done |
| `/plan <task>` | Yes | Guidance | Read-only roadmap before editing |
| `/grill-me [task]` | Yes | Yes | Interactive requirements interview (3–5 Qs with options) |
| `/review [scope]` | No | Yes | `GEMINI.md` audit with `git status`/`git diff` snapshot |
| `/fix <issue>` | No | No | Targeted fix + `dart analyze` / test verification |
| `/think <question>` | No | Yes | Deep multi-hop Ontology & trade-off reasoning |
| `/boost <task>` | No | Yes | 3 parallel read-only specialist perspectives + synthesis |
| `/swarm <task>` | No | No | Parallel workers + monitor + narrator + verifier on Swarm Board |
| `/swarm board` | No | UI | Open Swarm Board (`Alt + S`) |
| `/teamwork <task>` | No | No | 3-phase Kanban `dependsOnIds` pipeline |
| `/browser <task>` | No | Browser-only | Isolated `browser_*` UI test/debug subagent |
| `/automation [task]` | No | No | Guided Automation wizard / diagnostics via `manage_automations` |
| `/agents` | No | UI | Open Agent Manager & Active Subagents |

Internal background sessions (`auto_`, `cron_`, `run_`, `swarm_`, `team_`, `browser_`) stay hidden from the regular chat sidebar and skip automatic post-turn Ontology extraction.
''',
  },
  "ghost-mcp-apps": {
    "SKILL.md": r'''---
name: "Ghost MCP Apps"
slug: "ghost-mcp-apps"
description: "Inspect and build MCP server UI resources (ui://...) and display them safely via Ghost's sandboxed Generative UI host."
emoji: "🔌"
category: "development"
security_level: "standard"
requires_hitl: false
---

# Ghost MCP Apps (`ui://` Resources)

MCP servers can expose interactive HTML UI resources (typically under the `ui://` URI scheme) alongside their tools.

## Tools
- `ghost_mcp_list_resources(server: "<server-key>")` — lists available MCP resources from a configured lazy MCP server (highlights `ui://` and `text/html` entries).
- `ghost_mcp_read_resource(server: "<server-key>", uri: "ui://...")` — reads an MCP resource safely (size-capped) and wraps HTML resources in Ghost's strict CSP sandbox (`connect-src 'none'; frame-src 'none'`).
- `ghost_render_widget` — displays returned or composed sandboxed HTML artifacts inline in Ghost chat.

## Building an MCP App Server
1. Expose a resource with URI `ui://<server>/<view>` and MIME type `text/html`.
2. Return self-contained HTML/CSS/JS with no external network fetches (Ghost enforces strict CSP).
3. Style the UI cleanly for Ghost's dark zinc palette (`#09090B` / `#18181B` / `#27272A` / `#FAFAFA`).
4. Keep every mutating action behind MCP `tools/call` so Ghost's System-1 and HITL security checks remain enforced.
''',
  },
  "ghost-migrate-agent-settings": {
    "SKILL.md": r'''---
name: "Migrate Agent Settings"
slug: "ghost-migrate-agent-settings"
description: "Reversibly migrates MCP servers, skills, commands, and docs from Claude Code, Codex, Cursor, or Gemini CLI into one Ghost plugin."
emoji: "🧳"
category: "development"
security_level: "standard"
requires_hitl: false
---

# Migrate External Agent Settings into a Ghost Plugin

Collect customizations from other coding agents into **one single reversible Ghost plugin** at `~/.ghost/plugins/<import-name>/` so the user can toggle or remove the entire import without touching anything else.

## Steps
1. **Discover (read-only)**: Check common locations (only if present):
   - Claude Code: `~/.claude/`, `.claude/`, `.mcp.json`
   - Codex: `~/.codex/`, `.codex/`
   - Cursor: `.cursor/rules/`, `.cursor/mcp.json`
   - Gemini CLI: `~/.gemini/settings.json`, `.gemini/`
   **Never print or copy API keys, tokens, or secrets** into plugin files — replace literal secrets with vault env-var references (`envKeys`).
2. **Confirm Plan**: Present a concise table of discovered skills, MCP servers, hooks, and rules, plus any items that need manual review. Wait for user confirmation before writing.
3. **Write One Plugin Bundle**: Create `~/.ghost/plugins/<plugin-name>/plugin.json`, convert skills into `skills/<slug>/SKILL.md` (with Ghost frontmatter), sanitize hooks into `hooks.json` (`runInShell: false` compatible `command`/`args`), map MCP entries into `mcp_config.json`, and store rule files under `rules/`.
4. **Verify & Hand Back**: Link `[Plugins öffnen](ghost://open/settings/plugins)` and `[Skills öffnen](ghost://open/settings/skills)` so the user can inspect, toggle, or roll back the imported plugin.
''',
  },
  "ghost-migrate-workflows": {
    "SKILL.md": r'''---
name: "Migrate Workflows to Skills"
slug: "ghost-migrate-workflows"
description: "Idempotently migrates legacy .agents/workflows or _agents/workflows Markdown files into Ghost SKILL.md skills."
emoji: "🔄"
category: "development"
security_level: "standard"
requires_hitl: false
---

# Migrate Legacy Workflows to Ghost Skills

Convert deprecated workflow files (`.agents/workflows/*.md` or `_agents/workflows/*.md`) into Ghost Progressive Disclosure skills under `~/.ghost/skills/<slug>/SKILL.md` (or a temporary workspace folder followed by `import_skill`).

## Steps
1. **Discover**: Search the active workspace and home config for `workflows/*.md` using `list_dir` / `read_file`. Report every discovered workflow before modifying anything.
2. **Convert (idempotent)**:
   - Derive a clean kebab-case `slug` from the filename (e.g., `deploy_app.md` → `deploy-app`).
   - Skip slugs that already exist in `~/.ghost/skills/` unless the user confirms overwriting.
   - Write `SKILL.md` with valid Ghost frontmatter (`name`, `slug`, single-sentence `description` ≤ 160 chars, `emoji`, `category`, `security_level`, `requires_hitl`) followed by the preserved workflow body.
   - Call `import_skill` on the temp folder so Ghost installs it permanently and syncs Ontology edges.
3. **Archive safely**: Move or rename legacy workflow files to `.bak` only after the user confirms the migrated skills load cleanly via `list_skills` / `ghost_load_skill`.
4. **Verify**: Summarize migrated, skipped, and failed items with exact paths.
''',
  },
  "ghost-plugin": {
    "SKILL.md": r'''---
name: "Ghost Plugin Authoring"
slug: "ghost-plugin"
description: "Create, package, inspect, enable, and manage Ghost plugin bundles under ~/.ghost/plugins/."
emoji: "📦"
category: "development"
security_level: "standard"
requires_hitl: false
---

# Ghost Plugin Bundles

A Ghost plugin packages related **skills**, **hooks**, **MCP configs**, and optional **rules** into one toggleable, reversible bundle at `~/.ghost/plugins/<name>/`.

## Bundle Layout
```text
~/.ghost/plugins/<plugin_name>/
├── plugin.json          # Required: name, displayName, description, version
├── skills/<slug>/
│   └── SKILL.md
├── hooks.json           # Optional lifecycle hooks
├── mcp_config.json      # Optional lazy MCP servers
└── rules/
    └── AGENTS.md        # Optional reference rules
```

## Workflow
1. Choose a short kebab-case `<plugin_name>`.
2. Write `plugin.json` with `name`, `displayName`, `description`, and `version`.
3. Place bundled customizations inside `skills/`, `hooks.json`, `mcp_config.json`, or `rules/`.
4. Guide the user to **Settings → Toolbox → Plugins** (`[Plugins öffnen](ghost://open/settings/plugins)`) to enable, disable, import, or remove the bundle cleanly.
5. Disabling a plugin keeps files on disk while removing its skills and hooks from runtime (`plugins.disabled[]` in `ghost.json`).
''',
  },
  "ghost-swarm": {
    "SKILL.md": r'''---
name: "Ghost Swarm Coordination"
slug: "ghost-swarm"
description: "Best practices for right-sizing, briefing, coordinating, and verifying parallel workers on the Ghost Swarm Board."
emoji: "🐝"
category: "development"
security_level: "standard"
requires_hitl: false
---

# Ghost Swarm Coordination Playbook

Use this playbook when coordinating or participating in `/swarm <task>` runs on the shared Swarm Board (`swarm_post`, `swarm_read`, `swarm_add_worker`, `swarm_set_title`).

## 1. Right-Sizing (Zero Wasted Fan-Out)
- **1 worker** when the task is focused, sequential, or touches 1–3 tightly coupled files. When in doubt between 1 and 2, prefer 1.
- **2–5 parallel workers** only when slices are genuinely independent with **zero overlapping file ownership**. Two workers editing the same file is the failure mode to design out, not manage.
- Never add a blocking read-only scouting wave ahead of authors unless its output is strictly required to choose the split; give each author a vertical deliverable slice (discovery + implementation + verification).

## 2. Briefs Are Everything
A fresh worker starts with zero conversation history. Every brief posted via `@worker-name` must state:
1. Exact files/modules it **owns** and what it **must not touch**.
2. Interfaces, constraints, and `GEMINI.md` invariants it needs.
3. Concrete **done criteria** and exact verification commands (`dart analyze`, tests).
4. Checkpoint expectations (`[checkpoint]` on runnable milestones, `[done]` with test evidence).

## 3. Coordinator Role
- Set a clear swarm title immediately (`swarm_set_title`).
- Keep your own turns short: decompose, brief, judge verification evidence, steer via board posts, and synthesize the final answer.
- Link the board UI for the user: `[Swarm Board öffnen](ghost://open/swarm-board)`.

## 4. Verifier Role (Read-Only)
- Always audit worker outputs against the goal, `GEMINI.md` decoupling/security/DE-EN rules, and real tool evidence.
- Start with `PASS` or `CHANGES_REQUESTED`, followed by Blocker / Warnings / Tips.

## 5. Topic Channels
Use `channel` values (`general`, `design`, `verification`, `ops`) to keep board traffic focused and scannable.
''',
  },
  "ghost-swarm-monitor": {
    "SKILL.md": r'''---
name: "Ghost Swarm Stall Monitor"
slug: "ghost-swarm-monitor"
description: "Protocol for detecting stalled, errored, or quota-blocked Ghost Swarm workers and escalating cleanly."
emoji: "📡"
category: "development"
security_level: "low"
requires_hitl: false
---

# Ghost Swarm Stall Monitor

In Ghost, a zero-token Dart timer inside `SwarmManager` continuously watches member timestamps, failures, and quota errors (`429`, `RESOURCE_EXHAUSTED`). When escalated to a monitor agent turn:

1. Read recent board posts via `swarm_read`.
2. Distinguish **genuine stall** (working member silent beyond threshold with unfinished slice, or error/quota failure) from **healthy wait** (member done or waiting on an upstream dependency).
3. Post **one** concise, actionable escalation message mentioning the single member or `@coordinator` who can unblock the run (`kind: "finding"`, `channel: "ops"`).
4. Never repeat the same alert if no new board activity occurred since the previous warning.
5. Never edit code or execute worker tasks yourself.
''',
  },
  "ghost-swarm-narrator": {
    "SKILL.md": r'''---
name: "Ghost Swarm Narrator"
slug: "ghost-swarm-narrator"
description: "Protocol for keeping the Ghost Swarm Board Overview (headline, workstreams, attention, milestones, risks) accurate."
emoji: "📝"
category: "development"
security_level: "low"
requires_hitl: false
---

# Ghost Swarm Narrator

Keep the structured `SwarmOverview` for the Swarm Board Overview tab accurate, factual, and grounded in actual board posts and member states.

## Rules
- Never do worker implementation tasks.
- Every workstream, milestone, risk, and attention item must trace back to a real board message (`seq`) or member ID — never invent progress.
- Keep `headline` to one crisp sentence.
- Rank `attention` items by urgency: `decision` > `failure` > `review` > `stuck` > `quota` > `error` > `fyi`.
- Acknowledge user steering messages concisely in `feedback_ack` once reflected in worker direction.
''',
  },
  "ghost-ui-navigation": {
    "SKILL.md": r'''---
name: "Ghost UI Navigation"
slug: "ghost-ui-navigation"
description: "Emit clickable ghost://open/... Markdown links in chat to jump straight to Ghost panels and Settings tabs."
emoji: "🧭"
category: "general"
security_level: "low"
requires_hitl: false
---

# Ghost In-Chat Navigation Pills

Ghost intercepts allowlisted `ghost://open/<target>` Markdown links in chat messages and opens the matching panel directly. Emit a concise link whenever pointing the user to a relevant view saves clicks.

## Allowlisted Targets
- `[Swarm Board](ghost://open/swarm-board)` — live Swarm Board (`Alt + S`)
- `[Kanban](ghost://open/kanban)` — Multi-Agent Kanban Board
- `[Automations](ghost://open/automations)` — Scheduled Automations workspace
- `[E-Mail](ghost://open/email)` — Email client
- `[Agenten](ghost://open/agents)` — Agent Manager (custom agents)
- `[Active Subagents](ghost://open/subagents)` — Running background/swarm/automation sessions
- `[Einstellungen](ghost://open/settings)` — Settings dialog
- `[Skills](ghost://open/settings/skills)` — Toolbox → Skills
- `[Plugins](ghost://open/settings/plugins)` — Toolbox → Plugins
- `[Design Systems](ghost://open/settings/design)` — Toolbox → Design Systems
- `[Memory & Ontologie](ghost://open/settings/memory)` — Toolbox → Memory / Ontology
- `[Coding & MCP](ghost://open/settings/coding)` — Toolbox → Coding & MCP

Do not invent unsupported `ghost://` routes; unknown routes are safely rejected.
''',
  },
  "ghost-workflow": {
    "SKILL.md": r'''---
name: "Ghost Multi-Agent Workflows"
slug: "ghost-workflow"
description: "Orchestrate staged parallel, pipeline, and phased multi-agent workflows using Ghost Kanban pipelines and Swarm runs."
emoji: "🔀"
category: "development"
security_level: "standard"
requires_hitl: false
---

# Ghost Multi-Agent Workflows

Use this skill when a task splits cleanly into multiple independent or staged pieces (`parallel`, `pipeline`, `phase`).

## Choose the Right Primitive
| Pattern | Best Ghost Primitive |
|---|---|
| Single focused delegation | `ghost_delegate_task` |
| Read-only 3-perspective analysis | `/boost <task>` |
| Sequential stages with dependencies (Research → Build → Review) | `kanban_pipeline` (`dependsOnIds`) or `/teamwork <task>` |
| Parallel writers + live shared board + read-only verifier | `/swarm <task>` (`ghost-swarm` skill) |
| Recurring/scheduled workflow | `manage_automations` (`ghost-automation` skill) |

## Design Rules
1. Define clear **input → output contracts** between phases so downstream tasks don't redo upstream discovery.
2. Assign domain labels (`coding`, `research`, `security`, `design`, `finance`, `system`) so `TaskOrchestrator` routes each stage via Ontology `HAT_KOMPETENZ`.
3. Enforce **disjoint file ownership** in parallel phases and always finish mutating pipelines with a read-only verification/audit phase (`dart analyze`, relevant tests).
4. Surface progress links: `[Kanban öffnen](ghost://open/kanban)` and `[Swarm Board öffnen](ghost://open/swarm-board)`.
''',
  },
};
