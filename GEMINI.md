# GEMINI.md — Ghost Architecture & Development Guide

This document is a concise architectural reference and ruleset for AI coding agents working in the **Ghost** repository (`Dart ^3.14.0` / `Flutter 3.50.1`).

---

## 1. Architecture Overview

Ghost is an integrated Dart/Flutter application combining a desktop/web Flutter UI with an embedded backend engine and a standalone headless CLI adapter:

| Layer | Key Paths | Responsibility |
|---|---|---|
| **Flutter UI & State** | `lib/main.dart`, `lib/ui/**`, `lib/providers/**`, `lib/core/**` | Riverpod (`flutter_riverpod`) state, `easy_localization` (`assets/translations/{de,en}.json`), Monolith theme & shared widgets |
| **Integrated Engine** | `lib/engine.dart`, `lib/engine/**` | Agent loop, LLM providers, ObjectBox RAG & Ontology, Hive sessions, Kanban orchestrator, Automations scheduler (`lib/engine/automations/**`), WebSocket/JSON-RPC gateway, channels, tools |
| **Headless ACP CLI** | `bin/ghost_acp.dart`, `lib/engine/acp/**` | Pure Dart STDIO/WebSocket Agent Client Protocol server for Antigravity CLI (`agy`), Antigravity IDE, and Zed |

### Strict Decoupling Rule (`lib/engine/**` & `bin/**`)
- `lib/engine.dart` and everything under `lib/engine/**` and `bin/**` **must remain free of `package:flutter/...` and `dart:ui` imports** (use conditional imports with stubs where platform bindings exist, e.g. `lib/engine/agent/pdf/pdf_extractor.dart`, `lib/engine/infra/objectbox_flutter_libs_stub.dart`).
- Never break headless compilation of `bin/ghost_acp.dart` by pulling Flutter dependencies into engine code.

---

## 2. Code Generation & Headless ObjectBox Rule

### Running `build_runner`
Whenever you add or modify ObjectBox `@Entity()` classes (`lib/engine/agent/rag_memory.dart`, `lib/engine/agent/ontology/ontology_models.dart`) or `@JsonSerializable()` models (`lib/engine/models/skill.dart`, etc.), regenerate code via:

```bash
dart run build_runner build --delete-conflicting-outputs
```

### Mandatory Conditional Import in `lib/objectbox.g.dart`
`objectbox_generator` overwrites `lib/objectbox.g.dart` with an unconditional `import 'package:objectbox_flutter_libs/objectbox_flutter_libs.dart';`, which pulls in Flutter (`dart:ui`) and breaks the headless CLI (`bin/ghost_acp.dart`).

**After every `build_runner` run**, inspect `lib/objectbox.g.dart` and restore the conditional import using `lib/engine/infra/objectbox_flutter_libs_stub.dart`:

```dart
import 'engine/infra/objectbox_flutter_libs_stub.dart'
    if (dart.library.ui) 'package:objectbox_flutter_libs/objectbox_flutter_libs.dart';
```

Never delete `lib/engine/infra/objectbox_flutter_libs_stub.dart`.

---

## 3. Native ObjectBox Ontology & Memory-Poisoning Protection

- **Models & Store**: `lib/engine/agent/ontology/ontology_models.dart` (`OntologyRelationDef` T-Box, `OntologyNode` & `OntologyEdge` A-Box) and `lib/engine/agent/ontology/ontology_store_service.dart`.
- **T-Box Semantics**:
  - `isFunctional = true` (e.g., `WOHNT_IN`, `HEISST`, `ARBEITET_BEI`, `LIEGT_IN`, `HAT_BERUF`, `GEHOERT_ZU_DOMAIN`, `ERFORDERT_HITL`): asserting a new object replaces prior edges for `(subject, predicate)`.
  - `isTransitive = true` (e.g., `LIEGT_IN`, `TEIL_VON`, `BENOETIGT_SKILL`): supports recursive multi-hop traversal (`queryFactsForEntity`, up to depth 4).
- **Pre/Post-Turn Pipeline (`lib/engine/agent/ontology/ontology_extractor.dart`)**:
  - Pre-turn injects compact non-governance triples as `[KNOWLEDGE GRAPH (VERIFIED STRUCTURED FACTS)]`.
  - Post-turn async extraction (`OntologyExtractor.extractAndAssertFacts`) in `lib/engine/agent/agent.dart` **must remain strictly gated** behind System-1 security checks (`security.system1Middleware && !system1SecurityFlagged && !hitlWasTriggered && !isAborted()`) to prevent **Memory Poisoning** (and skipped for internal sessions matching `SlashCommandParser.isInternalSessionId`: `cron_`, `run_`, `auto_`, `swarm_`, `team_`, `browser_`).
- **UI & Dataset**: `lib/ui/screens/shell/settings/widgets/ontology_section.dart`, `ontology_explorer_panel.dart`, `ontology_graph_view.dart`, `ontology_query_inspector.dart`, `ontology_dataset_dialog.dart`, and `lib/engine/agent/ontology/ontology_dataset_exporter.dart` (`memory.ontology.exportDataset` / `importDataset`).
- **System Backup & Restore**: `ontology` is an independent section in `config.backup` / `config.inspectBackup` / `config.restore` (`lib/engine/gateway/config_router.dart`) tracked via `backup_manifest.json` (isolating shared `objectbox_rag` data when `memory` is restored without `ontology`, and supporting zero-restart hot-restore for pure `ontology` archives).

---

## 4. System-1 Security Gates & HITL

- **Engine**: `System1Service` (`lib/engine/system1/system1_service.dart`) communicates over IPC with `scripts/system1_daemon.py` (`scripts/models/ghost_system1_int8.onnx`).
- **Pre-Flight Checks (`lib/engine/agent/agent.dart`)**:
  - Choice routing (`>= 0.65`)
  - Language-aware prompt injection / jailbreak check (`>= 0.65` sets `system1SecurityFlagged = true`; `>= 0.88` blocks turn immediately)
  - Phishing / fraud check
