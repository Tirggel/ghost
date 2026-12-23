# 🔌 RPC API Referenz — Ghost

Das Ghost Gateway kommuniziert mit Clients über **JSON-RPC 2.0** via **WebSockets**. Dies ermöglicht Echtzeit-Kommunikation in beide Richtungen zwischen App, IDE-/Browser-Erweiterungen und dem Backend.

---

## 🌐 Verbindungsdetails

- **Protokoll**: WebSocket (`ws://` oder `wss://`)
- **Port**: `3000` (Standard)
- **Endpunkt**: `/` (sowie `/acp` für das Agent Client Protocol)

---

## 🔐 Authentifizierung

Falls die Authentifizierung aktiviert ist, muss als erste Nachricht nach dem Verbindungsaufbau `auth.login` aufgerufen werden.

### `auth.login`
**Parameter:**
- `password`: (String) Das Gateway-Passwort.
- `token`: (String) Alternativ ein bestehender Sitzungs-Token.

**Antwort:**
- `authenticated`: (Boolean)

---

## 🛠️ Gateway-Steuerung

### `gateway.health`
Leichtgewichtiger Health-Check.
**Antwort:**
- `status`: `"ok"`
- `timestamp`: (ISO String)

### `gateway.status`
Liefert den aktuellen Status des Gateway-Servers.
**Antwort:**
- `status`: `"running"`
- `port`: (Int)
- `bind`: (String) Gebundene Adresse.
- `clients`: (Int) Anzahl verbundener Clients.
- `authMode`: (String) Aktiver Authentifizierungsmodus.
- `uptime`: (Int) Laufzeit in Sekunden.
- `startedAt`: (ISO String)

### `gateway.methods`
Listet alle registrierten RPC-Methoden auf (`methods`: Array von Strings).

### `gateway.restart`
Startet das Gateway (bzw. das Gesamtsystem über den Restart-Callback) neu.

---

## ⚙️ Konfigurations-Methoden

### `config.get`
Gibt den vollständigen Anwendungszustand zurück.
**Enthält u. a.:**
- `agent`, `memory`, `user`, `identity`, `integrations`, `channels`, `tools`, `security`, `workspaces`, `customAgents`, `gateway`, `coding`.
- `vault.keys`: Liste der Schlüssel im verschlüsselten Tresor.
- `detectedLocalProviders`: Automatisch erkannte lokale KI-Provider (z. B. Ollama, LM Studio, llama.cpp).

### `config.getKey` / `config.setKey`
Verwaltet API-Schlüssel und Secrets im verschlüsselten Tresor (Vault).
**Parameter:**
- `service`: (String, z. B. `"openai"`, `"google_workspace"`, `"telegram"`, `"reown_project_id"`, `"payment_card_number"`, `"payment_card_holder"`, `"payment_card_expiry"`, `"payment_card_cvv"`, `"agent_wallet_private_key"`, `"binance_api_key"`, `"binance_secret_key"`, `"binance_demo_api_key"`, `"binance_demo_secret_key"`)
- `key`: (String; `""` löscht den Schlüssel, sofern er nicht von einem aktiven Agenten verwendet wird)

### `config.getChannelToken`
Ruft den sicheren Token für einen Kommunikationskanal ab (`channelId` → `token`).

### `config.getTelegramToken`
Legacy-Helfer, der den gespeicherten Telegram-Bot-Token zurückgibt (`token`: String). Bevorzuge `config.getChannelToken` mit `channelId: "telegram"`.

### `config.testKey`
Testet eine Verbindung oder Schlüsselgültigkeit (`service`, `key`).

### `config.setModel`
Setzt das Modell (und optional den Provider) des Haupt-Agenten (`model`, optional `provider`).

### `config.listModels` / `config.listModelsDetailed`
Listet verfügbare Modelle für einen Provider auf (`provider`, optional `apiKey`).

### `config.getModelCapabilities`
Gibt die Eingabemodalitäten eines Modells samt Herkunft zurück.

**Parameter:**
- `provider`: (String)
- `model`: (String)
- `forceRefresh`: (Bool, optional) Umgeht den 15-Minuten-Metadaten-Cache.

**Antwort:**
- `capabilities`: `{text, image, audio, video, pdf, known}` (Booleans).
  `known: false` bedeutet „nicht ermittelbar“ – nicht „nur Text“.
- `source`: `metadata` (Provider-API), `curated` (Ghost-Familientabelle),
  `override` (Nutzer), `autoLearned` (aus Provider-Fehler gelernt) oder
  `unknown`.
- `detail`: (String, optional) Kurze Erläuterung der Quelle.

Die Fähigkeiten werden mit dem gekreuzt, was Ghost tatsächlich übertragen kann:
Der Gemini-Provider transportiert Bild/Audio/Video/PDF, die
OpenAI-kompatiblen, Anthropic- und Ollama-Provider nur Bilder. Eine Modalität
gilt nur dann als unterstützt, wenn der Request-Pfad sie liefern kann.

### `config.getModelCapabilitiesOverrides`
Listet alle gespeicherten Modell-Overrides (`overrides`, Schlüssel
`provider/model`).

