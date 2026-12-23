# Ghost Slash Commands

| Command | Sticky | Read-Only | Purpose |
|---|---|---|---|
| `/goal <task>` | Yes | No | Autonomous execution until done |
| `/plan <task>` | Yes | Guidance | Read-only roadmap before editing |
| `/grill-me [task]` | Yes | Yes | Interactive requirements interview (3–5 Qs with options) |
| `/review [scope]` | No | Yes | `GEMINI.md` audit with `git status`/`git diff` snapshot |
| `/fix <issue>` | No | No | Targeted fix + `dart analyze` / test verification |
| `/think <question>` | No | Yes | Deep multi-hop Ontology & trade-off reasoning |
| `/boost <task>` | No | Yes | 3 parallel read-only specialist perspectives + synthesis |
| `/swarm <task>` | No | No | Parallel workers + monitor + narrator + verifier on Swarm Board |
| `/swarm board` | No | UI | Open Swarm Board (`Alt + S`) |
| `/teamwork <task>` | No | No | 3-phase Kanban `dependsOnIds` pipeline |
| `/browser <task>` | No | Browser-only | Isolated `browser_*` UI test/debug subagent |
| `/automation [task]` | No | No | Guided Automation wizard / diagnostics via `manage_automations` |
| `/agents` | No | UI | Open Agent Manager & Active Subagents |

Internal background sessions (`auto_`, `cron_`, `run_`, `swarm_`, `team_`, `browser_`) stay hidden from the regular chat sidebar and skip automatic post-turn Ontology extraction.