- **Tool Execution & HITL (`_executeToolWithHITL`)**:
  - Sensitive tools (`bash`, `write_file`, `edit_file`, `delete_file`, `browser*`, `binance_*`, `execute_blockchain_payment`, `execute_token_swap`, etc.) require HITL when `security.humanInTheLoop` is enabled (unless `isCron` or `isGoalMode`).
  - **Slash-Command Execution Policies (`lib/engine/agent/slash_commands.dart`)**:
    - `/review`, `/think`, `/grill-me`, and `/boost` enforce **strict read-only guarantees** via pre-LLM tool filtering and a hard runtime block in `_executeToolWithHITL` (also skipping post-turn `OntologyExtractor` writes). `/review` injects a pre-turn `git status`/`git diff` snapshot via `Process.run('git', ...)` and permits only allowlisted read-only `bash` commands; `/think` and `/boost` disable `bash` completely and query the Knowledge Graph with `maxDepth: 4, maxFacts: 30`; `/grill-me` is sticky read-only for interactive Q&A with answer options.
    - `/fix` allows targeted code edits (`edit_file`, `apply_patch`, `write_file`) and verification runs (`dart analyze`, `dart test`, `flutter test`) without an upfront plan pause, while destructive shell commands, financial tools, and `critical` `ERFORDERT_HITL` skills remain protected by System-1 and HITL.
    - `/browser` isolates execution in `browser_*` subagent sessions restricted to browser/web/read-only inspection tools (`BrowserTool` in `lib/engine/tools/browser.dart`).
    - `/automation` runs a non-sticky, Kanban-free guided setup/troubleshooting turn backed by `manage_automations` and the `ghost-automation` built-in skill (forbidding legacy duplicate `CustomAgentConfig.cronSchedule`).
  - **Ontology HITL Governance (`ERFORDERT_HITL`)**: Skills marked `requiresHitl` in ObjectBox trigger HITL; `critical` skills enforce HITL whenever `security.level != SecurityLevel.none`.
  - **Dynamic Payload Risk Scoring**: System-1 scores full tool payloads (`Destructive action risk`, plus `Liquidation and capital destruction risk` for financial/wallet tools); scores `>= 0.65` force HITL.
  - **Smart HITL Confirmation**: System-1 verifies follow-up user intent before executing pending HITL actions.

---

## 4b. Attachments & Model Capabilities (multimodal chat)

- **Single vocabulary**: `ModelCapabilities` und `AttachmentKind` liegen in `lib/engine/models/model_capabilities.dart`; die UI re-exportiert sie über `lib/core/models/config_models.dart`. Niemals eine zweite Kopie anlegen.
- **Auflösungsreihenfolge** (`lib/engine/agent/providers/model_capability_resolver.dart`): Nutzer-Override (Vault-Key `model_capability_overrides`) → Provider-Metadaten (OpenRouter-Katalog, Ollama `/api/show`, LM Studio `/api/v0/models`, llama.cpp `/props`, 800 ms Timeout, 15 min Cache) → kuratierte Familientabelle → `unknown`. Das Ergebnis wird über `ProviderFactory.nativeAttachmentKinds` auf den Transport beschnitten (Gemini = Bild/Audio/Video/PDF, alle anderen = Bild), damit „unterstützt“ nur heißt, was Ghost wirklich serialisieren kann.
- **Pro-Turn-Projektion** (`lib/engine/agent/attachments/attachment_projector.dart`, einmal pro Turn in `Agent.processMessage` nach Provider-/Coding-Route-Auflösung): native Modalitäten bleiben `MessageAttachment`s, PDFs/Text/Code werden zu begrenzten Textblöcken (30k Zeichen/Datei, 60k gesamt), alles andere wird zu einem expliziten `[ATTACHMENT NOTICE]` im Prompt. Die Session behält die ursprünglichen Base64-Anhänge; die Projektion verändert den Verlauf nie.
- **Unbekannt ≠ text-only**: unbekannte Modelle werden optimistisch versucht; ein Provider-Fehler, den `AttachmentFailureInspector` als Modalitäts-Ablehnung erkennt, entfernt diese Modalität, schreibt einen `autoLearned`-Override und wiederholt den Turn genau einmal, ohne die Historie zu kürzen.
- **Composer** (`lib/ui/widgets/chat_input_field.dart`): `file_picker` liefert auf Desktop nur Pfade, daher werden die Bytes nach einem Größen-Vorcheck über `PlatformFile.xFile` gelesen (`withData: kIsWeb` materialisiert nur im Browser). Das Pre-Send-Gate nutzt `sessionModelCapabilitiesProvider` (Session-Pin, nicht der globale Agent). Bilder >2 MB werden in der UI-Schicht auf 1568 px verkleinert (`lib/ui/utils/image_resize.dart`) — die Engine bleibt frei von `dart:ui`.

---

## 5. Opt-Out Skill Model & Progressive Disclosure

- **Opt-Out Permissions (`disabledSkills`)**: Both `AgentConfig` and `CustomAgentConfig` (`lib/engine/config/config.dart`, `lib/core/models/config_models.dart`) store `disabledSkills` and resolve allowed skills via `resolveAllowedSkills(allInstalledSlugs)` (`allInstalledSlugs - disabledSkills`). Newly installed skills are enabled by default for all agents unless opted out.
- **Ontology Sync**: `AgentManager.syncOntologySkillsAndPermissions` (`lib/engine/agent/manager.dart`) syncs all skills, `DARF_NUTZEN`, `GEHOERT_ZU_DOMAIN`, `BENOETIGT_SKILL`, `ERFORDERT_HITL`, and `HAT_KOMPETENZ` edges into ObjectBox.
- **Two-Stage Progressive Disclosure**:
  1. System prompts inject only compact `[AVAILABLE SKILLS — PROGRESSIVE DISCLOSURE]` index lines (`SkillOntologySummary.toCompactIndexLine()`).
  2. Agents call `ghost_load_skill` (`lib/engine/tools/skills.dart`) to load full `SKILL.md` instructions, `.venv`/Node/MCP paths, transitive `BENOETIGT_SKILL` dependencies, and `ERFORDERT_HITL` notices on demand after verifying `DARF_NUTZEN`.
