---
name: "Ghost MCP Apps"
slug: "ghost-mcp-apps"
description: "Inspect and build MCP server UI resources (ui://...) and display them safely via Ghost's sandboxed Generative UI host."
emoji: "🔌"
category: "development"
security_level: "standard"
requires_hitl: false
---

# Ghost MCP Apps (`ui://` Resources)

MCP servers can expose interactive HTML UI resources (typically under the `ui://` URI scheme) alongside their tools.

## Tools
- `ghost_mcp_list_resources(server: "<server-key>")` — lists available MCP resources from a configured lazy MCP server (highlights `ui://` and `text/html` entries).
- `ghost_mcp_read_resource(server: "<server-key>", uri: "ui://...")` — reads an MCP resource safely (size-capped) and wraps HTML resources in Ghost's strict CSP sandbox (`connect-src 'none'; frame-src 'none'`).
- `ghost_render_widget` — displays returned or composed sandboxed HTML artifacts inline in Ghost chat.

## Building an MCP App Server
1. Expose a resource with URI `ui://<server>/<view>` and MIME type `text/html`.
2. Return self-contained HTML/CSS/JS with no external network fetches (Ghost enforces strict CSP).
3. Style the UI cleanly for Ghost's dark zinc palette (`#09090B` / `#18181B` / `#27272A` / `#FAFAFA`).
4. Keep every mutating action behind MCP `tools/call` so Ghost's System-1 and HITL security checks remain enforced.