### `config.setModelCapabilitiesOverride`
Speichert oder entfernt einen Nutzer-Override.
**Parameter:**
- `provider`, `model`: (String)
- `capabilities`: (Objekt oder null) `{text, image, audio, video, pdf}`; `null`
  entfernt den Override und stellt die Erkennung wieder her.

### `config.listModelsDetailed` (Fähigkeiten)
Jeder Eintrag ist `{id, capabilities, source}` (`source` wie oben).

### `agent.chat`-Anhänge
`attachments` ist ein Array aus `{name, mimeType, data}` mit `data` als Base64.
Die Engine projiziert sie pro Modell: native Modalitäten gehen als
Provider-Parts raus, PDFs/Textdateien werden als begrenzter Text eingebettet,
und alles, was Modell oder Transport nicht verarbeiten kann, wird durch einen
expliziten `[ATTACHMENT NOTICE]` im Prompt ersetzt (nie stillschweigend
verworfen). Limits: 10 MB pro Bild, 20 MB pro PDF/Audio/Video-Datei, 6 Bilder
pro Nachricht.

### `config.testEmbedding`
Testet, ob eine Provider-/Modell-Kombination Vektor-Embeddings unterstützt (`provider`, `model`).

### `config.updateAgent`
Aktualisiert die Konfiguration des Haupt-Agenten.
**Parameter:**
- `workspace`, `model`, `provider`, `designSystem`, `thinkingMode`: (String, optional)
- `maxTokens`: (Int, optional)
- `disabledSkills`: (Array von Strings, optional) Opt-Out-Skill-Slugs (standardmäßig sind alle installierten Skills erlaubt).
- `skills`: (Array von Strings, optional) Erlaubte Skill-Slugs (wird automatisch auf `disabledSkills` abgebildet).
- `competencies`: (Array von Strings, optional) Explizite Domänen-Tags für `HAT_KOMPETENZ`.

### `config.updateUser` / `config.updateIdentity` / `config.updateIntegrations` / `config.updateChannels` / `config.updateTools`
Aktualisiert spezifische Konfigurationsblöcke. Sensible Zugangsdaten und Token werden automatisch in den verschlüsselten Tresor verlagert.

### `config.updateMemory`
Aktualisiert Standard-Memory, RAG, Workspace-RAG und Ontologie-Einstellungen.
**Parameter:**
- `enabled`: (Boolean, optional) Standard-Speicher.
- `ragEnabled`: (Boolean, optional) ObjectBox-Vektor-RAG.
- `workspaceRagEnabled`: (Boolean, optional) Workspace-`rag/`-Indexer.
- `ontologyEnabled`: (Boolean, optional) Native ObjectBox Knowledge-Graph-Ontologie.
- `ontologyAutoExtract`: (Boolean, optional) System-1-geschützte Post-Turn-Faktenextraktion.
- `backend`, `embeddingProvider`, `embeddingModel`: (String, optional)
- `chunkSize`, `chunkOverlap`: (Int, optional)
- `vectorWeight`, `bm25Weight`: (Double, optional)

### `config.updateBilling`
Aktualisiert die autonome Abrechnungs- und Zahlungskonfiguration (`limit`, `balance`, `autonomous`).

### `config.updateSecurity`
Aktualisiert Sicherheitsrichtlinien inklusive Human-In-The-Loop und System-1 Entscheidungs-Middleware.
**Parameter:**
- `level`: (String, optional) `"none"`, `"low"`, `"medium"`, `"high"`.
- `humanInTheLoop`: (Boolean, optional) Verlangt Bestätigung vor sensiblen Aktionen und `ERFORDERT_HITL`-Skills.
- `promptHardening`: (Boolean, optional) System-Prompt-Schutz gegen Prompt-Injections/Jailbreaks.
- `restrictNetwork`: (Boolean, optional) Isoliert ausgehende Netzwerkzugriffe.
- `promptAnalyzers`: (Boolean, optional) Vorab-Analyse eingehender Prompts.
- `system1Middleware`: (Boolean, optional) Aktiviert ModernBERT INT8 ONNX für Pre-Flight-Sicherheit, Risiko-Scoring, Smart-HITL und Memory-Poisoning-Schutz.

### `config.getGoogleCredentials`
Ruft Google OAuth Client-IDs und Secret aus dem Tresor ab.

---

## 🤖 Agenten-Methoden

### `agent.chat`
Sendet eine Nachricht an einen Agenten (unterstützt `/goal`, `/plan`, `/review`, `/fix`, `/think`, `/boost`, `/grill-me`, `/swarm`, `/teamwork` und `/browser` mit automatischem Ontologie-Routing, sofern kein Agent fest vorgegeben ist).
**Parameter:**
- `content`: (String)
- `agentId`: (String, optional; `"__auto__"` erzwingt Ontologie-Routing bei `/goal`/`/plan`)
- `sessionId`: (String, optional)
- `attachments`: (Array von Objekten, optional)
- `workspaceId`: (String, optional) Registrierte Projekt-ID (oder `"default"`), um den Turn via `workspaceDirOverride` isoliert auszuführen.
- `workspaceDir`: (String, optional) Vertrauenswürdiger Workspace-Pfad-Override (gegen registrierte Workspaces validiert).
- `channelType`, `peerId`, `groupId`: (String, optional)
- `model`, `provider`: (String, optional) Override für diesen Turn (`overrideModel: true` pinnt zusätzlich die Sitzung); ohne `overrideModel` sind das nur von der UI gespiegelte Werte und ändern den Sitzungs-Standard **nicht**.
- `overrideModel`: (bool, optional) `model`/`provider` als expliziten Sitzungs-Pin speichern.

