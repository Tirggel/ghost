# 🧠 Ontology & Knowledge Graph Memory — Ghost

Ghost complements traditional key-value memory (Hive) and semantic vector search (ObjectBox RAG) with a **Native ObjectBox Ontology & Knowledge Graph**. It stores structured entities, typed relations, governance rules, and multi-hop facts locally with strict security gating.

---

## 🏗️ Architecture Overview

The Knowledge Graph is backed by ObjectBox (`$stateDir/objectbox_ontology` or shared ObjectBox `Store`) and implements a classic **T-Box / A-Box** separation in [`ontology_models.dart`](../lib/engine/agent/ontology/ontology_models.dart) and [`ontology_store_service.dart`](../lib/engine/agent/ontology/ontology_store_service.dart):

| Layer | Entity Class | Responsibility |
|---|---|---|
| **T-Box (Schema & Rules)** | `OntologyRelationDef` | Defines predicates (`UPPER_SNAKE_CASE`), expected `domainType` & `rangeType`, and semantic constraints (`isFunctional`, `isTransitive`). |
| **A-Box (Entities)** | `OntologyNode` | Canonical entities with unique `canonicalKey` (e.g. `user:primary`, `place:zuerich`), display `label`, `entityType`, and `metadataJson`. |
| **A-Box (Facts & Edges)** | `OntologyEdge` | Directed triples `(subjectId) --[predicate]--> (objectId)` with `confidence` (`0.0–1.0`) and `createdAt`. |

### Semantic Rules (`isFunctional` & `isTransitive`)
- **Functional Predicates (`isFunctional = true`)**: At most one active object per `(subject, predicate)`. Asserting a new object automatically replaces prior edges (e.g., moving from Berlin to Zürich updates `WOHNT_IN` cleanly without stale contradictions).
- **Transitive Predicates (`isTransitive = true`)**: Supports recursive multi-hop traversal (depths `1–4`) via `queryFactsForEntity` (e.g., `Peter --[WOHNT_IN]--> Zürich` + `Zürich --[LIEGT_IN]--> Schweiz` yields inferred country knowledge).

---

## 📋 Built-In T-Box Predicates

Ghost seeds **30 default relation definitions** on startup:

### Personal & World Knowledge (12 Predicates)

| Predicate | Domain → Range | Functional | Transitive | Purpose |
|---|---|---|---|---|
| `WOHNT_IN` | `Person` → `Place` | ✅ | ❌ | Residence / city |
| `HEISST` | `Entity` → `Text` | ✅ | ❌ | Canonical display name (updates node label without redundant self-edge) |
| `ARBEITET_AN` | `Person` → `Project` | ❌ | ❌ | Active projects |
| `ARBEITET_BEI` | `Person` → `Organization` | ✅ | ❌ | Employer / organization |
| `LIEGT_IN` | `Place` → `Place` | ✅ | ✅ | Geographic hierarchy (city → country) |
| `TEIL_VON` | `Entity` → `Entity` | ❌ | ✅ | Part-of composition hierarchy |
| `MAG` | `Person` → `Entity` | ❌ | ❌ | Preferences / interests |
| `MAG_NICHT` | `Person` → `Entity` | ❌ | ❌ | Dislikes / exclusions |
| `HAT_BERUF` | `Person` → `Role` | ✅ | ❌ | Profession / role |
| `BENUTZT` | `Person` → `Technology` | ❌ | ❌ | Tools, languages, frameworks |
| `SPRICHT` | `Person` → `Language` | ❌ | ❌ | Spoken languages |
| `KENNT` | `Person` → `Person` | ❌ | ❌ | Known contacts / relationships |

### Contact & Family Knowledge (9 Predicates)

| Predicate | Domain → Range | Functional | Transitive | Purpose |
|---|---|---|---|---|
| `HAT_ADRESSE` | `Person` → `Place` | ✅ | ❌ | Postal address |
| `HAT_TELEFON` | `Person` → `Contact` | ✅ | ❌ | Phone number |
| `HAT_EMAIL` | `Person` → `Contact` | ✅ | ❌ | Email address |
| `HAT_GEBURTSTAG` | `Person` → `Date` | ✅ | ❌ | Birthday |
| `IST_KIND_VON` | `Person` → `Person` | ❌ | ❌ | Parent relationship |
| `IST_SOHN_VON` | `Person` → `Person` | ❌ | ❌ | Son of |
| `IST_TOCHTER_VON` | `Person` → `Person` | ❌ | ❌ | Daughter of |
| `IST_ELTERNTEIL_VON` | `Person` → `Person` | ❌ | ❌ | Parent of |
| `IST_PARTNER_VON` | `Person` → `Person` | ❌ | ❌ | Partner relationship |