- **Per-Skill HITL/System-1 Opt-Outs** (`lib/engine/models/skill_policy.dart`): **Toolbox → Skills** renders two toggles per skill (HITL, System-1). They persist as `hitl_exempt` / `system1_exempt` in the skill's `_meta.json` (RPC `skills.setPolicy`, UI `ConfigNotifier.setSkillPolicy`) for user skills and in `~/.ghost/skill_policies.json` for built-in/plugin skills, are mirrored into `Skill`/`SkillOntologySummary`, and are applied in `Agent._executeToolWithHITL` only for calls that bind to that skill (slug in tool name/arguments, `skills/<slug>` path, or same-turn `ghost_load_skill`). Locked skills (`critical`, `finance`, `security`) and payment/trading tools can never opt out.
- **Built-in Skills, Plugins, Hooks & Rules (`lib/engine/customizations/**`, `builtin_skills/**`)**:
  - **Built-in Skills (16)**: Authored under `builtin_skills/<slug>/` and embedded into pure Dart (`lib/engine/agent/builtin_skills_data.dart`) via `dart scripts/sync_builtin_skills.dart` so headless `bin/ghost_acp.dart` and release builds require no external assets. Precedence: `user > plugin > builtin`. Built-in/plugin skills are read-only in the UI and cannot be deleted directly. `ghost_load_skill` supports optional traversal-safe `reference:` loading.
  - **Plugin Bundles (`PluginManager`, `~/.ghost/plugins/<name>/`)**: Toggleable bundles (`plugin.json`, `skills/`, `hooks.json`, `mcp_config.json`, `rules/`) controlled via opt-out `plugins.disabled[]` in `ghost.json`, RPCs `plugins.*` (`lib/engine/gateway/plugin_router.dart`), backup section `plugins`, and **Toolbox → Plugins** (`lib/ui/screens/shell/settings/plugins_tab.dart`).
  - **Lifecycle Hooks (`HookRunner`)**: Executes `hooks.json` (`PreTurn`, `PreToolUse`, `PostToolUse`, `PostTurn`, `Stop`) with `runInShell: false` and explicit timeout (`1–60s`). Workspace-local `<workspace>/.ghost/hooks.json` runs only when listed in `plugins.trustedWorkspaceHooks`. `PreToolUse` runs **after** System-1/HITL gates and can only add extra blocks.
  - **Workspace & Plugin Rules (`RulesLoader`)**: Automatically loads `GEMINI.md` / `AGENTS.md` (upward walk to `.git` root, max 12 levels, **explicit project workspaces only** — never `~/.ghost/workspace`) plus `rules/*.md` from enabled plugins. Deduplicated by canonical path, **48 KB/file cap** (line-boundary truncate with `read_file` hint), **96 KB total budget** (excess demoted to path pointers), toggleable via `plugins.loadWorkspaceRules` (`plugins.setRulesEnabled`). Injected into the static prefix of `Agent.buildTurnSystemPrompt` after security/HITL guidelines and before `timeStr` to preserve KV caches.

---

## 6. Ontology-Driven Multi-Agent Routing & Delegation

- **Domain Taxonomy**: `AgentDomainTaxonomy` (`lib/engine/agent/ontology/agent_domain_taxonomy.dart`) normalizes domains (`coding`, `research`, `finance`, etc.) across German/English labels, aliases, skill categories, and keywords.
- **Automatic `HAT_KOMPETENZ` Derivation**: `OntologyStoreService.syncAgentCompetencies` merges explicit `competencies` (`1.0`), prompt/profile keyword inference (`0.65..0.78`), and skill-domain distribution (`DARF_NUTZEN` → `GEHOERT_ZU_DOMAIN`).
- **Routing & Delegation**:
  - `TaskOrchestrator.evaluateAgentRouting` (`lib/engine/tasks/task_orchestrator.dart`) scores enabled agents by competency match, skill match, name match, and active workload penalty (`minSpecialistScore = 15.0`, `minMarginOverDefault = 8.0`).
  - Automatically routes `/goal`, `/plan`, `/fix` (Kanban + `coding` bias), `/boost` (Kanban + 3 parallel read-only specialist perspectives via `MultiAgentOrchestrator`), `/teamwork` (3-phase Kanban `dependsOnIds` pipeline), `/swarm` & `/swarm board` (`SwarmManager` v2 with right-sizing `1..5`, `monitor`/`narrator` auxiliary roles, zero-token stall timer, channels, `SwarmOverview`, live tools `swarm_post`/`swarm_read`/`swarm_set_title`/`swarm_add_worker` + 4-tab `SwarmBoardScreen` incl. `Hive` graph, fullscreen `Alt + S`), `/browser` (isolated `browser_*` subagent), `/automation` (non-sticky Kanban-free `manage_automations` setup), `/grill-me` (Kanban-free sticky interview), `/review` (Kanban-free, `coding` bias), `/think` (Kanban-free), `/agents` (UI Agent Manager + `ActiveSubagentsTab`), `Auto (Ontologie)` Kanban tasks, and `ghost_delegate_task` (`lib/engine/tools/kanban.dart`, `maxDelegationDepth = 2`).
- **Session Tools, `ghost://open/...` Navigation & Generative UI / MCP Apps**:
  - `lib/engine/tools/sessions.dart`: `sessions_list`, `sessions_history`, `session_search`, `session_create`, `session_rename`, `session_delete` (`session_delete` HITL-protected; internal prefixes `auto_`, `cron_`, `run_`, `swarm_`, `team_`, `browser_` blocked from rename/delete).
  - `lib/engine/agent/ui_navigation.dart`: Allowlisted `ghost://open/<target>` links intercepted in `MessageBubble` (`LinkWidget` + `onTapLink`); external links restricted to `http`/`https`/`mailto`.
  - `lib/engine/generative_ui/generative_ui.dart` & `lib/engine/tools/generative_ui.dart`: CSP-sandboxed (`connect-src 'none'; frame-src 'none'`, 64 KB cap) `ghost_render_widget`, `ghost_mcp_list_resources`, and `ghost_mcp_read_resource` (`ui://` resources via `McpClientManager.listResources`/`readResource`), rendered via `GenerativeUiCard` (source view + sandboxed desktop launcher).

---

## 7. Automations & Scheduled Workflows (`AutomationManager`)

