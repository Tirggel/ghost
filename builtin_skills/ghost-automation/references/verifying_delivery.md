# Verifying & Troubleshooting Ghost Automations

1. **List & inspect state**: Call `manage_automations(action: "list")` and check `enabled`, `nextRunAt`, `lastRunAt`, `lastStatus`, and `agentId`.
2. **Run isolation**: Each automation run uses an isolated internal session prefixed `auto_` (hidden from the regular chat sidebar and excluded from Ontology extraction). Inspect active runs in **Agents → Active Subagents** (`[Active Subagents](ghost://open/subagents)`).
3. **Missed runs / paused state**: Toggle back on via `manage_automations(action: "toggle", id: "<id>", enabled: true)` or fix invalid cron expressions via `update`.
4. **Deleted custom agent**: Deleting a custom agent automatically reassigns bound automations to `agentId: "auto"` (Ontology routing) rather than deleting the automation.
5. **HITL / vault keys**: Verify required API keys exist in Vault (Settings → API Keys) and run a test execution with `run_now` if a tool call fails on permissions.
