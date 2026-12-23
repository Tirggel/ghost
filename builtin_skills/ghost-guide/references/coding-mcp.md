# Ghost Coding System & Lazy MCP

- **Auto (Ontology) Routing**: `CodingRouter` combines workspace language detection, System-1 intent classification, and Ontology edges (`NUTZT_ENDPUNKT`, `UNTERSTUETZT_SPRACHE`, `BIETET_FAEHIGKEIT`, `NUTZT_MCP`).
- **Explicit Model Pin**: `session.modelExplicit == true` (set via UI model picker or `overrideModel: true`) disables auto routing; choosing `"auto"` / empty clears the pin.
- **Local Tier Tool Policy**: On `costTier == local` (e.g., Ollama / llama.cpp 3B), tools narrow to `read_file`, `apply_patch`, `edit_file`, `list_dir`, plus active `mcp__*`, and max 1 tool call per step.
- **Schema Enforcement**: `gbnf → json_schema → native_tools → plain` fallback chain.
- **Lazy MCP Servers**: `McpClientManager` starts servers on first use, exposes only `file://<active workspace>` via `roots/list`, forwards only declared vault `envKeys`, supports `resources/list` + `resources/read` (`ui://`), and closes servers on idle timeout or workspace switch.
- **Tools**: `ghost_coding_route`, `ghost_lookup_docs`, `mcp_call`, `apply_patch`, `ghost_mcp_list_resources`, `ghost_mcp_read_resource`.
