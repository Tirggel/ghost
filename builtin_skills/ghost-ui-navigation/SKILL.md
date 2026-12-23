---
name: "Ghost UI Navigation"
slug: "ghost-ui-navigation"
description: "Emit clickable ghost://open/... Markdown links in chat to jump straight to Ghost panels and Settings tabs."
emoji: "🧭"
category: "general"
security_level: "low"
requires_hitl: false
---

# Ghost In-Chat Navigation Pills

Ghost intercepts allowlisted `ghost://open/<target>` Markdown links in chat messages and opens the matching panel directly. Emit a concise link whenever pointing the user to a relevant view saves clicks.

## Allowlisted Targets
- `[Swarm Board](ghost://open/swarm-board)` — live Swarm Board (`Alt + S`)
- `[Kanban](ghost://open/kanban)` — Multi-Agent Kanban Board
- `[Automations](ghost://open/automations)` — Scheduled Automations workspace
- `[E-Mail](ghost://open/email)` — Email client
- `[Agenten](ghost://open/agents)` — Agent Manager (custom agents)
- `[Active Subagents](ghost://open/subagents)` — Running background/swarm/automation sessions
- `[Einstellungen](ghost://open/settings)` — Settings dialog
- `[Skills](ghost://open/settings/skills)` — Toolbox → Skills
- `[Plugins](ghost://open/settings/plugins)` — Toolbox → Plugins
- `[Design Systems](ghost://open/settings/design)` — Toolbox → Design Systems
- `[Memory & Ontologie](ghost://open/settings/memory)` — Toolbox → Memory / Ontology
- `[Coding & MCP](ghost://open/settings/coding)` — Toolbox → Coding & MCP

Do not invent unsupported `ghost://` routes; unknown routes are safely rejected.
