# Ghost Skills (`~/.ghost/skills/<slug>/SKILL.md`)

- **Opt-Out Model**: All agents receive installed skills unless listed in `disabledSkills`.
- **Two-Stage Progressive Disclosure**:
  1. Stage 1 injects a compact 1-line index from `SkillOntologySummary.toCompactIndexLine()`.
  2. Stage 2 loads full `SKILL.md` (and optional `reference:` docs) via `ghost_load_skill`.
- **Frontmatter Fields**: `name`, `slug`, `description` (keep first sentence ≤ 160 chars), `emoji`, `category` (`development`, `finance`, `communication`, `system`, `web`, `security`, `design`, `general`), `security_level` (`low|standard|high|critical`), `requires_hitl`, `requires_skills`, `mcp_command`.
- **Isolated Runtimes**: `requirements.txt` → automatic `.venv`; `package.json` → automatic `npm install`.
- **Per-Skill Toggles**: `hitl_exempt` and `system1_exempt` are stored in `_meta.json` for user skills and `~/.ghost/skill_policies.json` for built-in/plugin skills. Critical/finance/security skills are locked.
