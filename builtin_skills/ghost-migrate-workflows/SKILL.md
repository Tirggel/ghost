---
name: "Migrate Workflows to Skills"
slug: "ghost-migrate-workflows"
description: "Idempotently migrates legacy .agents/workflows or _agents/workflows Markdown files into Ghost SKILL.md skills."
emoji: "🔄"
category: "development"
security_level: "standard"
requires_hitl: false
---

# Migrate Legacy Workflows to Ghost Skills

Convert deprecated workflow files (`.agents/workflows/*.md` or `_agents/workflows/*.md`) into Ghost Progressive Disclosure skills under `~/.ghost/skills/<slug>/SKILL.md` (or a temporary workspace folder followed by `import_skill`).

## Steps
1. **Discover**: Search the active workspace and home config for `workflows/*.md` using `list_dir` / `read_file`. Report every discovered workflow before modifying anything.
2. **Convert (idempotent)**:
   - Derive a clean kebab-case `slug` from the filename (e.g., `deploy_app.md` → `deploy-app`).
   - Skip slugs that already exist in `~/.ghost/skills/` unless the user confirms overwriting.
   - Write `SKILL.md` with valid Ghost frontmatter (`name`, `slug`, single-sentence `description` ≤ 160 chars, `emoji`, `category`, `security_level`, `requires_hitl`) followed by the preserved workflow body.
   - Call `import_skill` on the temp folder so Ghost installs it permanently and syncs Ontology edges.
3. **Archive safely**: Move or rename legacy workflow files to `.bak` only after the user confirms the migrated skills load cleanly via `list_skills` / `ghost_load_skill`.
4. **Verify**: Summarize migrated, skipped, and failed items with exact paths.