**Antwort:**
- `sessionId`: (String)
- `status`: `"processing"`

### `agent.editMessage`
Bearbeitet eine frühere Benutzernachricht, kürzt den nachfolgenden Verlauf und startet die Antwort neu.
**Parameter:**
- `sessionId`, `content`: (String)
- `userMessageIndex`: (Int, optional)
- `attachments`, `channelType`, `peerId`, `groupId`, `model`, `provider`, `agentId`, `workspaceId`, `workspaceDir`: (Optional)

### `agent.history`
Ruft den Nachrichtenverlauf einer Sitzung ab (`sessionId`, optional `maxMessages` Standard `50`).

---

## 📂 Sitzungs-Management

### `agent.sessions`
Listet alle aktiven Sitzungen auf (inklusive `workspaceId`, `workspaceName` und `approvedHitlSkills`).

### `agent.searchSessions`
Durchsucht sichtbare Nutzer-Sitzungen (Groß-/Kleinschreibung ignoriert) nach Metadaten (Titel, Agent, Workspace) sowie dem vollständigen Nachrichtentext (`query`, optional `limit`, Standard `100`). Gibt `{ "sessionIds": [...] }` zurück.

### `agent.deleteSession`
Löscht eine einzelne Sitzung (`sessionId`), eine Liste im Batch (`sessionIds`) oder alle Sitzungen (`all: true`).

### `agent.deleteAllSessions`
Löscht alle gespeicherten Sitzungen und sendet `agent.sessions_cleared`.

### `agent.setSessionModel`
Pinnt LLM-Modell und optional Provider für eine Sitzung (`sessionId`, `model`, optional `provider`); legt die Sitzung an, falls sie noch nicht existiert. `model: "auto"` hebt den Pin auf, damit `Auto (Ontologie)` wieder greift.

### `agent.setSessionTitle`
Setzt manuell den Titel einer Sitzung (`sessionId`, `title`) mit `isTitleManual: true`-Schutz vor automatischem Umbenennen und sendet `agent.session_updated`.

### `agent.stop`
Stoppt die laufende Ausführung/das Streaming für eine Sitzung (`sessionId`).

### `agent.revokeSessionSkillApproval`
Widerruft eine sitzungsbezogene HITL-Freigabe für einen unkritischen Skill (`sessionId`, `skillSlug`) und liefert `{ status, sessionId, skillSlug, revoked, approvedHitlSkills }`.

### `agent.activeRuns`
Listet alle laufenden und kürzlich beendeten Agenten-/Subagenten-Läufe (`runs`, `activeCount`) aus dem `ActiveRunTracker` (inklusive `boost`, `swarm`, `teamwork`, `browser`, `cron` und `subagent`).

### `agent.stopRun`
Bricht einen laufenden Agenten- oder Subagenten-Lauf anhand seiner `sessionId` ab (`stopped`: true).

---

## 🧠 Memory- & Ontologie-Management

### `memory.backup` / `memory.restore`
Sichert oder stellt die Standard-Datenbank (Hive) wieder her (`data` JSON-String).

### `memory.rag.backup` / `memory.rag.restore`
Sichert oder stellt die RAG-Vektordatenbank (ObjectBox) wieder her (`data` JSON-String).

### `memory.ontology.backup` / `memory.ontology.restore`
Exportiert oder importiert den portablen Knowledge Graph als JSON (`relations`, `nodes`, `edges`).
**Parameter (restore):**
- `data`: (String) JSON-Export von `memory.ontology.backup`.

### `memory.ontology.stats`
Gibt Zähler für `relations`, `nodes`, `edges`, `skills`, `linkedSkills`, `personalEdges` und `governanceEdges` zurück.

### `memory.ontology.list`
Listet Tripel, Entitäten und T-Box-Regeln aus dem Knowledge Graph.
**Parameter:**
- `category`: (String, optional) `"all"`, `"personal"`, `"governance"` oder `"rules"`.
- `query`: (String, optional) Suchfilter über Labels, Keys, Typen oder Prädikate.
- `limit`: (Int, optional) Standard `200`.
- `offset`: (Int, optional) Standard `0`.

### `memory.ontology.assert`
Speichert oder aktualisiert ein Wissens-Tripel (sendet `ontology.changed`).
**Parameter:**
- `subject`, `predicate`, `object`: (String, erforderlich)
- `subjectType`, `objectType`, `subjectKey`: (String, optional)
- `confidence`: (Double, optional) Standard `1.0`.

### `memory.ontology.deleteEdge`
Löscht eine einzelne Kante (`edgeId`: Int).

### `memory.ontology.deleteNode`
Löscht eine Entität samt aller verknüpften Kanten (`canonicalKey`: String).

### `memory.ontology.query`
Führt eine Multi-Hop-Abfrage (`1–4` Hops) aus und liefert `result` sowie `promptPreview`.
**Parameter:**
- `entity`: (String) Entitätsname oder `canonicalKey`.
- `maxDepth`: (Int, optional) `1–4` (Standard `2`).
- `maxResults`: (Int, optional) Standard `30`.
- `includeIncoming`: (Boolean, optional) Standard `true`.

