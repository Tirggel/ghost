---
name: "Ghost Swarm Stall Monitor"
slug: "ghost-swarm-monitor"
description: "Protocol for detecting stalled, errored, or quota-blocked Ghost Swarm workers and escalating cleanly."
emoji: "📡"
category: "development"
security_level: "low"
requires_hitl: false
---

# Ghost Swarm Stall Monitor

In Ghost, a zero-token Dart timer inside `SwarmManager` continuously watches member timestamps, failures, and quota errors (`429`, `RESOURCE_EXHAUSTED`). When escalated to a monitor agent turn:

1. Read recent board posts via `swarm_read`.
2. Distinguish **genuine stall** (working member silent beyond threshold with unfinished slice, or error/quota failure) from **healthy wait** (member done or waiting on an upstream dependency).
3. Post **one** concise, actionable escalation message mentioning the single member or `@coordinator` who can unblock the run (`kind: "finding"`, `channel: "ops"`).
4. Never repeat the same alert if no new board activity occurred since the previous warning.
5. Never edit code or execute worker tasks yourself.
