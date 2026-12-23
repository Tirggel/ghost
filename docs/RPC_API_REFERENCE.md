# 🔌 RPC API Reference — Ghost

The Ghost Gateway communicates with clients using **JSON-RPC 2.0** over **WebSockets**. This enables real-time, bidirectional communication between UI clients, IDE/browser extensions, and the backend engine.

---

## 🌐 Connection Details

- **Protocol**: WebSocket (`ws://` or `wss://`)
- **Port**: `3000` (default)
- **Endpoint**: `/` (and `/acp` for Agent Client Protocol)

---

## 🔐 Authentication

If authentication is enabled, call `auth.login` as the first message after connecting.

### `auth.login`
**Params:**
- `password`: (String) The gateway password.
- `token`: (String) Alternatively, an existing session token.

**Response:**
- `authenticated`: (Boolean)

---

## 🛠️ Gateway Control

### `gateway.health`
Lightweight health probe.
**Response:**
- `status`: `"ok"`
- `timestamp`: (ISO String)

### `gateway.status`
Returns the current status of the gateway server.
**Response:**
- `status`: `"running"`
- `port`: (Int)
- `bind`: (String) Bound interface address.
- `clients`: (Int) Count of connected clients.
- `authMode`: (String) Active authentication mode.
- `uptime`: (Int) Seconds since start.
- `startedAt`: (ISO String)

### `gateway.methods`
Lists all registered RPC methods.
**Response:**
- `methods`: (Array of Strings)

### `gateway.restart`
Restarts the gateway server (and triggers full restart callback if attached).

---

## ⚙️ Configuration Methods

### `config.get`
Returns the complete application state.
**Response includes:**
- `agent`, `memory`, `user`, `identity`, `integrations`, `channels`, `tools`, `security`, `workspaces`, `customAgents`, `gateway`, `coding`.
- `vault.keys`: List of keys stored in the encrypted vault.
- `detectedLocalProviders`: Auto-detected local AI endpoints (e.g. Ollama, LM Studio, llama.cpp).

### `config.getKey` / `config.setKey`
Manage API keys and secrets in the encrypted vault.
**Params:**
- `service`: (String, e.g., `"openai"`, `"google_workspace"`, `"telegram"`, `"reown_project_id"`, `"payment_card_number"`, `"payment_card_holder"`, `"payment_card_expiry"`, `"payment_card_cvv"`, `"agent_wallet_private_key"`, `"binance_api_key"`, `"binance_secret_key"`, `"binance_demo_api_key"`, `"binance_demo_secret_key"`)
- `key`: (String; passing `""` removes the key unless still referenced by an active agent)

### `config.getChannelToken`
Retrieves the secure token for a communication channel.
**Params:**
- `channelId`: (String, e.g., `"telegram"`, `"whatsapp"`)

**Response:**
- `token`: (String)

### `config.getTelegramToken`
Legacy helper that returns the stored Telegram bot token (`token`: String). Prefer `config.getChannelToken` with `channelId: "telegram"`.

### `config.testKey`
Tests a connection or key validity (`service`, `key`).

### `config.setModel`
Updates the default agent's model (and optionally provider).
**Params:**
- `model`: (String)
- `provider`: (String, optional)

### `config.listModels` / `config.listModelsDetailed`
Lists available models for a provider.
**Params:**
- `provider`: (String)
- `apiKey`: (String, optional)

### `config.getModelCapabilities`
Returns the input modalities of a specific model, with provenance.

**Params:**
- `provider`: (String)
- `model`: (String)
- `forceRefresh`: (bool, optional) Bypasses the 15-minute metadata cache.

**Response:**
- `capabilities`: `{text, image, audio, video, pdf, known}` (booleans).
  `known: false` means "could not be determined" — not "text-only".
- `source`: `metadata` (provider API), `curated` (Ghost family table),
  `override` (user), `autoLearned` (learned from a provider error) or `unknown`.
- `detail`: (String, optional) Short explanation of the source.

Capabilities are intersected with what Ghost can actually serialize on the
wire, so a modality is only reported as supported when the request path can
deliver it (the Gemini provider transports image/audio/video/PDF; the
OpenAI-compatible, Anthropic and Ollama providers transport images).

### `config.getModelCapabilitiesOverrides`
Returns all stored per-model overrides (`overrides`, keyed `provider/model`).

### `config.setModelCapabilitiesOverride`
Stores or removes a user override.
**Params:**
- `provider`, `model`: (String)
- `capabilities`: (object or null) `{text, image, audio, video, pdf}`; `null`
  removes the override and restores detection.