### Governance, Skills & Multi-Agent Routing (5 Predicates)

| Predicate | Domain → Range | Functional | Transitive | Purpose |
|---|---|---|---|---|
| `DARF_NUTZEN` | `Agent` → `Skill` | ❌ | ❌ | Opt-out skill permission synchronized from `disabledSkills` |
| `HAT_KOMPETENZ` | `Agent` → `Domain` | ❌ | ❌ | Agent domain competency used by `TaskOrchestrator` routing (also `CodingAgent` → `CodingFaehigkeit`) |
| `GEHOERT_ZU_DOMAIN` | `Skill` → `Domain` | ✅ | ❌ | Maps each skill category to a canonical routing domain |
| `BENOETIGT_SKILL` | `Skill` → `Skill` | ❌ | ✅ | Transitive skill dependency chain loaded by `ghost_load_skill` |
| `ERFORDERT_HITL` | `Skill` → `SecurityPolicy` | ✅ | ❌ | Governance policy forcing Human-In-The-Loop approval for high/critical skills |

### Coding Infrastructure (4 Predicates)

| Predicate | Domain → Range | Functional | Transitive | Purpose |
|---|---|---|---|---|
| `NUTZT_ENDPUNKT` | `CodingAgent` → `InferenzEndpunkt` | ❌ | ❌ | Coding routing candidate |
| `UNTERSTUETZT_SPRACHE` | `McpServer` → `ProgrammingLanguage` | ❌ | ❌ | Language filter for MCP attachment |
| `BIETET_FAEHIGKEIT` | `McpServer` → `McpFaehigkeit` | ❌ | ❌ | Tools a server exposes |
| `NUTZT_MCP` | `CodingAgent` → `McpServer` | ❌ | ❌ | Attach a lazy MCP server to a coding agent |

Coding infrastructure is stored as generic `OntologyNode`s (no new ObjectBox
entity classes) with entity types `CodingAgent`, `InferenzEndpunkt`,
`CodingFaehigkeit`, `McpServer`, `McpFaehigkeit` and `ProgrammingLanguage`.
All of them and the four coding predicates are governance-protected: the
conversation fact extractor may neither create nor rewire them. Only
`CodingOntologySeeder` and the Coding settings/RPC write them. They remain part
of `ontology_backup.json`, and `CodingOntologySeeder.ensureSeeded()` repairs
missing nodes after a restore. See the **[Coding System Guide](CODING_SYSTEM_EN.md)**.

---

## 🔄 Pre-Turn Injection & Post-Turn Extraction

Handled by [`OntologyExtractor`](../lib/engine/agent/ontology/ontology_extractor.dart) inside the agent loop ([`agent.dart`](../lib/engine/agent/agent.dart)):

### 1. Pre-Turn Context Injection
Before each non-greeting turn (`rawPromptText.length >= 4`, with a 2-second timeout):
- Queries `user:primary`, the configured user name (`userConfig.name`), and up to 5 entity nodes matched directly inside the user's message (`findMatchingNodesInText`).
- Performs multi-hop traversal (`maxDepth: 2`, `maxFacts: 15`).
- Filters out internal governance predicates (`DARF_NUTZEN`, `HAT_KOMPETENZ`, `GEHOERT_ZU_DOMAIN`, `BENOETIGT_SKILL`, `ERFORDERT_HITL`, `NUTZT_ENDPUNKT`, `UNTERSTUETZT_SPRACHE`, `BIETET_FAEHIGKEIT`, `NUTZT_MCP`).
- Injects compact triples into the system prompt under `[KNOWLEDGE GRAPH (VERIFIED STRUCTURED FACTS)]`.

### 2. Async Post-Turn Extraction & Memory-Poisoning Protection
After the assistant responds, Ghost runs `OntologyExtractor.extractAndAssertFacts` asynchronously (at `temperature: 0.0`, minimum input length `12` chars, confidence threshold `>= 0.7`) to persist explicit durable user facts.

> [!IMPORTANT]
> **Strict System-1 Memory-Poisoning Protection**: Automatic post-turn fact extraction is **strictly gated** by:
> `security.system1Middleware && !system1SecurityFlagged && !hitlWasTriggered && !isAborted()`
> and is skipped for short greetings, read-only slash modes (`/review`, `/think`, `/grill-me`, `/boost`), and internal sessions (`auto_`, `cron_`, `run_`, `swarm_`, `team_`, `browser_` via `SlashCommandParser.isInternalSessionId`). Prompt-injection or phishing-flagged inputs can **never** poison long-term Knowledge Graph memory.

---

