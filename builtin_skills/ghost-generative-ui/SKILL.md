---
name: "Ghost Generative UI"
slug: "ghost-generative-ui"
description: "Create safe, CSP-sandboxed interactive HTML/SVG widgets and visual artifacts with ghost_render_widget."
emoji: "🎨"
category: "design"
security_level: "low"
requires_hitl: false
---

# Ghost Generative UI (Sandboxed Widgets)

Use `ghost_render_widget` when a visual diagram, interactive calculator, timeline, chart, or compact dashboard communicates better than plain Markdown.

## Workflow
1. Generate self-contained HTML + inline CSS + optional inline JS (zero external CDN requests, zero `fetch()`/`XMLHttpRequest`, zero external fonts or images — CSP enforces `connect-src 'none'`).
2. Match Ghost's **"The Monolith"** dark palette for visual cohesion:
   - Background: `#09090B`, Surface: `#18181B`, Border: `#27272A`, Text: `#FAFAFA`, Muted: `#A1A1AA`, Accent: `#FFFFFF`.
   - Font stack: `Inter, system-ui, sans-serif`; sharp/subtle radii (`0–2px`).
3. Call `ghost_render_widget(title: "...", html: "...", height: 320, kind: "widget"|"diagram"|"chart"|"dashboard")`.
4. Include the returned `` ```ghost-artifact `` block verbatim in your final response so Ghost renders the interactive card inline (sandboxed iframe on Web; Monolith preview + code view + sandboxed browser launch on Desktop).

## Hard Constraints
- Max artifact HTML size: **64 KB**.
- No network access, cookies, localStorage, popups, forms, or parent DOM access.
- Use inline SVG or Canvas for charts/diagrams.