### `config.listModelsDetailed` (capabilities)
Each entry is `{id, capabilities, source}` (`source` as above).

### `agent.chat` attachments
`attachments` is an array of `{name, mimeType, data}` with `data` as base64.
The engine projects them per model: native modalities are sent as provider
parts, PDFs/text files are embedded as bounded text, and anything the model or
transport cannot handle is replaced by an explicit `[ATTACHMENT NOTICE]` in the
prompt (never dropped silently). Limits: 10 MB per image, 20 MB per
PDF/audio/video file, 6 images per message.

### `config.testEmbedding`
Tests if a provider/model combination supports vector embeddings (`provider`, `model`).

### `config.updateAgent`
Updates the main agent configuration.
**Params:**
- `workspace`, `model`, `provider`, `designSystem`, `thinkingMode`: (String, optional)
- `maxTokens`: (Int, optional)
- `disabledSkills`: (Array of Strings, optional) Opt-out skill slugs (all installed skills allowed by default).
- `skills`: (Array of Strings, optional) Allowed skill slugs (automatically mapped to `disabledSkills`).
- `competencies`: (Array of Strings, optional) Explicit domain tags synced into `HAT_KOMPETENZ`.

### `config.updateUser` / `config.updateIdentity` / `config.updateIntegrations` / `config.updateChannels` / `config.updateTools`
Update specific configuration blocks. Sensitive keys and tokens are automatically filtered into the encrypted vault.

### `config.updateMemory`
Updates standard memory, RAG, Workspace RAG, and Ontology settings.
**Params:**
- `enabled`: (Boolean, optional) Standard memory toggle.
- `ragEnabled`: (Boolean, optional) ObjectBox vector RAG toggle.
- `workspaceRagEnabled`: (Boolean, optional) Workspace `rag/` indexer toggle.
- `ontologyEnabled`: (Boolean, optional) Native ObjectBox Knowledge Graph toggle.
- `ontologyAutoExtract`: (Boolean, optional) System-1-gated post-turn fact extraction toggle.
- `backend`, `embeddingProvider`, `embeddingModel`: (String, optional)
- `chunkSize`, `chunkOverlap`: (Int, optional)
- `vectorWeight`, `bm25Weight`: (Double, optional)

### `config.updateBilling`
Updates the autonomous billing and payment configuration.
**Params:**
- `limit`: (Double, optional) Maximum billing limit budget.
- `balance`: (Double, optional) Available budget balance.
- `autonomous`: (Boolean, optional) If true, executes payments autonomously without HITL confirmation.

**Response:**
- `status`: `"ok"`
- `billing`: (Object) Updated billing configuration.

### `config.updateSecurity`
Updates security and execution policies, including Human-In-The-Loop gating and System-1 Decision Middleware.
**Params:**
- `level`: (String, optional) Security level preset (`"none"`, `"low"`, `"medium"`, `"high"`).
- `humanInTheLoop`: (Boolean, optional) Requires explicit user confirmation for sensitive actions and `ERFORDERT_HITL` skills.
- `promptHardening`: (Boolean, optional) Defends against prompt injection and jailbreak instructions.
- `restrictNetwork`: (Boolean, optional) Restricts outbound network access.
- `promptAnalyzers`: (Boolean, optional) Pre-flight prompt analyzers.
- `system1Middleware`: (Boolean, optional) Enables local ModernBERT INT8 ONNX middleware for pre-flight safety, payload risk scoring, smart HITL, and ontology memory-poisoning protection.

### `config.getGoogleCredentials`
Retrieves the Google OAuth client IDs and secrets from the vault.

---

## 🤖 Agent Methods

### `agent.chat`
Sends a message to an agent (supports `/goal`, `/plan`, `/review`, `/fix`, `/think`, `/boost`, `/grill-me`, `/swarm`, `/teamwork`, and `/browser` commands with automatic Ontology routing when no explicit `agentId` is pinned).
**Params:**
- `content`: (String) The message text.
- `agentId`: (String, optional) Target agent profile ID (`"__auto__"` triggers Ontology routing for `/goal`/`/plan`).
- `sessionId`: (String, optional) Target an existing session.
- `attachments`: (Array of Objects, optional) File/image attachments.
- `workspaceId`: (String, optional) Registered project ID (or `"default"`) to scope this turn's workspace via `workspaceDirOverride` without mutating concurrent sessions.
- `workspaceDir`: (String, optional) Trusted dynamic workspace directory override (validated against registered workspaces).
- `channelType`: (String, optional) Channel identifier (e.g. `"gateway"`, `"vscode"`).
- `peerId`, `groupId`: (String, optional)
- `model`, `provider`: (String, optional) Per-turn override (`overrideModel: true` also pins the session). Values without `overrideModel` are only echoed by the UI and do **not** change the session default.
- `overrideModel`: (bool, optional) Persist `model`/`provider` as the explicit session pin.