### `memory.ontology.exportDataset`
Exportiert Knowledge-Graph-Tripel in einen Unsloth/HuggingFace-kompatiblen `messages`-JSONL-Trainingsdatensatz.
**Parameter:**
- `options`: (Object, optional) `{ includePersonalFacts, includeContactDetails, includeGovernance, allowedPredicates, excludedPredicates, includeExtractionTasks, includeQaTasks, includeNegativeExamples, anonymizePii }`.

**Antwort:**
- `jsonl`: (String) Vollständiger JSONL-Export.
- `stats`: (Object) Statistiken (`totalExamples`, `extractionCount`, `qaCount`, `negativeCount`, `includedTriplesCount`, `anonymized`).
- `previews`: (Array von Strings) Vorschauzeilen.

### `memory.ontology.importDataset`
Importiert strukturierte Fakten aus SFT-JSONL-Extraktionszeilen (`jsonl`: String) und sendet `ontology.changed`.
**Antwort:**
- `result`: `{ linesProcessed, extractionRows, importedFacts, duplicateFacts, replacedFacts, skippedRows, errors }`.
- `stats`: Aktualisierte Ontologie-Statistiken.

### `config.clearMemory`
Löscht die angegebene Memory-Datenbank (`type`: `"standard"`, `"rag"` oder `"ontology"`). Bei `"ontology"` werden gelernte persönliche Fakten gelöscht, während Standard-T-Box-Regeln sowie aktive Skill-/Agenten-Governance-Verknüpfungen erhalten bleiben; liefert eine Zusammenfassung (`clearedPersonalEdges`, `governanceEdges` usw.).

---

## 📁 Multi-Workspace & Code-Projekte

Implementiert in [`WorkspaceRouter`](../lib/engine/gateway/workspace_router.dart) und [`WorkspaceManager`](../lib/engine/workspace/workspace_manager.dart):

### `workspace.list`
Listet `[defaultProject, ...registeredProjects]` mit Live-Metadaten (`exists`, `isGitRepo`, `gitBranch`) sowie `activeWorkspaceId`, `defaultWorkspacePath` und `activePath`.

### `workspace.add`
Registriert einen bestehenden lokalen Projektordner (blockiert System- und Credential-Pfade).
**Parameter:**
- `path`: (String, erforderlich) Lokaler Verzeichnispfad.
- `name`: (String, optional) Anzeigename.
- `icon`: (String, optional)
- `select`: (Boolean, optional) Sofort aktivieren (Standard `true`).

### `workspace.create`
Legt einen neuen lokalen Projektordner auf der Festplatte an und registriert ihn.
**Parameter:**
- `parentDir`: (String, erforderlich) Ziel-Elternverzeichnis.
- `name`: (String, erforderlich) Validierter Projekt-/Ordnername.
- `gitInit`: (Boolean, optional) Führt `git init` sicher per Argumentliste (`runInShell: false`) aus.
- `icon`: (String, optional)
- `select`: (Boolean, optional) Standard `true`.

### `workspace.select`
Setzt den aktiven Workspace (`id`: String, inkl. `"default"`) und aktualisiert System-Prompts sowie projektisoliertes Workspace-RAG ohne Beeinflussung laufender fremder Turns.

### `workspace.remove`
Entfernt ein registriertes Projekt (`id`: String) aus der Ghost-Liste, ohne lokale Dateien auf der Festplatte zu löschen (fällt bei aktivem Projekt auf `"default"` zurück).

---

## 🧑‍💻 Coding & MCP

Implementiert in [`coding_router.dart`](../lib/engine/gateway/coding_router.dart) und der Coding-Runtime. Endpunkte und MCP-Server sind `OntologyNode`s und damit vollständig in `ontology_backup.json` enthalten.

### `config.updateCoding`
Aktualisiert den `coding`-Block in `config.json` / `ghost.json`. Alle Felder sind optional und werden mit der aktuellen Konfiguration zusammengeführt.
**Parameter:**
- `enabled`: (Bool) Master-Schalter; `false` deaktiviert Routing, MCP und Verifikation.
- `autoRoute`: (Bool) Coding-Agent/Endpunkt pro Turn aus der Ontologie auflösen.
- `verifyAfterEdit`: (Bool) Analyzer/Linter nach `apply_patch` / `edit_file` ausführen.
- `mcpEnabled`: (Bool) Lazy MCP-Server erlauben.
- `mcpIdleTimeoutSeconds`: (Int) `10–3600`.
- `maxConcurrentMcpServers`: (Int) `1–10`.
- `maxVerifyAttempts`: (Int) `0–5`.

**Antwort:**
- `status`: `"ok"`
- `coding`: der aktualisierte Konfigurationsblock (gleiche Form wie in `config.get`).

### `coding.status`
Liefert den effektiven Coding-Status.
**Antwort:**
- `enabled`, `autoRoute`, `verifyAfterEdit`, `mcpEnabled` (Bool)
- `endpoints`, `endpointsOnline`, `servers`, `serversRunning` (Int)

