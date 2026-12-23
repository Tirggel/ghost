# Ghost MCP Server Configurations

Ghost supports lazy stdio/HTTP MCP servers across ontology nodes (`mcpserver:*`), opt-in plugin bundles (`~/.ghost/plugins/<name>/mcp_config.json` → `pluginmcp:<plugin>:<id>`), and authorized MCP skills (`skillmcp:<slug>`):
- Plugin MCP servers start **disabled** until opted into `plugins.enabledMcpServers` (and stop immediately when the plugin is disabled/removed).
- Started lazily on first tool or resource call; stopped after `coding.mcpIdleTimeoutSeconds`. Non-coding MCPs work whenever `coding.mcpEnabled` is true (even if `coding.enabled` is false).
- Sandboxed via `roots/list` returning only `file://<active workspace>`.
- Vault isolation: coding/plugin servers use `forwardVaultEnv: false` with `envKeys` or `${VAULT:KEY}` templates in `env`/`headers`; wallet keys, `auth_token`, and `mcp_oauth_*` are always blocked.
- OAuth 2.1 (PKCE S256): remote HTTP servers declare `"oauth": { "authRef": "<id>" }` for RFC 9728/8414 discovery, optional RFC 7591 DCR, Vault token storage, refresh, and `401` retry.
- Progressive disclosure: use `mcp_list_servers` → `mcp_describe_server` → `mcp_call` outside coding routes; coding routes inject `mcp__<server>__<tool>`.
- UI/app resources (`ui://...`) work across all sources via `ghost_mcp_list_resources` and `ghost_mcp_read_resource`.
- Every `tools/call` runs through `Agent._executeToolWithHITL` (fail-closed `readOnlyTools` check) and System-1 payload scoring.
