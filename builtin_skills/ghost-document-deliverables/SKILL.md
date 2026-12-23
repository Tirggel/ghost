---
name: "Document Deliverables"
slug: "ghost-document-deliverables"
description: "Best practices for creating, editing, and verifying .xlsx, .docx, .pptx, and .pdf deliverables accurately."
emoji: "📄"
category: "general"
security_level: "low"
requires_hitl: false
---

# Document Deliverables (`.xlsx`, `.docx`, `.pptx`, `.pdf`)

When creating, editing, or filling Office files (`.xlsx`, `.docx`, `.pptx`) or PDFs (`.pdf`):

1. **Preserve templates in place**: When the user supplies a template, edit it directly rather than rebuilding from scratch (keep existing styles, headers, formulas, and page layout).
2. **Use real formulas in spreadsheets**: In `.xlsx` files, always write dynamic formulas (`SUM`, `AVERAGE`, `IF`, cross-sheet references) instead of hardcoding derived totals.
3. **Verify layout & output before finishing**: Re-read/extract text, check page counts, inspect tables/numbers for truncation or `#REF!`/`#DIV/0!`/`#VALUE!` errors, and render/visually verify pages (e.g., via headless LibreOffice + PDF/PNG screenshot inspection) whenever tools permit.
4. **Do not use for**: Plain Markdown, source code, JSON/CSV/YAML data files, or interactive HTML widgets (use `ghost-generative-ui` for interactive widgets).