**Response:**
- `sessionId`: (String)
- `status`: `"processing"`

### `agent.editMessage`
Edits a previous user message, truncates subsequent history, and re-runs the agent turn.
**Params:**
- `sessionId`: (String)
- `content`: (String)
- `userMessageIndex`: (Int, optional)
- `attachments`, `channelType`, `peerId`, `groupId`, `model`, `provider`, `agentId`, `workspaceId`, `workspaceDir`: (Optional)

### `agent.history`
Retrieves the message history for a session (`sessionId`, optional `maxMessages` default `50`).

---

## 📂 Session Management

### `agent.sessions`
Lists all active sessions (including `workspaceId`, `workspaceName`, and `approvedHitlSkills` summaries).

### `agent.searchSessions`
Searches visible user-facing sessions case-insensitively by metadata (title, agent, workspace) and full message transcript contents (`query`, optional `limit` defaulting to `100`). Returns `{ "sessionIds": [...] }`.

### `agent.deleteSession`
Deletes a single session, a batch of sessions, or all sessions.
**Params:**
- `sessionId`: (String, optional) Single session ID to delete.
- `sessionIds`: (Array of Strings, optional) Batch deletion list.
- `all`: (Boolean, optional) If true, deletes all sessions.

### `agent.deleteAllSessions`
Deletes all persisted sessions and broadcasts `agent.sessions_cleared`.

### `agent.setSessionModel`
Pins the LLM model and optional provider for a specific session (`sessionId`, `model`, optional `provider`); creates the session when it does not exist yet. `model: "auto"` clears the pin, so `Auto (Ontology)` routing applies again.

### `agent.setSessionTitle`
Manually renames a session (`sessionId`, `title`) with `isTitleManual: true` protection against automatic re-titling, and broadcasts `agent.session_updated`.

### `agent.stop`
Interrupts active generation/streaming for a session (`sessionId`).

### `agent.revokeSessionSkillApproval`
Revokes a session-scoped HITL approval for a non-critical skill (`sessionId`, `skillSlug`) and returns `{ status, sessionId, skillSlug, revoked, approvedHitlSkills }`.

### `agent.activeRuns`
Lists all currently running and recently finished agent/subagent runs (`runs`, `activeCount`) tracked by `ActiveRunTracker` (including `boost`, `swarm`, `teamwork`, `browser`, `cron`, and `subagent` runs).

### `agent.stopRun`
Cancels a specific running agent or subagent run by `sessionId` (`stopped`: true).

---

## 🧠 Memory & Ontology Management

### `memory.backup` / `memory.restore`
Back up or restore the Standard (Hive) Memory database (`data` JSON string).

### `memory.rag.backup` / `memory.rag.restore`
Back up or restore the RAG (ObjectBox Vector) Memory database (`data` JSON string).

### `memory.ontology.backup` / `memory.ontology.restore`
Export or import the portable Knowledge Graph JSON (`relations`, `nodes`, `edges`).
**Params (restore):**
- `data`: (String) JSON string exported by `memory.ontology.backup`.

### `memory.ontology.stats`
Returns counts for `relations`, `nodes`, `edges`, `skills`, `linkedSkills`, `personalEdges`, and `governanceEdges`.

### `memory.ontology.list`
Lists Knowledge Graph triples, entity nodes, and T-Box relation definitions.
**Params:**
- `category`: (String, optional) `"all"`, `"personal"`, `"governance"`, or `"rules"`.
- `query`: (String, optional) Case-insensitive filter across labels, keys, types, or predicates.
- `limit`: (Int, optional) Default `200`.
- `offset`: (Int, optional) Default `0`.

### `memory.ontology.assert`
Asserts or updates a Knowledge Graph triple (`ontology.changed` broadcasted).
**Params:**
- `subject`, `predicate`, `object`: (String, required)
- `subjectType`, `objectType`, `subjectKey`: (String, optional)
- `confidence`: (Double, optional) Default `1.0`.

### `memory.ontology.deleteEdge`
Deletes a single triple edge (`edgeId`: Int).

### `memory.ontology.deleteNode`
Deletes an entity node and all incident edges (`canonicalKey`: String).

