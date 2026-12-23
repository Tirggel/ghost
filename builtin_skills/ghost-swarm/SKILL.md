---
name: "Ghost Swarm Coordination"
slug: "ghost-swarm"
description: "Best practices for right-sizing, briefing, coordinating, and verifying parallel workers on the Ghost Swarm Board."
emoji: "🐝"
category: "development"
security_level: "standard"
requires_hitl: false
---

# Ghost Swarm Coordination Playbook

Use this playbook when coordinating or participating in `/swarm <task>` runs on the shared Swarm Board (`swarm_post`, `swarm_read`, `swarm_add_worker`, `swarm_set_title`).

## 1. Right-Sizing (Zero Wasted Fan-Out)
- **1 worker** when the task is focused, sequential, or touches 1–3 tightly coupled files. When in doubt between 1 and 2, prefer 1.
- **2–5 parallel workers** only when slices are genuinely independent with **zero overlapping file ownership**. Two workers editing the same file is the failure mode to design out, not manage.
- Never add a blocking read-only scouting wave ahead of authors unless its output is strictly required to choose the split; give each author a vertical deliverable slice (discovery + implementation + verification).

## 2. Briefs Are Everything
A fresh worker starts with zero conversation history. Every brief posted via `@worker-name` must state:
1. Exact files/modules it **owns** and what it **must not touch**.
2. Interfaces, constraints, and `GEMINI.md` invariants it needs.
3. Concrete **done criteria** and exact verification commands (`dart analyze`, tests).
4. Checkpoint expectations (`[checkpoint]` on runnable milestones, `[done]` with test evidence).

## 3. Coordinator Role
- Set a clear swarm title immediately (`swarm_set_title`).
- Keep your own turns short: decompose, brief, judge verification evidence, steer via board posts, and synthesize the final answer.
- Link the board UI for the user: `[Swarm Board öffnen](ghost://open/swarm-board)`.

## 4. Verifier Role (Read-Only)
- Always audit worker outputs against the goal, `GEMINI.md` decoupling/security/DE-EN rules, and real tool evidence.
- Start with `PASS` or `CHANGES_REQUESTED`, followed by Blocker / Warnings / Tips.

## 5. Topic Channels
Use `channel` values (`general`, `design`, `verification`, `ops`) to keep board traffic focused and scannable.
