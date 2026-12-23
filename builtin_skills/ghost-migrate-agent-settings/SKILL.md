---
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