### `memory.ontology.query`
Executes a multi-hop graph traversal (`1–4` hops) and returns both `result` and `promptPreview`.
**Params:**
- `entity`: (String) Entity label or `canonicalKey`.
- `maxDepth`: (Int, optional) `1–4` (default `2`).
- `maxResults`: (Int, optional) Default `30`.
- `includeIncoming`: (Boolean, optional) Default `true`.

### `memory.ontology.exportDataset`
Exports Knowledge Graph triples into Unsloth/HuggingFace-compatible `messages` JSONL training data.
**Params:**
- `options`: (Object, optional) `{ includePersonalFacts, includeContactDetails, includeGovernance, allowedPredicates, excludedPredicates, includeExtractionTasks, includeQaTasks, includeNegativeExamples, anonymizePii }`.

**Response:**
- `jsonl`: (String) Full JSONL payload.
- `stats`: (Object) Counts (`totalExamples`, `extractionCount`, `qaCount`, `negativeCount`, `includedTriplesCount`, `anonymized`).
- `previews`: (Array of Strings) Sample JSONL lines.

### `memory.ontology.importDataset`
Imports structured facts from SFT JSONL extraction rows (`jsonl`: String) and broadcasts `ontology.changed`.
**Response:**
- `result`: `{ linesProcessed, extractionRows, importedFacts, duplicateFacts, replacedFacts, skippedRows, errors }`.
- `stats`: Updated ontology statistics.

### `config.clearMemory`
Wipes the specified memory database (`"standard"`, `"rag"`, or `"ontology"`). For `"ontology"`, clears learned personal facts while keeping default T-Box rules and active skill/agent governance links intact, returning a summary (`clearedPersonalEdges`, `governanceEdges`, etc.).
**Params:**
- `type`: (String) `"standard"`, `"rag"`, or `"ontology"`.

---

## 📁 Multi-Workspace & Code Projects

Implemented in [`WorkspaceRouter`](../lib/engine/gateway/workspace_router.dart) and [`WorkspaceManager`](../lib/engine/workspace/workspace_manager.dart):

### `workspace.list`
Lists `[defaultProject, ...registeredProjects]` enriched with live `exists`, `isGitRepo`, and `gitBranch` metadata, plus `activeWorkspaceId`, `defaultWorkspacePath`, and `activePath`.

### `workspace.add`
Registers an existing local project directory (rejects system/credential paths).
**Params:**
- `path`: (String, required) Local directory path.
- `name`: (String, optional) Display name.
- `icon`: (String, optional)
- `select`: (Boolean, optional) Activate immediately (default `true`).

### `workspace.create`
Creates a new local project directory on disk and registers it.
**Params:**
- `parentDir`: (String, required) Target parent directory.
- `name`: (String, required) Validated folder/project name.
- `gitInit`: (Boolean, optional) Run `git init` safely via argument list (`runInShell: false`).
- `icon`: (String, optional)
- `select`: (Boolean, optional) Default `true`.

### `workspace.select`
Sets the active workspace (`id`: String, including `"default"`) and updates agent system prompts + project-isolated Workspace RAG without mutating unrelated concurrent turns.

### `workspace.remove`
Removes a registered project (`id`: String) from Ghost's list without deleting any local files on disk (falls back to `"default"` if active).

---

## 🧑‍💻 Coding & MCP

Implemented in [`coding_router.dart`](../lib/engine/gateway/coding_router.dart) and the coding runtime. Endpoints and MCP servers are `OntologyNode`s, so every change is part of `ontology_backup.json`.

### `config.updateCoding`
Updates the `coding` block of `config.json` / `ghost.json`. All fields are optional and merged into the current configuration.
**Params:**
- `enabled`: (bool) Master switch; `false` disables routing, MCP and verification.
- `autoRoute`: (bool) Resolve coding agent/endpoint from the ontology per turn.
- `verifyAfterEdit`: (bool) Run analyzer/linter verification after `apply_patch` / `edit_file`.
- `mcpEnabled`: (bool) Allow lazy MCP servers.
- `mcpIdleTimeoutSeconds`: (int) `10–3600`.
- `maxConcurrentMcpServers`: (int) `1–10`.
- `maxVerifyAttempts`: (int) `0–5`.

**Response:**
- `status`: `"ok"`
- `coding`: the updated configuration block (same shape as `config.get`).

### `coding.status`
Returns the effective coding state.
**Response:**
- `enabled`, `autoRoute`, `verifyAfterEdit`, `mcpEnabled` (bool)
- `endpoints`, `endpointsOnline`, `servers`, `serversRunning` (int)