### `coding.endpoints.list`
Listet alle `InferenzEndpunkt`-Knoten mit Live-Health.
**Antwort:**
- `endpoints`: Array aus
  `{key, label, providerType, providerId, baseUrl, modelId, ctx, schemaMode, fimMode, costTier, priority, enabled, status: {online, checkedAt, detail}}`.

### `coding.endpoints.probe`
Prüft einen Endpunkt oder alle Endpunkte (500 ms Connect-Timeout für lokale Endpunkte, 30-s-Cache).
**Parameter:**
- `key`: (String, optional) Nur diesen kanonischen Key prüfen; weglassen, um alle zu prüfen.

**Antwort:**
- Mit `key`: `{key, online, endpoints}`
- Ohne `key`: `{online: {<key>: <bool>}, endpoints}`

### `coding.endpoints.update`
Aktualisiert einen Endpunkt-Knoten in der Ontologie. Mindestens ein änderbares Feld ist erforderlich.
**Parameter:**
- `key`: (String, erforderlich) Kanonischer Key, z. B. `endpoint:coding_3b`.
- `providerType`: `"ollama" | "llama_cpp" | "openai_compatible" | "native_provider"`
- `baseUrl`, `modelId`, `providerId`, `apiKeyRef`: (String)
- `ctx`: (Int)
- `schemaMode`: `"native_tools" | "json_schema" | "gbnf"`
- `fimMode`: `"generate" | "infill" | "none"`
- `enabled`: (Bool)

**Antwort:**
- `status`: `"ok"`, `endpoint`: das aktualisierte Payload, `endpoints`: vollständige Liste.
- Sendet `coding.changed` mit `{"action": "endpoint.update"}`.

### `coding.mcp.list`
Listet konfigurierte MCP-Server (Ontologie-Knoten und aktive Plugin-`mcp_config.json`-Server).
**Antwort:**
- `servers`: Array aus `{key, label, source, pluginName?, transport, command, args, url, enabled, languages, categories, idleTimeoutSeconds, lookupTools, verifyTools, missingVaultKeys, authRef?, oauth?, state}`.
  `source` ist `ontology | plugin | skill`; `state` ist `idle | running | cooldown | disabled`. `oauth` enthält ausschließlich nicht-geheime Felder (`{connected, expired, hasRefreshToken, pending, expiresAt?, scope?}`).

### `coding.mcp.setEnabled`
Aktiviert oder deaktiviert einen Ontologie- oder Plugin-MCP-Server (`key`: String, `enabled`: Bool). Deaktivieren stoppt einen laufenden Server; Plugin-Toggles (`pluginmcp:*`) werden in `config.plugins.enabledMcpServers` persistiert.
**Antwort:**
- `status`: `"ok"`, `servers`: vollständige Liste.
- Sendet `coding.changed` mit `{"action": "mcp.toggle"}`.

### `coding.mcp.stop`
Stoppt einen laufenden MCP-Server (`key`: String).
**Antwort:**
- `status`: `"ok"`, `servers`: vollständige Liste.
- Sendet `coding.changed` mit `{"action": "mcp.stop"}`.

---

## 🛠️ Agenten-Management

### `config.addCustomAgent`
Erstellt einen neuen Custom Agent (`agent`: `{ name, systemPrompt, provider, model, disabledSkills, skills, competencies, cronSchedule, cronMessage, designSystem, enabled, ... }`).

### `config.updateCustomAgent`
Aktualisiert einen Custom Agent (`agent`: `{ id, ... }`) und synchronisiert Ontologie-Rechte und Kompetenzen.

### `config.deleteCustomAgent`
Löscht einen Custom Agent (`id`: String) inklusive Avatar.

---

## 📦 Skills Management

### `skills.list`
Listet alle installierten Skills (inkl. `category`, `requiresHitl`, `hitlExempt`, `system1Exempt`, `securityLevel`, `requiredSkills`).

### `skills.create`
Erstellt einen neuen Skill aus einer Vorlage (`name`, optional `description`, `type`: `"python"|"node"|"markdown"`, optional `emoji`).

### `skills.install` / `skills.import` / `skills.downloadFromGithub`
Installiert einen Skill aus Base64-ZIP (`zip`), lokalem Pfad (`path`) oder GitHub-URL (`url`) und synchronisiert Ontologie-Berechtigungen.

### `skills.getMarkdown` / `skills.updateMarkdown`
Liest oder ändert die `SKILL.md` (`slug`, sowie `content` beim Update).

### `skills.setPolicy`
Setzt die per-Skill-Toggles für HITL / System-1 (`slug`, optional `hitlExempt`, optional `system1Exempt`). `true` deaktiviert die jeweilige Prüfung für diesen Skill; ausgelassene Felder bleiben unverändert. Wird als `hitl_exempt` / `system1_exempt` in der `_meta.json` des Skills gespeichert und für `critical`/`finance`/`security`-Skills abgelehnt.

### `skills.backup` / `skills.restore`
Sichert oder stellt die gesamte Skill-Bibliothek wieder her.

### `skills.delete`
Löscht einen Skill (`slug`: String) und entfernt ihn aus dem Ontologie-Graphen.

---

## 🎨 Design-System-Management

