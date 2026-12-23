---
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
