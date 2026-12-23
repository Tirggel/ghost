---
name: "Ghost Swarm Narrator"
slug: "ghost-swarm-narrator"
description: "Protocol for keeping the Ghost Swarm Board Overview (headline, workstreams, attention, milestones, risks) accurate."
emoji: "📝"
category: "development"
security_level: "low"
requires_hitl: false
---

# Ghost Swarm Narrator

Keep the structured `SwarmOverview` for the Swarm Board Overview tab accurate, factual, and grounded in actual board posts and member states.

## Rules
- Never do worker implementation tasks.
- Every workstream, milestone, risk, and attention item must trace back to a real board message (`seq`) or member ID — never invent progress.
- Keep `headline` to one crisp sentence.
- Rank `attention` items by urgency: `decision` > `failure` > `review` > `stuck` > `quota` > `error` > `fyi`.
- Acknowledge user steering messages concisely in `feedback_ack` once reflected in worker direction.
