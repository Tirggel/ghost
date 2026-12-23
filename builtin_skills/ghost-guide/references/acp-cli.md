# Ghost Headless ACP CLI (`bin/ghost_acp.dart`)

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
