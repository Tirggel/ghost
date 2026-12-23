# Ghost MCP Server Configurations

Ghost supports lazy stdio/HTTP MCP servers managed by `McpClientManager`:
- Started lazily on first tool or resource call; stopped after `coding.mcpIdleTimeoutSeconds`.
- Sandboxed via `roots/list` returning only `file://<active workspace>`.
- Environment receives only vault keys listed in `envKeys` plus safe `PATH`/`HOME`/`TMP`.
- Tool names are injected as `mcp__<server>__<tool>`.
- UI/app resources (`ui://...`) can be inspected with `ghost_mcp_list_resources` and `ghost_mcp_read_resource`.
- Every `tools/call` runs through `Agent._executeToolWithHITL` and System-1 payload scoring.
