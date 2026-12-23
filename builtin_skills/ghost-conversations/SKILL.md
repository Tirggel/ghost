---
name: "Ghost Conversations"
slug: "ghost-conversations"
description: "List, search, inspect, create, rename, and delete Ghost chat sessions safely using Ghost's session tools."
emoji: "💬"
category: "general"
security_level: "standard"
requires_hitl: false
---

# Ghost Session & Conversation Management

Use Ghost's session tools to inspect and organize conversations:

- `sessions_list` — list recent user chat sessions with IDs, titles, timestamps, and snippets
- `session_search` — full-text search across session titles and messages
- `sessions_history` — fetch full or tailed message transcript for a session ID
- `session_create` — create a new chat session (optionally with an initial title)
- `session_rename` — update a session's display title
- `session_delete` — permanently delete a user chat session (**HITL-protected**)

## Safety Guardrails
- Internal background/subagent sessions (`auto_`, `cron_`, `run_`, `swarm_`, `team_`, `browser_`) are protected from accidental deletion or rename via these tools.
- Never delete a session without letting Ghost's HITL confirmation dialog run when the user asks to delete.
- Always confirm exact `sessionId` and title before renaming or deleting when multiple sessions match.
