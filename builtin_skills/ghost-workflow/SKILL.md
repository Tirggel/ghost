---
name: "Ghost Multi-Agent Workflows"
slug: "ghost-workflow"
description: "Orchestrate staged parallel, pipeline, and phased multi-agent workflows using Ghost Kanban pipelines and Swarm runs."
emoji: "🔀"
category: "development"
security_level: "standard"
requires_hitl: false
---

# Ghost Multi-Agent Workflows

Use this skill when a task splits cleanly into multiple independent or staged pieces (`parallel`, `pipeline`, `phase`).

## Choose the Right Primitive
| Pattern | Best Ghost Primitive |
|---|---|
| Single focused delegation | `ghost_delegate_task` |
| Read-only 3-perspective analysis | `/boost <task>` |
| Sequential stages with dependencies (Research → Build → Review) | `kanban_pipeline` (`dependsOnIds`) or `/teamwork <task>` |
| Parallel writers + live shared board + read-only verifier | `/swarm <task>` (`ghost-swarm` skill) |
| Recurring/scheduled workflow | `manage_automations` (`ghost-automation` skill) |

## Design Rules
1. Define clear **input → output contracts** between phases so downstream tasks don't redo upstream discovery.
2. Assign domain labels (`coding`, `research`, `security`, `design`, `finance`, `system`) so `TaskOrchestrator` routes each stage via Ontology `HAT_KOMPETENZ`.
3. Enforce **disjoint file ownership** in parallel phases and always finish mutating pipelines with a read-only verification/audit phase (`dart analyze`, relevant tests).
4. Surface progress links: `[Kanban öffnen](ghost://open/kanban)` and `[Swarm Board öffnen](ghost://open/swarm-board)`.