### `design.list` / `design.get` / `design.save` / `design.delete` / `design.addFromUrl` / `design.backup` / `design.restore` / `design.install`
Verwaltet Markdown-basierte Design-Systeme (`id`, `name`, `content`, `url`, `data` oder Base64-`zip`).

---

## ⚡ Automations & Zeitpläne

### `automations.list`
Listet alle Automations inklusive `humanSchedule`, `cronExpressions`, `nextRunAt` und `isRunning`.
**Parameter:**
- `locale`: (String, optional) `"de"` oder `"en"`.

### `automations.get`
Ruft eine einzelne Automation, ihre letzten `runs` sowie bis zu 3 kommende `nextRuns` ab (`id`, optional `locale`, `runsLimit` Standard `50`).

### `automations.create`
Erstellt und plant eine neue Automation.
**Parameter:**
- `title`: (String, erforderlich)
- `instructions`: (String, optional)
- `schedule`: (Object) `{ mode, times, daysOfWeek, intervalValue, intervalUnit, customCron }`
- `agentId`: (String, optional) `"auto"` (Standard, Ontologie-Routing), `"default-agent"` oder Custom-Agent-ID.
- `agentName`, `providerOverride`, `modelOverride`: (String, optional)
- `enabled`: (Boolean, optional) Standard `true`.

### `automations.update`
Aktualisiert eine bestehende Automation (`id`, optional `title`, `instructions`, `schedule`, `enabled`, `agentId`, `agentName`, `providerOverride`, `clearProviderOverride`, `modelOverride`, `clearModelOverride`).

### `automations.toggle`
Aktiviert oder pausiert eine Automation (`id`: String, `enabled`: Boolean).

### `automations.delete`
Stoppt laufende Ausführungen und löscht eine Automation samt Run-Historie und `auto_<id>_*`-Sessions (`id`: String).

### `automations.runNow`
Startet sofort einen manuellen Hintergrundlauf.
**Parameter:**
- `id`: (String)
**Antwort:**
- `status`: `"started"`, `run`: (Object), `runId`: (String), `sessionId`: (String)

### `automations.runs`
Listet die Ausführungshistorie einer Automation (`automationId`: String, optional `limit` Standard `50`).

### `automations.previewSchedule`
Validiert ein `AutomationSchedule`-Objekt und liefert `valid`, `cronExpressions`, `humanSchedule` und `nextRuns`.

### `automations.previewRouting`
Führt eine Vorschau des Ontologie-Routings durch (`title`, `instructions`) und liefert `decision`.

### `automations.generateFromPrompt`
Erzeugt mithilfe des Standard-LLMs aus einer Kurzbeschreibung (`prompt`, optional `locale`) einen vollständigen Automation-Entwurf (`draft`).

---

## 📋 Kanban & Aufgaben-Management

### `kanban.list`
Listet Aufgaben mit optionaler Filterung (`status`: `"backlog"|"inProgress"|"review"|"done"|"cancelled"`, `agentId`).

### `kanban.get`
Ruft eine spezifische Aufgabe ab (`id`: String).

### `kanban.create`
Erstellt eine neue Aufgabe (`title`, optional `description`, `priority`, `status`, `labels`, `assignedAgentId` inkl. `"__auto__"` für Ontologie-Routing, `assignedAgentName`, `createdByAgentId`, `dependsOnIds`).

### `kanban.update`
Aktualisiert eine bestehende Aufgabe (`id`, optional `title`, `description`, `priority`, `labels`, `assignedAgentId`, `assignedAgentName`, `clearAssignedAgent`, `dependsOnIds`, `dueDate`, `clearDueDate`).

### `kanban.move`
Ändert Status oder Position einer Aufgabe (`id`, `status`, optional `insertAt`). Bei Wechsel von `backlog` nach `inProgress` wird `Auto (Ontologie)` automatisch aufgelöst.

### `kanban.assign`
Weist einer Aufgabe einen Agenten zu (`id`, `agentId`, `agentName`). Mit `agentId: "__auto__"` wird direkt über die Ontologie geroutet.

### `kanban.route`
Führt das Ontologie-Routing für eine Aufgabe gezielt aus oder simuliert es.
**Parameter:**
- `id`: (String) Aufgaben-ID.
- `dryRun`: (Boolean, optional) Bei `true` wird nur `decision` berechnet, ohne den Task zu ändern.

### `kanban.delete`
Löscht eine Aufgabe (`id`: String).

### `kanban.addSubtask` / `kanban.toggleSubtask` / `kanban.removeSubtask`
Verwaltet Unteraufgaben (`taskId`, `title` für add, `subtaskId` für toggle/remove).

### `kanban.addComment`
Fügt einen Kommentar hinzu (`taskId`, `content`, optional `authorId`, `authorName`).

---

## 🐝 Swarm Board & Zusammenarbeit

Implementiert im [`SwarmRouter`](../lib/engine/gateway/swarm_router.dart):

### `swarm.list`
Listet alle gespeicherten und aktiven Swarm-Läufe absteigend nach Erstellungsdatum (`swarms`).

### `swarm.get`
Ruft einen einzelnen Swarm-Lauf inklusive Roster (`members`) und Board-Nachrichten ab (`id`: String → `swarm`).

### `swarm.active`
Liefert den aktuell aktiven Swarm-Lauf oder den zuletzt beendeten Lauf (`swarm`).