### `coding.endpoints.list`
Lists all `InferenzEndpunkt` nodes with live health.
**Response:**
- `endpoints`: array of
  `{key, label, providerType, providerId, baseUrl, modelId, ctx, schemaMode, fimMode, costTier, priority, enabled, status: {online, checkedAt, detail}}`.

### `coding.endpoints.probe`
Probes one endpoint or all endpoints (500 ms connect timeout for local endpoints, 30 s cache).
**Params:**
- `key`: (String, optional) Probe only this canonical key; omit to probe all.

**Response:**
- With `key`: `{key, online, endpoints}`
- Without `key`: `{online: {<key>: <bool>}, endpoints}`

### `coding.endpoints.update`
Updates an endpoint node in the ontology. At least one updatable field is required.
**Params:**
- `key`: (String, required) Canonical key, e.g. `endpoint:coding_3b`.
- `providerType`: `"ollama" | "llama_cpp" | "openai_compatible" | "native_provider"`
- `baseUrl`, `modelId`, `providerId`, `apiKeyRef`: (String)
- `ctx`: (int)
- `schemaMode`: `"native_tools" | "json_schema" | "gbnf"`
- `fimMode`: `"generate" | "infill" | "none"`
- `enabled`: (bool)

**Response:**
- `status`: `"ok"`, `endpoint`: the updated payload, `endpoints`: full list.
- Broadcasts `coding.changed` with `{"action": "endpoint.update"}`.

### `coding.mcp.list`
Lists configured MCP servers (ontology nodes and active plugin `mcp_config.json` servers).
**Response:**
- `servers`: array of `{key, label, source, pluginName?, transport, command, args, url, enabled, languages, categories, idleTimeoutSeconds, lookupTools, verifyTools, missingVaultKeys, authRef?, oauth?, state}`.
  `source` is `ontology | plugin | skill`; `state` is `idle | running | cooldown | disabled`. `oauth` contains non-secret fields only (`{connected, expired, hasRefreshToken, pending, expiresAt?, scope?}`).

### `coding.mcp.setEnabled`
Enables or disables an ontology or plugin MCP server (`key`: String, `enabled`: bool). Disabling stops a running server; plugin server toggles (`pluginmcp:*`) persist in `config.plugins.enabledMcpServers`.
**Response:**
- `status`: `"ok"`, `servers`: full list.
- Broadcasts `coding.changed` with `{"action": "mcp.toggle"}`.

### `coding.mcp.stop`
Stops a running MCP server (`key`: String).
**Response:**
- `status`: `"ok"`, `servers`: full list.
- Broadcasts `coding.changed` with `{"action": "mcp.stop"}`.

---

## 🛠️ Agent Management

### `config.addCustomAgent`
Creates a new custom agent.
**Params:**
- `agent`: (Object) `{ name, systemPrompt, provider, model, disabledSkills, skills, competencies, cronSchedule, cronMessage, designSystem, enabled, ... }`

### `config.updateCustomAgent`
Updates an existing custom agent (`agent`: `{ id, ... }`) and re-syncs Ontology permissions/competencies.

### `config.deleteCustomAgent`
Deletes a custom agent (`id`: String) and its avatar.

---

## 📦 Skills Management

### `skills.list`
Lists all installed skills (including `category`, `requiresHitl`, `hitlExempt`, `system1Exempt`, `securityLevel`, `requiredSkills`).

### `skills.create`
Creates a new skill from a template (`name`, optional `description`, `type`: `"python"|"node"|"markdown"`, optional `emoji`).

### `skills.install` / `skills.import` / `skills.downloadFromGithub`
Installs a skill from base64 ZIP (`zip`), local directory (`path`), or GitHub URL (`url`) and syncs Ontology permissions.

### `skills.getMarkdown` / `skills.updateMarkdown`
Read or modify `SKILL.md` (`slug`, and `content` for update).

### `skills.setPolicy`
Sets the per-skill HITL / System-1 toggles (`slug`, optional `hitlExempt`, optional `system1Exempt`). `true` disables the respective check for that skill; omitted fields stay unchanged. Persisted as `hitl_exempt` / `system1_exempt` in the skill's `_meta.json` and rejected for `critical`/`finance`/`security` skills.

### `skills.backup` / `skills.restore`
Back up or restore the entire skills library.

### `skills.delete`
Deletes a skill (`slug`: String) and removes its node from the Ontology Graph.

---

