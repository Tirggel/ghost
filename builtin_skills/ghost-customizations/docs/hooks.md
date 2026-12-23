# Ghost Lifecycle Hooks (`hooks.json`)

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