## 🛠️ Agent Tools

Agents can read and write structured knowledge directly using two built-in tools ([`ontology.dart`](../lib/engine/tools/ontology.dart)):

- **`ghost_ontology_assert`**: Stores or updates a triple `(subject, predicate, object)` with optional `subject_type`, `object_type`, and `confidence`. Automatically maps `user:primary`, `user`, `ich`, and `me` to the primary user node and replaces prior edges for functional predicates.
- **`ghost_ontology_query`**: Queries direct and multi-hop inferred facts for an entity (`max_depth` `1–4`, default `2`; `include_incoming`, default `true`).

---

## 🖥️ Settings UI: Monolith Graph Explorer, Interactive Graph View & SFT Dataset Export

Navigate to **Settings → Toolbox → Memory → Ontology** to manage the Knowledge Graph interactively:

1. **Master & Auto-Extraction Toggles**: Enable/disable Ontology Knowledge Graph injection (`ontologyEnabled`) and System-1-gated auto-extraction (`ontologyAutoExtract`).
2. **Stats & Explorer Panel**:
   - Filter views: **All**, **Personal**, **Governance**, and **Rules** (T-Box definitions), with live KPI breakdown of personal vs. system governance edges (`personalEdges` / `governanceEdges`).
   - Switch between **List Mode** (**Facts** with confidence, functional/inferred badges, and delete action; **Entities** with incident edge counts and cascading delete; **Rules** with `isFunctional` / `isTransitive` schemas) and **Interactive Graph Mode** ([`OntologyGraphView`](../lib/ui/screens/shell/settings/widgets/ontology_graph_view.dart) — force-directed pan/zoom canvas with node dragging, hover/click detail card, fullscreen toggle, and direct delete/inspect actions).
   - **+ Add Fact**: Add or update structured triples manually via dialog.
3. **SFT Training Dataset Export & Import (`OntologyDatasetDialog`)**:
   - Implemented in [`OntologyDatasetExporter`](../lib/engine/agent/ontology/ontology_dataset_exporter.dart) and [`OntologyDatasetDialog`](../lib/ui/screens/shell/settings/widgets/ontology_dataset_dialog.dart).
   - Export Knowledge Graph facts into **Unsloth / HuggingFace `messages` JSONL** across `ontology_extraction`, `ontology_qa`, and `ontology_negative` tasks.
   - Choose between **Public Preset** (excludes contact details and applies consistent PII anonymization) and **Private Preset** (full personal & contact facts for local fine-tuning), toggle individual predicates via chips, preview generated rows live, or import curated JSONL extraction rows back into the graph.
4. **Multi-Hop Query Inspector**:
   - Enter any entity (e.g. `Peter`, `user:primary`, `Zürich`) and select traversal depth (`1–4` hops).
   - Displays matched root nodes, direct facts, transitive/inferred chains (`[via: ...]`), and the exact **Pre-Turn System Prompt Preview**.
5. **Backup, Restore & Clear**:
   - Export/import portable JSON backups (`ghost_ontology.json`) with canonical key remapping.
   - Tracked as an **independent selectable `ontology` section** (`ontology_backup.json` + `backup_manifest.json`) in **Settings → Reset → Backup & Restore**, isolated from `objectbox_rag` data and supporting **zero-restart hot-restore** for pure `ontology` archives.
   - Clear learned personal facts and personal entities while preserving default T-Box rules and active skill/agent governance links (`config.clearMemory` with `type: "ontology"`, returning a reset summary of cleared personal vs. retained governance edges).

---

## 🔌 RPC API Methods

| Method | Purpose |
|---|---|
| `memory.ontology.stats` | Return relation, node, edge, skill, personal, and governance counts |
| `memory.ontology.list` | List facts, nodes, and T-Box rules filtered by `category` (`all`, `personal`, `governance`, `rules`) and `query` |
| `memory.ontology.assert` | Assert or update a structured triple (broadcasts `ontology.changed`) |
| `memory.ontology.deleteEdge` | Delete a single edge by `edgeId` |
| `memory.ontology.deleteNode` | Delete a node and all incident edges by `canonicalKey` |
| `memory.ontology.query` | Run 1–4 hop query and return `result` + `promptPreview` |
| `memory.ontology.exportDataset` | Export Unsloth/HuggingFace JSONL SFT training data with filtering & PII anonymization options |
| `memory.ontology.importDataset` | Import structured facts from SFT JSONL extraction rows (broadcasts `ontology.changed`) |
| `memory.ontology.backup` / `restore` | Export or import portable Knowledge Graph JSON |

See the **[RPC API Reference](RPC_API_REFERENCE.md)** for full request parameters and payload details.