## 🎨 Design Systems Management

### `design.list` / `design.get` / `design.save` / `design.delete` / `design.addFromUrl` / `design.backup` / `design.restore` / `design.install`
Manage Markdown-based Design Systems (`id`, `name`, `content`, `url`, `data`, or base64 `zip`).

---

## ⚡ Automations & Scheduling

### `automations.list`
Lists all configured automations with serialized `humanSchedule`, `cronExpressions`, `nextRunAt`, and `isRunning`.
**Params:**
- `locale`: (String, optional) `"en"` or `"de"` (default `"en"`).

### `automations.get`
Returns a single automation, its recent `runs`, and up to 3 upcoming `nextRuns`.
**Params:**
- `id`: (String)
- `locale`: (String, optional)
- `runsLimit`: (Int, optional) Default `50`.

### `automations.create`
Creates and schedules a new automation.
**Params:**
- `title`: (String, required)
- `instructions`: (String, optional)
- `schedule`: (Object) `{ mode, times, daysOfWeek, intervalValue, intervalUnit, customCron }`
- `agentId`: (String, optional) `"auto"` (default, Ontology routing), `"default-agent"`, or custom agent ID.
- `agentName`, `providerOverride`, `modelOverride`: (String, optional)
- `enabled`: (Boolean, optional) Default `true`.

### `automations.update`
Updates an existing automation (`id`, plus optional `title`, `instructions`, `schedule`, `enabled`, `agentId`, `agentName`, `providerOverride`, `clearProviderOverride`, `modelOverride`, `clearModelOverride`).

### `automations.toggle`
Enables or pauses an automation (`id`: String, `enabled`: Boolean).

### `automations.delete`
Stops active runs and deletes an automation, its run history, and all linked `auto_<id>_*` sessions (`id`: String).

### `automations.runNow`
Triggers an immediate manual run in the background.
**Params:**
- `id`: (String)
**Response:**
- `status`: `"started"`, `run`: (Object), `runId`: (String), `sessionId`: (String)

### `automations.runs`
Lists execution history for an automation (`automationId`: String, optional `limit` default `50`).

### `automations.previewSchedule`
Validates an `AutomationSchedule` object and returns `valid`, `cronExpressions`, `humanSchedule`, and `nextRuns` (next 3 timestamps).

### `automations.previewRouting`
Runs a dry-run Ontology routing evaluation (`title`, `instructions`) and returns the `decision` breakdown.

### `automations.generateFromPrompt`
Uses the default AI provider and agent catalog to generate a complete editable automation `draft` from natural language (`prompt`, optional `locale`).

---

## 📋 Kanban & Task Management

### `kanban.list`
Lists tasks with optional filtering (`status`: `"backlog"|"inProgress"|"review"|"done"|"cancelled"`, `agentId`).

### `kanban.get`
Retrieves a specific task (`id`: String).

### `kanban.create`
Creates a new task (`title`, optional `description`, `priority`, `status`, `labels`, `assignedAgentId` incl. `"__auto__"` for Ontology routing, `assignedAgentName`, `createdByAgentId`, `dependsOnIds`).

### `kanban.update`
Updates an existing task (`id`, optional `title`, `description`, `priority`, `labels`, `assignedAgentId`, `assignedAgentName`, `clearAssignedAgent`, `dependsOnIds`, `dueDate`, `clearDueDate`).

### `kanban.move`
Changes a task's status or column position (`id`, `status`, optional `insertAt`). Automatically resolves `Auto (Ontologie)` when moving from `backlog` to `inProgress`.

### `kanban.assign`
Assigns a task to an agent (`id`, `agentId`, `agentName`). Passing `agentId: "__auto__"` triggers immediate Ontology routing.

### `kanban.route`
Explicitly runs or previews Ontology-based routing for a task.
**Params:**
- `id`: (String) Task ID.
- `dryRun`: (Boolean, optional) If true, returns the routing `decision` without modifying the task.

### `kanban.delete`
Deletes a task (`id`: String).

### `kanban.addSubtask` / `kanban.toggleSubtask` / `kanban.removeSubtask`
Manage checklist subtasks (`taskId`, `title` for add, `subtaskId` for toggle/remove).

### `kanban.addComment`
Adds a comment to a task (`taskId`, `content`, optional `authorId`, `authorName`).

---

## 🐝 Swarm Board & Collaboration

Implemented in [`SwarmRouter`](../lib/engine/gateway/swarm_router.dart):

### `swarm.list`
Lists all persisted and active Swarm runs sorted newest-first (`swarms`).