### `swarm.postMessage`
Sendet eine Live-Steering-Nachricht des Nutzers auf das gemeinsame Swarm Board (`id`: String, `content`: String → `message`).

### `swarm.cancel`
Bricht einen laufenden Swarm samt aktiver Worker ab (`id`: String → `cancelled`: true).

---

## 📧 E-Mail-Integration

### `email.listAccounts` / `email.getAccount` / `email.saveAccount` / `email.deleteAccount` / `email.testAccount`
Verwaltet IMAP/SMTP-Konten (`id`, `account`, `imapPassword`, `smtpPassword`). Passwörter werden verschlüsselt im Tresor gespeichert.

### `email.listFolders` / `email.listEmails` / `email.triggerScan`
Synchronisiert und listet IMAP-Ordner sowie zwischengespeicherte E-Mails (`accountId`, `folder`, `limit`, `offset`, `filter`, `count`).

### `email.markFlags` / `email.moveEmail` / `email.moveEmails` / `email.emptyFolder` / `email.deleteEmailPermanently` / `email.deleteEmailsPermanently`
Setzt Gelesen-/Favorit-Flags, verschiebt einzelne oder mehrere E-Mails, leert Ordner oder löscht Nachrichten endgültig.

### `email.sendEmail` / `email.generateReply` / `email.getAttachmentNames` / `email.downloadAttachment`
Sendet Markdown-E-Mails via SMTP (optional `attachmentPaths`), erstellt KI-Antwortentwürfe (`reply`), liest Anhangsnamen und lädt Anhänge herunter (`path`).

---

## 🛠️ Wartung & System

### `config.factoryReset`
Löscht den gesamten Anwendungszustand (inklusive Datenbanken, Automations, Ontologie-Store und Tresor) und startet im Setup-Modus neu.
**Parameter:**
- `confirm`: (String, erforderlich falls nicht authentifiziert) Muss `"CONFIRM_RESET"` lauten.

### `config.backup`
Erstellt ein verschlüsseltes ZIP-Archiv des Systemzustands inklusive `backup_manifest.json`.
**Parameter:**
- `sections`: (Array von Strings, optional) Beliebige Auswahl aus `["config", "vault", "sessions", "skills", "design", "automations", "memory", "ontology"]` (Standard: alle). `"ontology"` exportiert `ontology_backup.json` unabhängig von `objectbox_rag`.

**Antwort:**
- `path`: (String) Pfad zur temporären ZIP-Datei.
- `filename`: (String) Vorgeschlagener Dateiname.

### `config.inspectBackup`
Prüft ein Backup-ZIP-Archiv (`path` oder Base64-`zip`) und liefert enthaltene Sektionen (`hasManifest`, `sections`, `createdAt`).

### `config.restore`
Stellt das Gesamtsystem oder ausgewählte Sektionen (`sections`, `path` oder Base64-`zip`) wieder her. Unterstützt **Live-Hot-Restore ohne Neustart** (`restartRequired: false`, sendet `ontology.changed`), wenn ausschließlich `"ontology"` wiederhergestellt wird; andere Sektionen lösen einen sauberen Neustart aus (`restartRequired: true`).

---

## 💬 Kanal-Management

### `channels.getErrors`
Ruft aktuelle Verbindungsfehler aktiver Kanäle ab (`clear`: Boolean, `channelType`: String).

---

## 📡 Events (Server-zu-Client)

Das Gateway sendet Echtzeit-Ereignisse an alle authentifizierten Clients:

- `agent.stream`: Streaming-Token `{ "sessionId": "...", "chunk": "..." }`
- `agent.activity`: Live-Aktivität / Tool-Ausführung `{ "sessionId": "...", "activity": "..." }`
- `agent.response`: Abgeschlossene Antwort `{ "sessionId": "...", "message": { ... } }`
- `agent.error`: Fehler während eines Turns `{ "sessionId": "...", "error": "..." }`
- `agent.session_updated`: Titel-, `isTitleManual`-, Routing-, `workspaceId`/`workspaceName`-, `approvedHitlSkills`- oder Bearbeitungs-Update `{ "sessionId": "...", ... }`
- `agent.hitl_resolved`: Offene HITL-Anfrage wurde direkt aus einem autorisierten Kommunikationskanal entschieden `{ "sessionId": "...", "approved": true|false, "requestId": "A4F2", "source": "telegram" }`
- `agent.session_deleted` / `agent.sessions_cleared`: Benachrichtigungen über gelöschte Sitzungen
- `agent.runs_changed`: Laufende Subagenten aktualisiert `{ "activeCount": 2 }`
- `workspaces.changed`: Projekt hinzugefügt, erstellt, ausgewählt, entfernt oder synchronisiert `{ "action": "add"|"create"|"select"|"remove"|"sync", "activeWorkspaceId": "...", "projectId": "..." }`
- `config.changed` / `skills.changed` / `plugins.changed` / `design.changed`: Konfigurations-, Plugin- oder Asset-Änderungen
- `coding.changed`: Inferenz-Endpunkt oder MCP-Server geändert `{ "action": "endpoint.update"|"mcp.toggle"|"mcp.stop"|"mcp.catalog.install"|"mcp.oauth.disconnect" }`
- `ontology.changed`: Änderungen an Knoten, Kanten oder Regeln im Knowledge Graph
- `automations.changed`: Automation erstellt, aktualisiert, gelöscht oder Status geändert `{ "automationId": "...", "action": "..." }`
- `automations.run_updated`: Live-Updates zu einem Automation-Lauf `{ "automationId": "...", "run": { ... } }`
- `swarm.changed`: Swarm-Status oder Roster aktualisiert `{ "swarmId": "..." }`
- `swarm.message`: Neue Nachricht auf dem Swarm Board `{ "swarmId": "...", "message": { ... } }`
- `kanban.changed`: Aufgabe erstellt, aktualisiert, geroutet, verschoben oder gelöscht
- `email.accountsChanged` / `email.changed`: Änderungen an E-Mail-Konten oder Postfächern
- `gateway.error` / `gateway.log`: Kanalfehler und Live-Gateway-Logs