- **Single Source of Scheduling (`AutomationManager`)**: All new recurring tasks and agent schedules **must** be created via `AutomationManager` (`lib/engine/automations/automation_manager.dart`) or the `manage_automations` tool (`lib/engine/tools/automations.dart`). Never create duplicate legacy crons on `CustomAgentConfig.cronSchedule` (`lib/engine/config/config.dart`), which is kept solely for backward compatibility (`ManageAgentsTool` in `lib/engine/tools/agents.dart` bridges any `cronSchedule` input directly to `AutomationManager.createAutomation`).
- **Run Session Isolation (`auto_`, `run_`, `cron_`, `swarm_`, `team_`, `browser_`)**: Internal automation, swarm, boost, teamwork, and browser subagent sessions **must stay hidden** from the regular chat sidebar (`SlashCommandParser.isInternalSessionId(s.id)` in `lib/ui/screens/shell/widgets/main_sidebar.dart` and `lib/ui/screens/shell_screen.dart`) and are excluded from post-turn `OntologyExtractor.extractAndAssertFacts` in `lib/engine/agent/agent.dart`. Active runs are surfaced via `ActiveRunTracker` (`lib/engine/agent/active_run_tracker.dart`) in `/agents` → **Active Subagents**.
- **Safe Custom-Agent Deletion Fallback**: Deleting a custom agent must **never** delete automations bound to it. Both `ConfigRouter` (`lib/engine/gateway/config_router.dart`) and `ManageAgentsTool._deleteAgent` (`lib/engine/tools/agents.dart`) call `AutomationManager.reassignDeletedAgentToAuto(agentId)` so affected automations safely fall back to `Auto (Ontologie)` (`Automation.autoAgentId = 'auto'`).

---

## 8. "The Monolith" Design Tokens (`DESIGN.md`)

All Flutter UI work must adhere strictly to **Ghost Minimalist Noir ("The Monolith")** defined in `DESIGN.md`, `lib/core/constants.dart`, `lib/core/theme.dart`, and `lib/ui/widgets/app_styles.dart`:

- **Monochromatic Zinc Palette (`AppColors`)**:
  - `background`: `#09090B` (Deep Zinc 950)
  - `surface`: `#18181B` (Zinc 900)
  - `surfaceLight` / `border`: `#27272A` (Zinc 800)
  - `primary`: `#FFFFFF` (Pure White)
  - `textMain`: `#FAFAFA` | `textDim`: `#A1A1AA` (Zinc 400)
  - Semantic / Priority accents only where functional: `error` (`Colors.redAccent`), `success` (`Colors.green`), `warning` (`Colors.orange`), Kanban `urgent` (`#ef4444`), `high` (`#f97316`).
- **Tonal Architecture ("No-Line" Rule)**: Separate sections with tonal surface shifts (`surface` on `background`) and compact spacing tokens (`settingsSectionSpacing = 24.0`, `settingsHeaderSpacing = 8.0`, `settingsContentSpacing = 14.0`, `settingsElementSpacing = 12.0`), avoiding heavy divider lines (`dividerTheme` is transparent).
- **Geometry & Motion**: Sharp rectangular buttons (`AppConstants.buttonBorderRadius = 0.0`, `buttonHeight = 34.0`, `inputHeight = 36.0`, Title/Sentence Case `w600`/`w500` — no screaming ALL-CAPS or `1.2px` white secondary outlines), subtle borders (`0.5px`–`1px` `AppColors.border`), 150ms tonal transitions without bouncy curves.
- **Typography (`Inter`, Sidebar-Anchored)**: `fontSizeDisplay = 24.0`, `fontSizeHeading = 20.0`, `fontSizeLead = 18.0`, `fontSizeTitle = 15.0` (`w600`, Title Case), `fontSizeSubhead = 13.5`, `fontSizeBody = 13.0`, `fontSizeSmall = 12.0`, `fontSizeSidebarLabel = 12.0`, `fontSizeCaption = 11.5`, `fontSizeLabelTiny = 10.5` (`w600`), `settingsIconSize = 16.0`.
- **Reuse Shared Widgets**: Always prefer `AppSectionLabel`, `AppFormLabel`, `AppFormField`, `AppInputDecoration`, `AppSaveButton`, `AppActionButton`, `AppNavButton`, `AppAsyncIconButton`, `AppButtonSpinner`, `AppUnifiedPicker`, and `AppHoverCard` from `lib/ui/widgets/app_styles.dart` instead of ad-hoc styling. `AppSaveButton`, `AppActionButton`, `AppNavButton`, and `AppAsyncIconButton` accept `FutureOr<void> Function()?` and automatically display an `AppButtonSpinner` (`CircularProgressIndicator`) while guarding against double-taps whenever an async `Future` is in flight (as well as respecting an explicit `isLoading` flag).

---

## 9. Multi-Workspace / Code Projects (`WorkspaceManager`)

- **Models & Persistence**: `WorkspaceProject` and `WorkspacesConfig` (`lib/engine/config/config.dart`, mirrored in `lib/core/models/config_models.dart`) persist `activeWorkspaceId` and registered `projects` in `ghost.json` under `workspaces`, while keeping `Env.defaultWorkspaceDir` (`~/.ghost/workspace`) as the immutable `'default'` fallback.
- **Pure-Dart Engine & RPCs**: `WorkspaceManager` (`lib/engine/workspace/workspace_manager.dart`) handles project registration, creation (with optional `git init` via argument-list `Process.run(..., runInShell: false)`), fast `.git/HEAD` branch inspection, system/credential path blocking, and non-destructive list removal (`removeProject` never deletes disk files). Exposed over JSON-RPC via `WorkspaceRouter` (`lib/engine/gateway/workspace_router.dart`: `workspace.list`, `workspace.add`, `workspace.create`, `workspace.select`, `workspace.remove`).
- **Per-Turn Scoping & Symlink-Hardened Sandbox**:
  - `Agent.processMessage` (`lib/engine/agent/agent.dart`) accepts `workspaceDirOverride` so `AgentRouter` resolves `workspaceId` (or validates trusted `workspaceDir` overrides) per turn without mutating shared agent state across concurrent sessions.
  - `FileSystemTools.resolveSafePath` (`lib/engine/tools/fs.dart`) resolves symlinks via `resolveSymbolicLinksSync()` (failing closed on broken symlinks or escapes outside the active project root).
  - `RAGMemoryEngine.syncWorkspaceRag` and `query` (`lib/engine/agent/rag_memory.dart`) scope `workspace_rag` chunks by canonical `workspacePath` so switching projects never wipes or cross-contaminates another project's RAG index.