### `swarm.get`
Retrieves a single Swarm run including its roster (`members`) and board messages (`id`: String → `swarm`).

### `swarm.active`
Returns the currently active Swarm run or the latest finished run (`swarm`).

### `swarm.postMessage`
Posts a live user steering message onto the shared Swarm Board (`id`: String, `content`: String → `message`).

### `swarm.cancel`
Cancels an active Swarm run and its running workers (`id`: String → `cancelled`: true).

---

## 📧 Email Integration

### `email.listAccounts` / `email.getAccount` / `email.saveAccount` / `email.deleteAccount` / `email.testAccount`
Manage IMAP/SMTP accounts (`id`, `account`, `imapPassword`, `smtpPassword`). Credentials are stored encrypted in the vault.

### `email.listFolders` / `email.listEmails` / `email.triggerScan`
Sync and list IMAP folders and cached emails (`accountId`, `folder`, `limit`, `offset`, `filter`, `count`).

### `email.markFlags` / `email.moveEmail` / `email.moveEmails` / `email.emptyFolder` / `email.deleteEmailPermanently` / `email.deleteEmailsPermanently`
Update read/favorite flags, move single/batch emails, empty folders, or permanently delete messages.

### `email.sendEmail` / `email.generateReply` / `email.getAttachmentNames` / `email.downloadAttachment`
Send Markdown emails via SMTP (with optional `attachmentPaths`), generate AI reply drafts (`reply`), inspect attachment names, and download attachments (`path`).

---

## 🛠️ Maintenance & System

### `config.factoryReset`
Wipes the entire application state, including all databases, automations, ontology store, and vault, then reboots into setup mode.
**Params:**
- `confirm`: (String, required if unauthenticated) Must be `"CONFIRM_RESET"`.

### `config.backup`
Creates an encrypted ZIP archive of the system state with a `backup_manifest.json`.
**Params:**
- `sections`: (Array of Strings, optional) Any combination of `["config", "vault", "sessions", "skills", "design", "automations", "memory", "ontology"]` (defaults to all). `"ontology"` exports portable `ontology_backup.json` independently from `objectbox_rag`.

**Response:**
- `path`: (String) Path to the temporary ZIP file on the host.
- `filename`: (String) Suggested filename.

### `config.inspectBackup`
Inspects a backup ZIP archive (`path` or base64 `zip`) and returns its contained sections (`hasManifest`, `sections`, `createdAt`).

### `config.restore`
Restores full or selected sections (`sections`, `path` or base64 `zip`) from a backup archive. Supports zero-restart live hot-restore (`restartRequired: false`, broadcasting `ontology.changed`) when only `"ontology"` is restored; other sections trigger a clean gateway restart (`restartRequired: true`).

---

## 💬 Channel Management

### `channels.getErrors`
Retrieves current connection errors for active channels (`clear`: Boolean, `channelType`: String).

---

## 📡 Events (Server-to-Client)

The gateway broadcasts real-time events to all authenticated clients:

- `agent.stream`: Partial response token `{ "sessionId": "...", "chunk": "..." }`
- `agent.activity`: Live tool/status activity `{ "sessionId": "...", "activity": "..." }`
- `agent.response`: Final assistant message `{ "sessionId": "...", "message": { ... } }`
- `agent.error`: Turn execution error `{ "sessionId": "...", "error": "..." }`
- `agent.session_updated`: Session title, manual rename flag (`isTitleManual`), agent routing, `workspaceId`/`workspaceName`, `approvedHitlSkills`, or edit update `{ "sessionId": "...", "title": "...", ... }`
- `agent.hitl_resolved`: Pending HITL request resolved remotely from an authorized messaging channel `{ "sessionId": "...", "approved": true|false, "requestId": "A4F2", "source": "telegram" }`
- `agent.session_deleted` / `agent.sessions_cleared`: Session deletion notifications
- `agent.runs_changed`: Active subagent runs updated `{ "activeCount": 2 }`
- `workspaces.changed`: Project added, created, selected, removed, or synced `{ "action": "add"|"create"|"select"|"remove"|"sync", "activeWorkspaceId": "...", "projectId": "..." }`
- `config.changed` / `skills.changed` / `plugins.changed` / `design.changed`: Configuration, plugin, or asset updates
- `coding.changed`: Inference endpoint or MCP server changed `{ "action": "endpoint.update"|"mcp.toggle"|"mcp.stop"|"mcp.catalog.install"|"mcp.oauth.disconnect" }`
- `ontology.changed`: Knowledge Graph nodes, edges, or rules updated
- `automations.changed`: Automation created, updated, deleted, or run state changed `{ "automationId": "...", "action": "..." }`
- `automations.run_updated`: Live run progress/completion `{ "automationId": "...", "run": { ... } }`
- `swarm.changed`: Swarm run status or roster changed `{ "swarmId": "..." }`
- `swarm.message`: New message posted on the Swarm Board `{ "swarmId": "...", "message": { ... } }`
- `kanban.changed`: Task created, updated, routed, moved, or deleted
- `email.accountsChanged` / `email.changed`: Email account or mailbox updates
- `gateway.error` / `gateway.log`: Channel errors and live gateway logs

