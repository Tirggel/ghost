# 🧑‍💻 Coding System — Local Models, Ontology Routing & MCP

Ghost can drive local coding models and language tooling in addition to the
regular online providers. Everything is configured in the **Ontology**, so it is
exported and restored together with `ontology_backup.json` and never becomes a
hidden second source of truth.

> [!NOTE]
> The coding subsystem is part of the **beta** feature set. It is enabled by
> default, but a missing local server never slows a turn down: local endpoints
> are probed with a 500 ms timeout and the router falls back to the default
> provider.

---

## 1. Prerequisites

You need at least one local inference endpoint. The seeded defaults target
[Ollama](https://ollama.com/); llama.cpp and any OpenAI-compatible server work
as well.

### Ollama (default)

```bash
ollama serve
ollama pull qwen2.5-coder:1.5b-base   # FIM completion, 8k context
ollama pull qwen2.5-coder:3b          # patches and tests, 16k context
```

### llama.cpp

Start `llama-server` with the OpenAI-compatible API, then add the endpoint under
**Settings → Toolbox → Coding & MCP** (or edit the seeded endpoint):

```bash
llama-server -m qwen2.5-coder-3b-instruct-q4_k_m.gguf \
  --host 127.0.0.1 --port 8080 --ctx-size 16384
```

- **Base URL:** `http://localhost:8080/v1`
- **Provider type:** `llama_cpp`
- **FIM mode:** `infill` (uses `/infill`); Ollama uses `generate` with
  `/api/generate`

The matching provider card and API-key entry are available under
**Settings → API Management**:

![llama.cpp provider configured in API Management](ui-preview/api_keys_llama_cpp.png)

### MCP language servers (optional)

The Dart/Flutter MCP server (`dart mcp-server`) is seeded enabled. Python and
TypeScript MCP servers are seeded **disabled** until you provide a valid command
and executable environment.

---

## 2. Configure the Coding Engine

Open **Settings → Toolbox → Coding & MCP**. The tab shows the master switch,
live endpoint health, the lazy MCP servers and the verification limits.

![Session model picker with llama.cpp selected](ui-preview/session_model_llama_cpp.png)

Typical first configuration:

1. Keep **Activate local coding engine** enabled.
2. Verify the two seeded Ollama endpoints:
   - `Local FIM 1.5B` → `qwen2.5-coder:1.5b-base` (8k context, GBNF, FIM)
   - `Local Coding Agent 3B` → `qwen2.5-coder:3b` (16k context, native tools)
3. Press **Check now**; the status chip turns **Online** when the server answers.
4. Optionally pin the local model as the default for a specific agent in the
   session model dialog. Without a pin, **Auto (Ontology)** keeps routing per
   task.

![Pin a model as default for an agent](ui-preview/session_model_agent_default.png)

> [!IMPORTANT]
> A fixed model chosen in the session model dialog is an **explicit pin** and
> disables coding routing for that session. `Auto (Ontology)` removes the pin and
> lets the router choose provider, model and tools itself.

---

## 3. Ontology Model

The infrastructure is stored as generic `OntologyNode`s and edges — no new
ObjectBox entity classes are generated for coding.

| Entity type | Canonical key | Purpose |
|---|---|---|
| `CodingAgent` | `codingagent:inline\|local\|architect` | Inference-level routing target |
| `InferenzEndpunkt` | `endpoint:fim_1_5b\|coding_3b\|fallback_online` | Provider, model, context and schema mode |
| `CodingFaehigkeit` | `capability:inline_fim\|single_file_patch\|unit_test_gen\|multi_file_architecture` | Capability nodes |
| `McpServer` | `mcpserver:dart\|python\|typescript` | Lazy stdio/HTTP MCP server |
| `McpFaehigkeit` | `mcp:dart_sdk`, … | Tools a server provides |
| `ProgrammingLanguage` | `language:dart`, … | Languages a server supports |

| Predicate | Domain → Range | Meaning |
|---|---|---|
| `NUTZT_ENDPUNKT` | `CodingAgent` → `InferenzEndpunkt` | Routing candidate |
| `HAT_KOMPETENZ` | `CodingAgent` → `CodingFaehigkeit` | What the agent can do |
| `UNTERSTUETZT_SPRACHE` | `McpServer` → `ProgrammingLanguage` | Language filter for MCP |
| `BIETET_FAEHIGKEIT` | `McpServer` → `McpFaehigkeit` | Tools exposed by the server |
| `NUTZT_MCP` | `CodingAgent` → `McpServer` | Attach this server to the agent |

All coding entity types and predicates are **governance-protected**:
conversation fact extraction cannot create, relabel or rewire them. Only the
seeder and the Coding settings/RPC write infrastructure nodes. Backups still
include everything, and `CodingOntologySeeder` repairs missing nodes after a
restore.

---

## 4. Routing ("Auto (Ontology)")

`CodingRouter` combines three signals:

1. **Workspace language detection** — file extensions and manifests, ignoring
   `.git`, `build`, `node_modules`, `.venv` and `.dart_tool`.
2. **System-1 intent check** — a fast local cross-encoder picks one of the four
   capabilities (threshold `0.55`), with a heuristic fallback.
3. **Ontology edges** — which `CodingAgent` can serve that capability, which
   endpoint is online and which MCP server matches the detected languages.

Routing rules:

- Local endpoints are probed with a **500 ms connect timeout** and a 30 s cache.
- `multi_file_architecture` escalates to `codingagent:architect` when no local
  3B capability is reachable.
- No matching endpoint → the default provider is used exactly as before the
  coding subsystem existed.
- Short follow-ups (`yes`, `ok`, `continue`, …) keep the active coding route
  stored in the assistant message metadata.
- Local coding turns restrict tools to `read_file`, `apply_patch`, `edit_file`,
  `list_dir` and the active `mcp__*` tools. `bash`/`terminal` are intentionally
  absent so small models patch files instead of trying `sed -i`.

The router logs one line per turn:
`Coding route: capability=… agent=… endpoint=… model=… tier=… mode=… escalated=…`.

---

## 5. MCP Servers (Ontology, Plugins, Catalog & OAuth 2.1)

MCP servers support **stdio** and **Streamable HTTP** transports across three sources (`source`):
- **`ontology`**: `McpServer` nodes (`mcpserver:dart|python|typescript`), seeded or managed manually.
- **`plugin`**: `~/.ghost/plugins/<name>/mcp_config.json` (`pluginmcp:<plugin>:<id>`), strictly **opt-in** via `plugins.enabledMcpServers` (newly imported/installed servers always start `enabled: false`).
- **`skill`**: Authorized user skills defining `mcp_command` (`skillmcp:<slug>`).

Security and lifecycle rules:

- Started lazily on the first tool/lookup call; stopped after `idleTimeoutSeconds` (default `120`) or immediately when the owning plugin is disabled/removed.
- At most `maxConcurrentMcpServers` (default `3`) run at once; failures trigger a 5-minute cooldown.
- Servers only see the active workspace as MCP `roots` (`file://<workspace>`).
- **Vault isolation**: Coding and plugin servers run with `forwardVaultEnv: false` and receive only declared `envKeys` or `${VAULT:KEY}` templates inside `env`/`headers` (no accidental Bearer fallback). Wallet/internal keys (`wallet_private_key`, `wallet_seed`, `wallet_mnemonic`, `binance_secret_key`, `auth_token`, `_*`) and `mcp_oauth_*` are always blocked.
- **OAuth 2.1 (PKCE S256)**: Remote HTTP MCPs with `oauth.authRef` support discovery (RFC 9728 / RFC 8414), optional Dynamic Client Registration (RFC 7591), a `127.0.0.1:0` loopback callback with constant-time `state` verification, Vault persistence (`mcp_oauth_<authRef>`), automatic refresh, and a single `401` refresh retry. Status payloads never expose tokens.
- **Progressive disclosure & non-coding usage**: Plugin/user MCP servers remain usable even when `coding.enabled: false`, as long as `coding.mcpEnabled: true`. Coding routes inject up to 24 `mcp__<server>__<tool>` definitions; outside coding routes agents use `mcp_list_servers` → `mcp_describe_server` → `mcp_call` with zero prompt bloat.
- **HITL & System-1**: Every MCP `tools/call` (both `mcp__*` and `mcp_call`) passes through read-only checks (fail-closed against the server's declared `readOnlyTools`), HITL confirmation, and System-1 payload risk scoring.
- **Curated MCP Catalog** under **Settings → Toolbox → Plugins**:
  - **Context7** (`@upstash/context7-mcp@latest`, optional `CONTEXT7_API_KEY`)
  - **Playwright** (`@playwright/mcp@latest --isolated --headless`)
  - **GitHub (Remote MCP)** (`https://api.githubcopilot.com/mcp/`, `GITHUB_PERSONAL_ACCESS_TOKEN`)
  - **PostgreSQL** (`@microsoft/postgres-mcp run`, optional `POSTGRES_DATABASE_URL` — use a dedicated read-only DB role / `--access-mode ro`; replaces the archived reference package)
  - **Supabase** (`https://mcp.supabase.com/mcp`, OAuth 2.1)
  - **Slack** (`https://mcp.slack.com/mcp`, OAuth 2.1; replaces archived `@modelcontextprotocol/server-slack`)
- **`ui://` MCP Apps**: `ghost_mcp_list_resources` and `ghost_mcp_read_resource` work across ontology, plugin, and skill MCP servers.

---

## 6. Tools and Patch Verification

| Tool | Purpose | Read-only |
|---|---|---|
| `ghost_coding_route` | Preview agent, endpoint, MCP servers and languages | yes |
| `ghost_lookup_docs` | On-demand docs/signatures through the language MCP (max. 2500 chars) | yes |
| `mcp_list_servers` | Compact index of ontology, plugin, and skill MCP servers (including missing vault key names) | yes |
| `mcp_describe_server` | Lazy-load compact tool specs for *one* enabled MCP server (max. 6000 chars) | yes |
| `mcp_call` | Explicit allowlisted MCP tool call (fail-closed read-only check via `readOnlyTools`) | no |
| `ghost_mcp_list_resources` / `ghost_mcp_read_resource` | Read `ui://` MCP App resources across ontology, plugin, and skill MCPs (CSP sandbox) | yes |
| `apply_patch` | Compact atomic `SEARCH/REPLACE` blocks with verification | no |

`apply_patch` and `edit_file` verify the written file through the language MCP
(analyzer/linter) or a local fallback (`dart analyze`, `python3 -m py_compile`,
`tsc --noEmit`, `cargo check`). After `coding.maxVerifyAttempts` (default `2`)
failed verifications, further patches to that file are refused
(`VERIFY LOOP LIMIT`) to stop small models from looping.

Additional guards:

- `ToolCallBatch` deduplicates identical tool calls per model response.
- Local coding routes allow exactly **one tool call per step**.
- `RepeatedToolCallGuard` stops a loop when the same call repeats in two
  consecutive iterations.
- `ToolFailureLoopGuard` stops after two identical tool failures.
- `HitlLoopGuard` stops after two consecutive HITL-blocked iterations.

---

## 7. Configuration

`GhostConfig.coding` (`CodingConfig`) is stored in `~/.ghost/ghost.json` and
validated in `lib/engine/config/schema.dart`.

| Key | Default | Range / notes |
|---|---|---|
| `enabled` | `true` | Master switch; `false` restores pre-coding behaviour |
| `autoRoute` | `true` | Resolve coding agent/endpoint from the ontology per turn |
| `verifyAfterEdit` | `true` | Run analyzer/linter verification after patches |
| `mcpEnabled` | `true` | Allow lazy MCP servers |
| `mcpIdleTimeoutSeconds` | `120` | `10–3600` |
| `maxConcurrentMcpServers` | `3` | `1–10` |
| `maxVerifyAttempts` | `2` | `0–5` |

```json
{
  "coding": {
    "enabled": true,
    "autoRoute": true,
    "verifyAfterEdit": true,
    "mcpEnabled": true,
    "mcpIdleTimeoutSeconds": 120,
    "maxConcurrentMcpServers": 3,
    "maxVerifyAttempts": 2
  }
}
```

Disable the whole subsystem with **Settings → Toolbox → Coding & MCP → Activate
local coding engine** (or `coding.enabled: false`). Ghost then behaves exactly
like a build without the coding system.

---

## 8. RPC Quick Reference

All methods are documented in the **[RPC API Reference](RPC_API_REFERENCE.md)**:

- `config.updateCoding`
- `coding.status`
- `coding.endpoints.list` / `.probe` / `.update`
- `coding.mcp.list` / `.setEnabled` / `.stop`
- `mcp.catalog.list` / `.install`
- `mcp.oauth.start` / `.status` / `.disconnect`
- Event `coding.changed`

---

## 9. Troubleshooting

| Symptom | Check |
|---|---|
| Endpoint stays **Offline** | Is the server running? Is `baseUrl` reachable from the same machine? Ollama defaults to `http://localhost:11434`. |
| Router always uses the online provider | Is a session model pinned? Is `coding.enabled` / `autoRoute` enabled? Does an endpoint have a matching capability? |
| `apply_patch` refuses to edit | `maxVerifyAttempts` reached; fix the analyzer error and retry, or raise the limit. |
| MCP tools are missing | Server disabled, language mismatch, idle timeout reached, or `mcpEnabled=false`. |
| llama.cpp returns `exceeds the available context size` | Reduce prompt/history or raise `ctx`; this is treated as a terminal context overflow. |

---

## Related Documentation

- **[Ontology & Knowledge Graph](ONTOLOGY_EN.md)** — T-Box/A-Box model, backups and the graph explorer.
- **[System-1 Decision Middleware](SYSTEM1_MIDDLEWARE_EN.md)** — intent and risk scoring used by the router.
- **[Google Antigravity & ACP](ANTIGRAVITY_ACP_EN.md)** — headless coding agent and Guarded Autopilot.
- **[RPC API Reference](RPC_API_REFERENCE.md)** — request/response payloads for every method above.
