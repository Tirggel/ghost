# Ghost Plugins (`~/.ghost/plugins/<name>/`)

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