---

## 🧩 Plugins, Lifecycle Hooks & Rules

Implemented in [`PluginRouter`](../lib/engine/gateway/plugin_router.dart):

- `plugins.list`: Lists installed plugin bundles (`~/.ghost/plugins/`, including per-plugin `mcpServers[]` with state, `missingVaultKeys`, and non-secret `oauth` status), `enabledMcpServers`, `hooksEnabled`, `loadWorkspaceRules`, and `trustedWorkspaceHooks`.
- `plugins.setEnabled`: `{ "name": "...", "enabled": true|false }` — toggles a bundle (opt-out via `plugins.disabled[]`; disabling stops running `pluginmcp:<name>:*` servers).
- `plugins.remove`: `{ "name": "..." }` — removes a bundle safely (traversal-guarded; stops its MCP servers and prunes `enabledMcpServers`).
- `plugins.importZip`: `{ "zipBase64": "..." }` — imports a plugin ZIP archive (traversal entries are discarded; imported MCP servers start disabled).
- `plugins.setHooksEnabled`: `{ "enabled": true|false }` — master toggle for `hooks.json`.
- `plugins.setRulesEnabled`: `{ "enabled": true|false }` — toggles auto-loading of `GEMINI.md`/`AGENTS.md` (explicit project workspaces only) and plugin `rules/*.md` (48 KB/file, 96 KB total budget).
- `plugins.trustWorkspaceHooks`: `{ "workspaceDir": "...", "trusted": true|false }` — manages explicit opt-in trust for workspace-local `.ghost/hooks.json`.
- `mcp.catalog.list`: Lists curated official MCP catalog presets (`context7`, `playwright`, `github`, `postgres`, `supabase`, `slack`) with `installed`, `enabled`, `missingVaultKeys`, `requiresOAuth`, and non-secret `oauth` status.
- `mcp.catalog.install`: `{ "id": "...", "secrets"?: { ... }, "overwrite"?: false }` — writes a reversible `~/.ghost/plugins/mcp-<id>/` bundle (disabled by default); `secrets` accepts only the preset's declared non-blocked Vault keys.
- `mcp.oauth.start`: `{ "serverKey": "...", "clientId"?: "...", "clientSecret"?: "...", "scopes"?: [...] }` — starts an OAuth 2.1 (PKCE S256) loopback flow (`127.0.0.1:0`) with RFC 9728/8414 discovery and optional RFC 7591 registration; returns `{ authRef, authorizationUrl, redirectUri }`.
- `mcp.oauth.status`: `{ "serverKey": "..." }` — returns non-secret OAuth status (`connected`, `expired`, `hasRefreshToken`, `pending`, `expiresAt?`, `scope?`).
- `mcp.oauth.disconnect`: `{ "serverKey": "..." }` — cancels pending flows, deletes the Vault token bundle (`mcp_oauth_*`), and closes the active server connection.

---

## 🤖 Agent Client Protocol (ACP) & Antigravity

Ghost supports the standard **Agent Client Protocol (ACP)** for AI coding environments (Google Antigravity, Zed, VS Code).

### Endpoints
- **WebSocket**: `ws://<host>:<port>/acp` (and `acp.*` methods bridged on `/`)
- **STDIO**: `dart bin/ghost_acp.dart --workspace <dir>`

### Core ACP Methods
- `initialize` / `authenticate`
- `session/new` / `session/load` / `session/prompt` / `session/cancel`
- `session/set_workspace` / `workspace/list` (per-session workspace isolation & project discovery)
- `session/review_response` / `session/set_autopilot_mode` (`reviewMode` / `autoAccept`)
- `context/providers` & `context/query` (`ghost.workspace_rag` Workspace-RAG + Ontology context)

For detailed schemas and examples, see **[Google Antigravity & ACP Guide](ANTIGRAVITY_ACP_EN.md)**.
