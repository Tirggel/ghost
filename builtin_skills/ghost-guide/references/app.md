# Ghost Desktop & Web App Overview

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
