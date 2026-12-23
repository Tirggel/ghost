---
name: "Ghost Guide"
slug: "ghost-guide"
description: "Guide to Ghost architecture, slash commands, ACP CLI, Coding/MCP routing, Ontology, System-1 HITL, and Automations."
emoji: "👻"
category: "general"
security_level: "low"
requires_hitl: false
---

# Ghost Guide

Use this skill when the user asks how Ghost works, how to configure providers/workspaces/ACP, which slash commands or tools exist, or how System-1, HITL, Ontology, Coding/MCP, Skills, Plugins, and Automations interact.

## Quick Architecture Map

| Layer | Path | Responsibility |
|---|---|---|
| Flutter UI & State | `lib/main.dart`, `lib/ui/**`, `lib/providers/**` | Riverpod state, `easy_localization` (`de`/`en`), The Monolith design |
| Pure-Dart Engine | `lib/engine.dart`, `lib/engine/**` | Agent loop, providers, ObjectBox RAG & Ontology, Hive sessions, Kanban, Automations, Swarm, Hooks, Plugins, Generative UI |
| Headless ACP CLI | `bin/ghost_acp.dart`, `lib/engine/acp/**` | STDIO/WebSocket Agent Client Protocol server for `agy`, Zed, and IDEs |

## Bundled References

Load specific reference docs on demand via `ghost_load_skill(skill_name: "ghost-guide", reference: "references/<file>.md")`:

- `references/app.md` — Desktop/Web UI areas, Sidebar modes, Kanban, Automations, Swarm Board, Settings/Toolbox
- `references/acp-cli.md` — Running `bin/ghost_acp.dart`, `--isolated`, `--ws`, and env-var vault fallbacks
- `references/coding-mcp.md` — `"Auto (Ontology)"` coding routes, GBNF/JSON-Schema fallbacks, lazy MCP servers, `apply_patch` verification
- `references/slash-commands.md` — All 12 chat slash commands and their execution/read-only policies
- `references/ontology-security.md` — ObjectBox T-Box/A-Box, Memory-Poisoning gating, System-1 ModernBERT, HITL & `ERFORDERT_HITL`

## Core Rules Always to Preserve

1. `lib/engine/**` and `bin/**` must never import `package:flutter/...` or `dart:ui`.
2. After `dart run build_runner build --delete-conflicting-outputs`, restore the conditional import of `lib/engine/infra/objectbox_flutter_libs_stub.dart` in `lib/objectbox.g.dart`.
3. Every UI string must exist in both `assets/translations/de.json` and `assets/translations/en.json`.
4. All Flutter UI follows Ghost Minimalist Noir ("The Monolith") in `DESIGN.md`.