- **Sidebar & Chat UI**: `MainSidebar` (`lib/ui/screens/shell/widgets/main_sidebar.dart`) switches the unified upper tree view between General Chat Mode (agent folders in `FolderItem` with per-agent `+`/delete actions) and `Code / Projekte` Mode (`WorkspaceProjectsSection` in `lib/ui/screens/shell/widgets/workspace_projects_section.dart` with project trees, inline `+`/`×`, and `+ Hinzufügen` / `+ Neu` + `CreateProjectDialog`), controlled by edge-to-edge `SettingsSideNavTile` entries (`lib/ui/widgets/settings_side_nav_tile.dart`, `height: 36` matching `FolderItem`, `0 px` vertical gap, `0` outer horizontal padding in both `SidebarFooter` and `SettingsSidebar`, separated above `Schließen` only by a `1 px` `Divider`), paired with `workspacesProvider` (`lib/providers/gateway_provider.dart`) and the interactive Active-Workspace badge in `ChatScreen`. Agent/project header actions (`+`, delete/`×`) stay hidden until group hover (`_isGroupHovered` / `_hoveredProjectId` over the header or any child chat) and use `20×20` `IconButton` constraints. Both General Chat (`SessionItem` in `lib/ui/screens/shell/session_item.dart`) and `Code / Projekte` (`_ProjectSessionTile`) use the same compact single-line tree tile design: `AppConstants.sidebarPaddingHorizontal` left margin with a `1px` `AppColors.border` tree line (and `2px` `AppColors.primary` active bar), `common.new_chat` ("Neuer Chat") for empty sessions, full-width title without inline provider/agent badges, a compact relative timestamp (`now`, `Xm`, `Xh`, `Xd`, `Xy` via `formatCompactRelativeTime`) on the right, and hover-only `20×20` trailing actions with the delete icon placed before the secondary action (`_ModelPickerButton` / rename).

---

## 10. Coding System (Inference Endpoints, Ontology Routing, MCP)

### 10.1 Ontology Model (no new ObjectBox entities)
Coding infrastructure is stored as generic `OntologyNode`s (entity type + `metadataJson`) plus edges. **Do not add `@Entity()` classes for coding** – it would require `build_runner` and the conditional-import dance in `lib/objectbox.g.dart` (§2).

| Entity type | Canonical key | Purpose |
|---|---|---|
| `CodingAgent` | `codingagent:inline\|local\|architect` | Inference-level routing target (not a chat agent) |
| `InferenzEndpunkt` | `endpoint:fim_1_5b\|coding_3b\|fallback_online` | Provider/model/context/schema-mode |
| `CodingFaehigkeit` | `capability:inline_fim\|single_file_patch\|unit_test_gen\|multi_file_architecture` | Capability nodes |
| `McpServer` | `mcpserver:dart\|python\|typescript` | Lazy MCP server (stdio/HTTP) |
| `McpFaehigkeit` | `mcp:dart_sdk` … | Tools a server provides |
| `ProgrammingLanguage` | `language:dart` … | Language nodes for `UNTERSTUETZT_SPRACHE` |

Prädikate (T-Box, seeded in `OntologyStoreService._defaultRelations`): `NUTZT_ENDPUNKT`, `UNTERSTUETZT_SPRACHE`, `BIETET_FAEHIGKEIT`, `NUTZT_MCP` (neu) sowie wiederverwendet `HAT_KOMPETENZ` (CodingAgent → CodingFaehigkeit) und `ERFORDERT_HITL` (McpServer → SecurityPolicy).

**Memory-Poisoning-Schutz:** Alle diese Prädikate und Entity-Typen stehen in `governancePredicates`/`governanceEntityTypes`. `OntologyStoreService.assertFact(..., protectInfrastructure: true)` (vom Conversation-Fact-Extractor genutzt) wirft bei Schreibzugriffen auf Infrastruktur-Nodes/-Prädikate eine `StateError`; der Extractor überspringt solche Triples einzeln. Infrastruktur wird ausschließlich über `upsertInfrastructureNode` (Seeder/Config) geschrieben. **Wichtig:** `exportJson()`/`importJson()` (`ontology_backup.json`) enthalten sie weiterhin vollständig – Hot-Restore über `config.restore` bleibt möglich; nach einem Restore repariert `CodingOntologySeeder.ensureSeeded()` (aufgerufen am Ende von `AgentManager.syncOntologySkillsAndPermissions`) fehlende Nodes.

### 10.2 Endpunkte & Schema-Erzwingung
`InferenceEndpoint.fromNode()` (`lib/engine/coding/inference_endpoint.dart`) liest: `providerType` (`ollama|openai_compatible|native_provider|llama_cpp`), `baseUrl`, `modelId`, `ctx`, `schemaMode` (`native_tools|json_schema|gbnf`), `apiKeyRef` (Vault-Key), `fimMode` (`generate|infill|none`), `temperature`, `maxTokens`, `timeoutMs`, `costTier` (`local|cheap|online`), `priority`, `supportsTools`, `enabled`. Keine Secrets in Metadaten.

Provider: `OllamaProvider` (native `/api/chat`, `/api/generate` FIM, `/api/embed`), `LlamaCppProvider` (OpenAI-kompatibel, `grammar`/`response_format`, `/infill`), bestehende `OpenAIProvider`/`AnthropicProvider`/`GeminiProvider` über `native_provider`. `ProviderFactory.createFromEndpoint()` ist der einzige Einstiegspunkt.

