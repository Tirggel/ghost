---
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
