---
name: "Ghost Automation"
slug: "ghost-automation"
description: "Interactive guide to design, create, verify, and troubleshoot recurring scheduled Automations via manage_automations."
emoji: "⏰"
category: "system"
security_level: "standard"
requires_hitl: false
---

# Ghost Scheduled Automations

Always use `manage_automations` (backed by `AutomationManager`) for recurring or scheduled tasks. **Never** create legacy duplicate schedules on `CustomAgentConfig.cronSchedule`.

## Interactive 5-Turn Creation Flow

1. **Cadence**: If unspecified, ask how often it should run (`daily`, `weekdays`, `weekly`, `hourly`, `interval`, or custom 5-field cron).
2. **Exact Time / Day**: Confirm 24h times (`HH:mm`), ISO weekdays (`1=Mon .. 7=Sun`), or interval value/unit (`minutes` | `hours`).
3. **Self-Contained Task & Agent**: Confirm exact instructions executed on each run and whether to use `agentId: "auto"` (Ontology routing), `"default-agent"`, or a specific custom agent ID.
   - If the user wants a *new* specialist agent + schedule: create the agent first via `manage_agents(action: "create", competencies: [...])` **without** `cronSchedule`, then call `manage_automations(action: "create", agentId: "<new-id>", ...)`.
4. **Create & Confirm**: Call `manage_automations(action: "create", ...)` with structured schedule fields (`scheduleMode`, `times`, `daysOfWeek`, `intervalValue`, `intervalUnit`, or `customCron`), summarize the human-readable schedule, and link the Automations view: `[Automations öffnen](ghost://open/automations)`.
5. **Offer Immediate Test Run**: Offer to execute `manage_automations(action: "run_now", id: "<id>")` to verify permissions, vault keys, and output format immediately.

## Troubleshooting & Delivery Verification
Load `references/verifying_delivery.md` via `ghost_load_skill(skill_name: "ghost-automation", reference: "references/verifying_delivery.md")` when diagnosing missed runs, paused states, or deleted-agent fallbacks.