`ToolSchemaAdapter` erzeugt je Modus: native `tools`, JSON-Schema-Envelope (`json_schema`), GBNF-Grammatik (`gbnf`, `lib/engine/coding/gbnf.dart`). Envelope: `{"tool_calls":[{"name":…,"arguments":{…}}],"content":"…"}`. Fallback-Kette `gbnf → json_schema → native_tools → plain` (Grammatik > 8 KB oder HTTP 400). GBNF-Regelnamen werden sanitisiert (`_value` → `value`, `1st` → `r_1st`, ggf. `r`), müssen mit einem Buchstaben beginnen und kollidieren nie mit den Standardregeln (`space`, `string`, `number`, `json_value`, `array`, `object`, `pair`), die pro Grammatik genau einmal definiert werden. Eine finale Normalisierung (`_normalizeRules`) garantiert eindeutige, buchstabeninitial benannte Regeln und schreibt Referenzen bei Umbenennungen mit. `llama.cpp`-HTTP-400 mit `exceeds the available context size` gilt als terminaler Context-Overflow (`context_length_exceeded`) – kein Durchprobieren der Schema-Modi; der Agent kürzt stattdessen die Historie.

### 10.3 Routing ("Auto (Ontology)") & Eskalation
`CodingRouter` (`lib/engine/coding/coding_router.dart`) kombiniert Workspace-Erkennung (Endungen/Manifeste, ignoriert `.git`, `build`, `node_modules`, `.venv`, `.dart_tool`), System-1-Intent (`choice` über die vier Capabilities, Schwelle 0.55, Heuristik-Fallback) und Ontologie-Kanten. Endpunkt-Verfügbarkeit: `EndpointProbe` mit **max. 500 ms** Connect-Timeout für lokale Endpunkte, 30 s Cache (`endpoint_probe.dart`). Ohne lokale 3B-Kompetenz eskaliert `multi_file_architecture` auf `codingagent:architect` (`endpoint:fallback_online`, folgt `agent.provider`/`agent.model`). Kein Treffer ⇒ Default-Provider (Verhalten wie vor dem Coding-System).

**Aktiver Workspace:** `AgentRouter._resolveTurnWorkspaceDir` fällt ohne explizite `workspaceId`/`workspaceDir` auf `WorkspaceManager.resolveActiveWorkspacePath` zurück (nicht auf `~/.ghost/workspace`). `Agent.processMessage` normalisiert den Workspace zu einem absoluten, symlink-aufgelösten Pfad und schreibt bei aktiver Coding-Route einen `[CODING WORKSPACE — ABSOLUTE PROJECT ROOT]`-Block mit relativem Pfadzwang in den System-Prompt; alle Datei-Tools laufen über diesen Root (`ToolContext.workspaceDir`).

**Follow-up-Kontinuität:** Assistenz-Nachrichten speichern `coding_route_active` (+ Capability/Endpoint) in ihren Metadaten. Kurze Bestätigungen (`ja`, `yes`, `ok`, `mach weiter`, …) behalten die Coding-Route über `CodingFollowUp.keepsRoute(...)`, statt als „prompt too short" auf den Default-Provider zurückzufallen; Begrüssungen behalten sie nie.

