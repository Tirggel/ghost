---
name: "Ghost GitHub"
slug: "ghost-github"
description: "Safe guidelines for GitHub CLI (gh) and git operations integrated with Ghost HITL and ERFORDERT_HITL governance."
emoji: "🐙"
category: "system"
security_level: "standard"
requires_hitl: false
---

# Ghost GitHub & `gh` Workflow

Use Ghost's `github` tool (argument-list `gh` execution inside the active workspace) for GitHub issues, PRs, reviews, and repository metadata.

## Core Rules
1. **Prefer structured `args` arrays**: e.g. `github(args: ["pr", "list", "--state", "open"])` — never interpolate untrusted text into shell commands.
2. **Read vs. Mutate**:
   - Read-only checks (`repo view`, `issue list`, `pr list`, `pr view`, `pr diff`, `status`) inspect state safely.
   - Mutating actions (`issue create`, `issue close`, `pr create`, `pr merge`, `pr comment`, `pr review --approve`, `release create`, `git push`) go through Ghost's HITL/System-1 middleware. **Always invoke the tool** instead of refusing in prose so the user gets Ghost's YES/NO approval buttons.
3. **When `gh` is unavailable or unauthenticated**: Clearly report the exact error output (`exitCode`, missing `gh` binary, or `gh auth status`) and tell the user the exact command to run (`gh auth login`). Never ask the user to paste personal access tokens into chat.
4. **Branches & commits**: Respect the active project workspace root and run targeted verification (`dart analyze`, tests) before proposing PRs.