---

## 🧩 Plugins, Lifecycle-Hooks & Rules

Implementiert im [`PluginRouter`](../lib/engine/gateway/plugin_router.dart):

- `plugins.list`: Listet installierte Plugin-Bundles (`~/.ghost/plugins/`, inkl. `mcpServers[]` je Plugin mit Status, `missingVaultKeys` und nicht-geheimem `oauth`-Status), `enabledMcpServers`, `hooksEnabled`, `loadWorkspaceRules` und `trustedWorkspaceHooks`.
- `plugins.setEnabled`: `{ "name": "...", "enabled": true|false }` — aktiviert/deaktiviert ein Bundle (Opt-Out via `plugins.disabled[]`; Deaktivieren stoppt laufende `pluginmcp:<name>:*`-Server).
- `plugins.remove`: `{ "name": "..." }` — entfernt ein Bundle traversal-sicher (stoppt zugehörige MCP-Server und bereinigt `enabledMcpServers`).
- `plugins.importZip`: `{ "zipBase64": "..." }` — importiert ein Plugin-ZIP (Traversal-Einträge werden verworfen; importierte MCP-Server starten deaktiviert).
- `plugins.setHooksEnabled`: `{ "enabled": true|false }` — Master-Schalter für `hooks.json`.
- `plugins.setRulesEnabled`: `{ "enabled": true|false }` — steuert automatisches Laden von `GEMINI.md`/`AGENTS.md` (nur Projekt-Workspaces) und Plugin-`rules/*.md` (48 KB/Datei, 96 KB Gesamtbudget).
- `plugins.trustWorkspaceHooks`: `{ "workspaceDir": "...", "trusted": true|false }` — verwaltet das Opt-in-Trust-Gate für workspace-lokale `.ghost/hooks.json`.
- `mcp.catalog.list`: Listet kuratierte offizielle MCP-Katalog-Presets (`context7`, `playwright`, `github`, `postgres`, `supabase`, `slack`) inkl. `installed`, `enabled`, `missingVaultKeys`, `requiresOAuth` und nicht-geheimem `oauth`-Status.
- `mcp.catalog.install`: `{ "id": "...", "secrets"?: { ... }, "overwrite"?: false }` — schreibt ein reversibles Bundle unter `~/.ghost/plugins/mcp-<id>/` (startet deaktiviert); `secrets` akzeptiert nur vom Preset deklarierte, nicht blockierte Vault-Keys.
- `mcp.oauth.start`: `{ "serverKey": "...", "clientId"?: "...", "clientSecret"?: "...", "scopes"?: [...] }` — startet einen OAuth-2.1-Loopback-Flow (`127.0.0.1:0`, PKCE S256) mit RFC-9728/8414-Discovery und optionaler RFC-7591-Registrierung; gibt `{ authRef, authorizationUrl, redirectUri }` zurück.
- `mcp.oauth.status`: `{ "serverKey": "..." }` — liefert den nicht-geheimen OAuth-Status (`connected`, `expired`, `hasRefreshToken`, `pending`, `expiresAt?`, `scope?`).
- `mcp.oauth.disconnect`: `{ "serverKey": "..." }` — bricht laufende Flows ab, löscht den Vault-Token (`mcp_oauth_*`) und schließt die aktive Verbindung.

---

## 🤖 Agent Client Protocol (ACP) & Antigravity

Ghost unterstützt das standardisierte **Agent Client Protocol (ACP)** für KI-Entwicklungsumgebungen (Google Antigravity, Zed, VS Code).

### Endpunkte
- **WebSocket**: `ws://<host>:<port>/acp` (sowie `acp.*`-Methoden über `/`)
- **STDIO**: `dart bin/ghost_acp.dart --workspace <dir>`

### Zentrale ACP-Methoden
- `initialize` / `authenticate`
- `session/new` / `session/load` / `session/prompt` / `session/cancel`
- `session/set_workspace` / `workspace/list` (Session-spezifisches Workspace-Scoping & Projektliste)
- `session/review_response` / `session/set_autopilot_mode` (`reviewMode` / `autoAccept`)
- `context/providers` & `context/query` (`ghost.workspace_rag` Workspace-RAG & Ontologie-Kontext)

Detaillierte Schemata und Beispiele siehe **[Google Antigravity & ACP Anleitung](ANTIGRAVITY_ACP_DE.md)**.