**Provider-Override-Semantik (wichtig):** `Agent.processMessage(..., allowCodingRoute:)` steuert, ob geroutet werden darf. `agent.chat` schickt `model`/`provider` standardmässig vom Haupt-Agenten mit — das ist **kein** Override und blockiert das Routing nicht. Nur ein *expliziter* Pin deaktiviert das Routing: `session.modelExplicit == true`, gesetzt ausschliesslich durch `agent.setSessionModel` (UI-Modellwahl) bzw. `agent.chat` mit `overrideModel: true`. `model: "auto"`/leer löscht den Pin (`agent.setSessionModel` räumt `session.model`/`provider` und setzt `modelExplicit=false`; die UI bietet dafür „Auto (Ontology)" im Session-Modell-Dialog). `allowCodingRoute: false` wird ausserdem für den `/browser`-Subagenten gesetzt.

**Lokale Coding-Turns (CPU-Modelle):** Bei `route.endpoint.costTier == local` filtert `CodingToolPolicy` (`lib/engine/coding/coding_tool_policy.dart`) die Tool-Liste auf `read_file`, `apply_patch`, `edit_file`, `list_dir` plus die aktiven `mcp__*`-Tools. `bash`/`terminal` sind dort bewusst **nicht** enthalten — kleine Modelle versuchen sonst `sed -i`/`python - <<EOF`, was HITL blockiert, statt `apply_patch` zu nutzen. `ghost_lookup_docs` ist dort ebenfalls **nicht** verfügbar: ein 3B-Modell soll Dateien lesen/patchen statt Doku-Lookups zu spammen (Doku-Lookup bleibt Online-Modellen bzw. explizitem Nutzerwunsch vorbehalten). `llama_cpp` zählt ausserdem als lokaler Provider (Tool-Reduktion wie bei Ollama/vLLM).

**Tool-Call-Batching:** `ToolCallBatch` (`lib/engine/coding/tool_call_batch.dart`) dedupliziert identische `(name, canonicalJson(arguments))`-Paare innerhalb einer Modellantwort (erste Instanz wird ausgeführt; Duplikate erhalten eine `Duplicate tool call skipped`-Tool-Message, damit die Provider-Historie konsistent bleibt). Für lokale Coding-Routen werden Batches hart auf **1** Call begrenzt (`CodingToolPolicy.maxToolCallsPerStepLocal`; Rest: `Skipped: local coding mode executes exactly one tool call per step`). Ein 3B-Modell muss also zuerst `read_file` ausführen und erst im nächsten Schritt patchen — parallele Calls verleiteten es dazu, Dateiinhalte zu erfinden. `RepeatedToolCallGuard` stoppt den Loop, wenn derselbe Aufruf (gleiche Signatur) in **zwei aufeinanderfolgenden** Iterationen erneut angefordert wird, und gibt eine Statusmeldung aus; verschachtelte Arbeit wie `read_file → apply_patch → read_file` bleibt erlaubt. Das Envelope-Schema/GBNF begrenzt `tool_calls.maxItems` entsprechend: **1** bei lokalen Endpunkten, sonst 4 (`ProviderFactory.maxToolCallsForTier` → `CodingToolPolicy.maxToolCallsPerStepLocal`).

Zusätzlich lehnt der Agent im lokalen Coding-Modus **halluzinierte** Tool-Aufrufe ab (z. B. `bash`, `write_file`): Der Aufruf wird nicht ausgeführt, sondern durch ein erklärendes Tool-Ergebnis ersetzt („use apply_patch …"); zwei solche Ablehnungen in Folge beenden die Tool-Schleife mit einem Hinweis statt weiterer Iterationen.

**Tool-Argument-Sicherheit:** Die Datei-Tools (`read_file`, `write_file`, `list_dir`, `download_file`, `apply_patch`, `edit_file`) casten Argumente nie hart. `_stringArg(...)` liest Pfad-Aliase (`path`, `file_path`, `file`, `filename`, `target_file`), `_boolArg(...)` akzeptiert `true`/`"true"`/`1`/`"yes"`. Fehlende Pflichtfelder liefern `Error: missing required '<name>' argument` statt eines `TypeError`. `ToolCall.fromJson` erzeugt bei fehlender/`null`-`id` einen Fallback (`call_<hash>`), und der JSON-Envelope-Parser vergibt bei fehlender `id` deterministische IDs (`call_0`, `call_1`, …).

**Wiederholte Tool-Fehler:** `ToolFailureLoopGuard` (in `hitl_loop_guard.dart`) stoppt den Tool-Loop nach **zwei identischen** `Tool execution failed`-Fehlern in Folge (Signatur = Toolname + normalisierter Fehlertext) und erklärt dem Nutzer den Fehler statt bis zum Iterationslimit weiterzulaufen. Ein erfolgreicher Tool-Call setzt den Zähler zurück.

**HITL-Loop-Schutz (turn-basiert):** `HitlLoopGuard` (`lib/engine/coding/hitl_loop_guard.dart`) zählt aufeinanderfolgende **Iterationen** mit mindestens einem HITL-Block. Ein erfolgreicher Tool-Call innerhalb derselben Iteration setzt den Zähler **nicht** zurück — nur eine vollständig HITL-freie Iteration. Beim zweiten blockierten Turn in Folge bricht die Tool-Schleife ab, `hitlWasTriggered` wird gesetzt (YES/NO-Buttons erscheinen) und bei leerer Modellantwort wird direkt eine Freigabe-Rückfrage ausgegeben. Die Local-Policy-Ablehnungen laufen analog in einem eigenen turn-basierten Zähler.

**Transparenz-Logs pro Turn** (Logger `Ghost.Coding.Router` / `Ghost.Agent`):
- `Coding intent: capability=<Fähigkeit> source=heuristic|system1|forced languages=…`
- `Coding route: capability=… agent=… endpoint=… model=… tier=… mode=… escalated=… reason="…"`
- `Coding routing skipped: <Grund> — using <provider>/<model>` bzw. `Coding routing fallback: no usable endpoint (rejected: endpoint: offline; …)`

### 10.4 MCP (Lazy, sprachabhängig, sandboxed)
`McpClientManager` (`lib/engine/coding/mcp/`) startet Server beim ersten Tool-/Lookup-Aufruf, beendet sie nach `idleTimeoutSeconds` (Default 120), begrenzt auf `maxConcurrentMcpServers`, setzt nach Fehlern einen 5-min-Cooldown und schließt Server bei Workspace-Wechsel (`cwd` ist prozessgebunden).

- **Roots:** Client-Capability `roots.listChanged`; `roots/list` liefert ausschließlich `file://<aktiver Workspace>`.
- **Environment:** stdio-Server erhalten nur `envKeys` / `${VAULT:KEY}`-Templates (`envTemplates`/`headerTemplates`) plus `PATH`/`HOME`/`TMP` – nie das komplette Vault-Environment (`forwardVaultEnv: false` für Coding- und Plugin-MCPs; Wallet-Keys, `auth_token` und `mcp_oauth_*` sind in `isBlockedMcpVaultKey` gesperrt).
- **Plugin-`mcp_config.json`, Katalog & OAuth 2.1:** `mcp_config_parser.dart` lädt `pluginmcp:<plugin>:<id>` über `PluginManager.getActivePluginMcpFiles` (strikt Opt-In über `PluginsConfig.enabledMcpServers`). `mcp_catalog.dart` bietet 6 kuratierte offizielle Presets (`context7`, `playwright`, `github`, `postgres` via `@microsoft/postgres-mcp`, `supabase`, `slack`) über `mcp.catalog.list`/`.install`. `mcp_oauth_client.dart` implementiert OAuth 2.1 (PKCE S256, RFC 9728/8414, optionale RFC 7591 DCR, Loopback `127.0.0.1:0`, Vault `mcp_oauth_*`, Auto-Refresh & einmaliges `401`-Retry) via `mcp.oauth.start`/`.status`/`.disconnect`. Nicht-codierende MCPs laufen bei `coding.mcpEnabled: true` unabhängig von `coding.enabled`.
- **HITL/System-1:** Alle MCP-`tools/call` laufen durch `Agent._executeToolWithHITL`: Read-only-Policy (`isReadOnlyMcpInvocation`, fail-closed für `mcp__*` und `mcp_call`) → HITL (MCP-Calls sind sensitiv, außer explizit deklarierte `readOnlyTools`) → System-1-Payload-Scoring (`Destructive action risk` + MCP-spezifische Hypothese ≥ 0.65 ⇒ HITL) → Sandbox/Timeout.

**HITL-Ausnahme für Projekt-Patches:** Läuft eine aktive Coding-Route in einem **expliziten Projekt-Workspace** (nicht `~/.ghost/workspace`), sind `apply_patch`/`edit_file` auf Dateien **innerhalb** dieses Workspaces von der HITL-Bestätigung ausgenommen (`CodingWorkspaceEditPolicy`). Der Zielpfad wird über `FileSystemTools.resolveSafePath` geprüft (fail-closed für `../`, absolute Pfade und Symlink-Escapes). `bash`, `terminal`, MCP-Schreibzugriffe und Ziele außerhalb des Workspaces bleiben HITL-geschützt; `ERFORDERT_HITL`-Skills erzwingen weiterhin eine Freigabe. System-1 bewertet den Payload weiterhin und loggt den Score, erzwingt für diese Ausnahme aber kein HITL.
- **Tool-Namen:** injiziert als `mcp__<server>__<tool>` (nur für die erkannten Sprachen, max. 24 pro Turn); Dispatch über `CodingRuntime.callMcpTool`, nicht über die globale Registry.

### 10.5 Tools & Progressive Disclosure
| Tool | Zweck | Read-only |
|---|---|---|
| `ghost_coding_route` | Route-Vorschau (Agent/Endpunkt/MCP/Sprachen) | ja |
| `ghost_lookup_docs` | On-Demand-Doku/Signaturen über Sprach-MCP (kein Schema-Prompt-Bloat), Ausgabe auf **2500 Zeichen** begrenzt | ja |
| `mcp_list_servers` | Kompakter Index aller Ontologie-, Plugin- und Skill-MCP-Server (inkl. fehlender Vault-Key-Namen) | ja |
| `mcp_describe_server` | Lazy Tool-Liste für einen aktivierten MCP-Server (max. 6000 Zeichen) | ja |
| `mcp_call` | Expliziter MCP-Tool-Aufruf (read-only oder allowlisted; Plugin-Server ohne `readOnlyTools` sind HITL-geschützt) | nein |
| `apply_patch` | Kompakte SEARCH/REPLACE-Blöcke, atomar, mit Verifikation | nein |

`apply_patch`/`edit_file` verifizieren nach dem Schreiben über den laufenden Sprach-MCP (Analyzer/Linter) bzw. lokal (`dart analyze`, `python3 -m py_compile`, `tsc --noEmit`, `cargo check`). Für Dart wird `dart analyze --no-fatal-warnings [<datei>]` aufgerufen — **kein** `--no-fatal-infos` (das Flag existiert nicht, `dart analyze` bricht sonst mit Exit 64 ab); Infos sind per Default nicht fatal. **Korrektur-Budget:** `CodingConfig.maxVerifyAttempts` (Default 2) – nach zwei fehlgeschlagenen Verifikationen verweigert `apply_patch` weitere Patches an dieser Datei (`VERIFY LOOP LIMIT`), damit kleine CPU-Modelle nicht endlos schleifen. Budget wird pro Session/Turn zurückgesetzt.

### 10.6 Konfiguration
`GhostConfig.coding` (`CodingConfig`): `enabled`, `autoRoute`, `verifyAfterEdit`, `mcpEnabled`, `mcpIdleTimeoutSeconds` (10–3600), `maxConcurrentMcpServers` (1–10), `maxVerifyAttempts` (0–5). Validierung in `lib/engine/config/schema.dart`, RPC `config.updateCoding`, UI-Spiegel in `lib/core/models/config_models.dart`. `coding.enabled=false` deaktiviert Routing, MCP und Verifikation vollständig (Feature-Parität zu vorher).

### 10.6b Toolbox-UI „Coding & MCP"
`lib/ui/screens/shell/settings/coding_tab.dart` ist der 6. Toolbox-Untertab (`settings.coding.tab`) und hält sich an „The Monolith": `AppSettingsPage`, `AppSettingsTile`/`AppHoverCard`, `AppSectionHeader`/`AppSectionLabel`, `AppSwitch`, `AppActionButton`, `AppSaveButton`, `AppFormField`, `AppUnifiedPicker`, Abstände über `AppConstants.settings*Spacing`, Tiny-Uppercase-Statuschips (8 % Opacity, 2 px Radius). Inhalt:

- **Master-Toggle** `coding.enabled` (sofort via `config.updateCoding`, `SettingsSaveMixin`), mit Live-Zusammenfassung (Endpunkte online, MCP laufend).
- **Inferenz-Endpunkte**: Karten aus `coding.endpoints.list` (Label, Modell, Provider-Typ, `ctx`, `schemaMode`, Basis-URL) mit Status-Chip (online/offline/unbekannt), „Endpunkt prüfen" pro Karte und „Jetzt prüfen" für alle (`coding.endpoints.probe`, nutzt `EndpointProbe` inkl. Cache-Invalidierung). Bearbeiten-Dialog für `providerType`, `baseUrl`, `modelId`, `ctx`, `schemaMode` (+ `providerId` bei `native_provider`) → `coding.endpoints.update` schreibt kanonische Metadaten über `CodingRuntime.updateEndpoint(...)` in den Ontologie-Knoten, invalidiert den Probe-Cache und hält `ontology_backup.json` aktuell.
- **MCP-Server**: Karten aus `coding.mcp.list` mit `enabled`-Switch (`coding.mcp.setEnabled`, stoppt den Server beim Deaktivieren), Lifecycle-Chip `idle|running|cooldown|disabled` und Stopp-Aktion (`coding.mcp.stop`) für laufende Server. Status wird alle 5 s aktualisiert, solange die Settings offen sind.
- **Grenzen**: `maxVerifyAttempts` und `mcpIdleTimeoutSeconds` als Zahlenfelder, gespeichert über den Toolbox-Save (`config.updateCoding`).

RPCs: `lib/engine/gateway/coding_router.dart` (`coding.endpoints.list|probe|update`, `coding.mcp.list|setEnabled|stop`, `coding.status`), registriert in `InternalGatewayManager.start()`; `config.get` liefert den `coding`-Block mit.

### 10.7 Tests
`test/` enthält Unit-Tests für Patch-Parser, Schema-Adapter/GBNF, Config/Endpoint-Parsing, MCP-Lifecycle (Fake-Transport), Ontologie-Seeding/Schutz und die Verwaltungs-API der UI (`coding_runtime_management_test.dart`: Endpunkt-Update inkl. Backup-Sichtbarkeit, MCP-Enable/Status). Die Ontologie-Tests benötigen eine **ObjectBox-Native-Library ≥ 6.0.0**; in `flutter test` wird die System-Library geladen, daher ggf. mit der gebündelten Library starten:

```bash
LD_LIBRARY_PATH="$PWD/build/linux/x64/debug/bundle/lib" flutter test test/coding_ontology_seeder_test.dart test/coding_runtime_management_test.dart
# ohne passende Library werden diese Tests mit "SKIP:" übersprungen
```
