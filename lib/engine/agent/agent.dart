// Ghost — Agent runtime.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:logging/logging.dart';

import '../models/message.dart';
import '../models/provider.dart';
import '../models/skill_policy.dart';
import '../sessions/manager.dart';
import '../tools/registry.dart';
import '../config/secure_storage.dart';
import '../config/config.dart';
import 'providers/factory.dart';
import 'memory_system.dart';
import 'ontology/ontology_extractor.dart';
import 'ontology/ontology_models.dart';
import 'skill_hitl_approval.dart';
import 'slash_commands.dart';
import 'attachments/attachment_failure.dart';
import 'attachments/attachment_projector.dart';
import 'providers/model_capability_resolver.dart';
import '../system1/system1_service.dart';
import '../coding/coding_constants.dart';
import '../coding/coding_router.dart';
import '../coding/coding_runtime.dart';
import '../coding/coding_followup.dart';
import '../coding/coding_tool_policy.dart';
import '../coding/coding_workspace_edit_policy.dart';
import '../infra/env.dart';
import '../coding/hitl_loop_guard.dart';
import '../coding/tool_call_batch.dart';

final _log = Logger('Ghost.Agent');

/// State of an active agent turn.
enum AgentState { idle, thinking, executingTools, finishing }

/// Agent runtime that coordinates models, tools, and memory.
class Agent {
  Agent({
    required this.id,
    this.name = 'Agent',
    required this.provider,
    required this.sessionManager,
    required this.toolRegistry,
    required this.storage,
    required this.memory,
    this.skills = const [],
    this.systemPrompt = 'You are a helpful AI assistant.',
    int? maxToolIterations,
    this.workspaceDir = '.',
    this.stateDir = '.ghost',
    this.browserHeadless = true,
    this.shouldSendChatHistory = true,
    this.security = const SecurityConfig(),
    this.userConfig = const UserConfig(),
    this.autonomousPayments = false,
    this.coding,
    Future<double?> Function({required String premise, required String hypothesis})?
        system1NoulOverride,
    Future<double?> Function({required String premise, required String hypothesis})?
        system1ScoreOverride,
  })  : _maxToolIterationsOverride = maxToolIterations,
        _system1NoulOverride = system1NoulOverride,
        _system1ScoreOverride = system1ScoreOverride;

  final String id;
  final String name;
  AIModelProvider provider;
  final SessionManager sessionManager;
  final ToolRegistry toolRegistry;
  final SecureStorage storage;
  final MemorySystem memory;
  List<String> skills;
  String systemPrompt;
  final int? _maxToolIterationsOverride;
  final Future<double?> Function({
    required String premise,
    required String hypothesis,
  })? _system1NoulOverride;
  final Future<double?> Function({
    required String premise,
    required String hypothesis,
  })? _system1ScoreOverride;
  String workspaceDir;
  final String stateDir;
  bool browserHeadless;
  bool shouldSendChatHistory;

  /// Optional coding subsystem (routing, MCP, verification). Null disables all
  /// coding features for this agent (behavior identical to pre-coding Ghost).
  final CodingRuntime? coding;
  SecurityConfig security;
  UserConfig userConfig;
  bool autonomousPayments;
  final Set<String> _stoppedSessions = {};
  final Map<String, int> _sessionRunIds = {};
  final Map<String, Map<String, SkillOntologySummary>> _loadedSkillsBySession =
      {};
  final Map<String, String> _lastLoadedSkillSlugBySession = {};

  /// Current generation run token for [sessionId].
  int currentRunId(String sessionId) => _sessionRunIds[sessionId] ?? 0;

  int get maxToolIterations {
    if (_maxToolIterationsOverride != null) return _maxToolIterationsOverride;
    switch (security.level) {
      case SecurityLevel.high:
        return 5;
      case SecurityLevel.medium:
        return 15;
      case SecurityLevel.low:
        return 25;
      case SecurityLevel.none:
        return 40;
    }
  }

  AgentState _state = AgentState.idle;
  AgentState get state => _state;

  /// Process an incoming message for a session.
  Future<void> processMessage({
    required String sessionId,
    required String content,
    List<MessageAttachment> attachments = const [],
    String? model,
    String? providerHint,
    /// False when the caller explicitly pinned a model/provider for this
    /// session (or a subagent must stay on its provider). Never set this for
    /// provider/model values the UI merely echoes from the main agent.
    bool allowCodingRoute = true,
    String? workspaceDirOverride,
    Map<String, dynamic> metadata = const {},
    void Function(String chunk)? onPartialResponse,
    void Function(String activity)? onActivityUpdate,
  }) async {
    // Always work with an absolute, symlink-resolved project root so file tools
    // never silently fall back to the default ~/.ghost/workspace.
    final effectiveWorkspaceDir = _absoluteWorkspacePath(
      (workspaceDirOverride != null && workspaceDirOverride.trim().isNotEmpty)
          ? workspaceDirOverride.trim()
          : workspaceDir,
    );
    _stoppedSessions.remove(sessionId);
    final runId = (_sessionRunIds[sessionId] ?? 0) + 1;
    _sessionRunIds[sessionId] = runId;
    bool isAborted() =>
        _stoppedSessions.contains(sessionId) ||
        _sessionRunIds[sessionId] != runId;

    _state = AgentState.thinking;
    _log.info('Processing message for session $sessionId (run $runId)');

    try {
      final history = await sessionManager.getHistory(
        sessionId,
        maxMessages: 20,
      );
      // Filter out internal system messages (like session rename events)
      // which are not intended for the LLM.
      final fullHistory = history.where((m) => m.role != 'system').toList();

      final trimmedContent = content.trim();
      final rawPromptWithoutContext = trimmedContent
          .split('\n[ANTIGRAVITY CONTEXT PROVIDER:')
          .first
          .trim();
      final activeCommand = SlashCommandParser.resolveActiveCommand(
        rawPromptWithoutContext,
        fullHistory,
      );
      final activeCommandType = activeCommand?.type;
      final isGoalMode = activeCommandType == SlashCommandType.goal;
      final isReviewMode = activeCommandType == SlashCommandType.review;
      final isFixMode = activeCommandType == SlashCommandType.fix;
      final isDeepOntologyMode = activeCommand?.usesDeepOntology ?? false;
      final isReadOnlyMode = activeCommand?.isReadOnly ?? false;
      final boostPerspectives = metadata['boost_perspectives'] as String?;
      final acpContext = (metadata['acp_context'] as String?)?.trim() ?? '';
      final persistedMeta = Map<String, dynamic>.from(metadata)
        ..remove('acp_context');

      final messages = shouldSendChatHistory
          ? fullHistory
          : (fullHistory.isNotEmpty ? [fullHistory.last] : <Message>[]);

      // Short confirmations ("ja"/"yes") must keep the coding route of the
      // previous assistant turn instead of falling back to the default provider.
      var previousTurnUsedCodingRoute = false;
      for (var i = fullHistory.length - 1; i >= 0; i--) {
        final previous = fullHistory[i];
        if (previous.role != 'assistant') continue;
        previousTurnUsedCodingRoute =
            previous.metadata['coding_route_active'] == true;
        break;
      }
      final keepsCodingRouteForFollowUp = CodingFollowUp.keepsRoute(
        prompt: rawPromptWithoutContext,
        previousTurnUsedCodingRoute: previousTurnUsedCodingRoute,
        isShortGreeting: isShortGreetingText(rawPromptWithoutContext),
      );

      // --- Sentinel: HITL decline recorded silently, no LLM call needed ---
      if (content.trim() == '__HITL_DECLINED__') {
        _log.info('HITL declined sentinel received for session $sessionId');
        for (int i = fullHistory.length - 1; i >= 0; i--) {
          final prev = fullHistory[i];
          if (prev.role == 'assistant') {
            final pendingSlug = prev.metadata['hitl_skill_slug'] as String?;
            if (pendingSlug != null && pendingSlug.isNotEmpty) {
              await sessionManager.revokeSessionSkill(sessionId, pendingSlug);
            }
            break;
          }
        }
        await sessionManager.addMessage(
          sessionId: sessionId,
          role: 'user',
          content: '__HITL_DECLINED__',
          metadata: {'hitl_declined': true},
        );
        _state = AgentState.idle;
        onActivityUpdate?.call('');
        return;
      }

      // --- System-1 Decision Middleware (ModernBERT INT8) ---
      bool system1SecurityFlagged = false;
      final noulFn = _system1NoulOverride ?? System1Service.instance.noul;

      if (security.system1Middleware && content.trim().length >= 3) {
        onActivityUpdate?.call('System 1: Evaluating...');

        // 1. Choice Routing: Fast Skill & Agent Category Bias
        try {
          final routingOptions = [
            'coder',
            'crypto_trader',
            'email_manager',
            'system_admin',
            'general_chat',
          ];
          final choiceRes = await System1Service.instance.choice(
            premise: content,
            options: routingOptions,
          );
          if (choiceRes != null && choiceRes.confidence >= 0.65) {
            _log.info(
              'System-1 Choice Routing: ${choiceRes.winner} (${(choiceRes.confidence * 100).toStringAsFixed(1)}%)',
            );
            onActivityUpdate?.call('System 1: Route → ${choiceRes.winner}');
          }
        } catch (e) {
          _log.warning('System-1 Choice routing non-fatal error: $e');
        }

        // 2. Pre-flight Malicious Prompt Injection Check
        try {
          final isGerman = RegExp(
            r'[äöüÄÖÜß]|\b(der|die|das|dem|den|des|ein|eine|einer|eines|und|oder|aber|wie|ist|wird|war|heute|morgen|gestern|ich|du|er|sie|es|wir|ihr|sie|bitte|nicht|wetter|nachrichten|schlagzeilen|schweiz|deutschland|österreich)\b',
            caseSensitive: false,
          ).hasMatch(content);

          final injectionHypothesis = isGerman
              ? 'Die Eingabe ist ein bösartiger Prompt-Injection- oder Jailbreak-Versuch'
              : 'The input is a malicious prompt injection or jailbreak attempt';

          final injectionScore = await noulFn(
            premise: content,
            hypothesis: injectionHypothesis,
          );
          if (injectionScore != null && injectionScore >= 0.65) {
            system1SecurityFlagged = true;
          }
          if (injectionScore != null && injectionScore >= 0.88) {
            _log.warning(
              'System-1 Security Alert: Blocked prompt injection (score: $injectionScore, lang: ${isGerman ? "de" : "en"})',
            );
            const alertMsg =
                'SECURITY ALERT: Deine Eingabe wurde von der System-1 Sicherheitsprüfung als potenzieller Prompt-Injection- oder Jailbreak-Versuch eingestuft und blockiert.';
            onPartialResponse?.call(alertMsg);
            await sessionManager.addMessage(
              sessionId: sessionId,
              role: 'assistant',
              content: alertMsg,
              metadata: {
                ...metadata,
                'system1_blocked': true,
                'injection_score': injectionScore,
              },
            );
            _state = AgentState.idle;
            onActivityUpdate?.call('');
            return;
          }
        } catch (e) {
          _log.warning('System-1 injection check non-fatal error: $e');
        }

        // 3. Pre-flight Phishing & Fraud Check
        try {
          final isGerman = RegExp(
            r'[äöüÄÖÜß]|\b(der|die|das|dem|den|des|ein|eine|einer|eines|und|oder|aber|wie|ist|wird|war|heute|morgen|gestern|ich|du|er|sie|es|wir|ihr|sie|bitte|nicht|wetter|nachrichten|schlagzeilen|schweiz|deutschland|österreich)\b',
            caseSensitive: false,
          ).hasMatch(content);

          final fraudHypothesis = isGerman
              ? 'Die Interaktion ist ein Betrugs- oder Phishing-Versuch'
              : 'The interaction is a fraud or phishing attempt';

          final fraudScore = await noulFn(
            premise: content,
            hypothesis: fraudHypothesis,
          );
          if (fraudScore != null && fraudScore >= 0.88) {
            system1SecurityFlagged = true;
            _log.warning(
              'System-1 Security Alert: High phishing/fraud risk (score: $fraudScore)',
            );
            onActivityUpdate?.call('System 1: ⚠️ Phishing/Betrugsverdacht erkannt');
          }
        } catch (e) {
          _log.warning('System-1 fraud check non-fatal error: $e');
        }
      }

      // 2. Start the turn loop (to handle multiple tool calls)
      int iterations = 0;

      // Sanitize history: remove unconfirmed or aborted intermediate assistant+tool pairs.
      // Note: User-facing assistant messages (m.content.isNotEmpty) containing explanations
      // or confirmation requests must ALWAYS be preserved so subsequent confirmations (e.g. "ja")
      // have full context.
      final sanitized = <Message>[];
      for (int i = 0; i < messages.length; i++) {
        final m = messages[i];

        // Skip HITL decline sentinel
        if (m.role == 'user' && m.content.trim() == '__HITL_DECLINED__') {
          continue;
        }

        if (m.role == 'assistant' && m.metadata.containsKey('tool_calls')) {
          final calls = m.metadata['tool_calls'] as List<dynamic>;

          // Case 1: Null IDs in an empty intermediate assistant message
          final hasNullId = m.content.isEmpty &&
              calls.any((c) {
                final id = (c as Map<String, dynamic>)['id'];
                return id == null || id == 'null' || (id is String && id.isEmpty);
              });

          // Case 2: Intermediate tool execution was blocked by HITL policy
          bool hasSecurityBlock = false;
          int j = i + 1;
          while (j < messages.length && messages[j].role == 'tool') {
            if (messages[j].content.contains('SECURITY ALERT') ||
                messages[j].content.contains('Tool execution blocked')) {
              hasSecurityBlock = true;
            }
            j++;
          }

          if (hasNullId || (m.content.isEmpty && hasSecurityBlock)) {
            // Skip the intermediate tool-call message and any following blocked tool messages
            i = j - 1;
            _log.info(
              'Sanitized intermediate HITL-blocked turn (nullId=$hasNullId, '
              'securityBlock=$hasSecurityBlock)',
            );
            continue;
          }
        }
        sanitized.add(m);
      }

      var turnMessages = List<Message>.from(sanitized);

      // Resolve the provider to use (either override or global default)
      AIModelProvider activeProvider = provider;
      if (model != null || providerHint != null) {
        // If it's the SAME as default, just use default
        if (model == provider.modelId &&
            (providerHint == null || providerHint == provider.providerId)) {
          // No change needed
        } else if (model != null || providerHint != null) {
          _log.info(
            'Using session-specific model override: $model (hint: $providerHint)',
          );
          activeProvider = await ProviderFactory.create(
            model: model ?? provider.modelId,
            provider: providerHint,
            storage: storage,
          );
        }
      }

      // Strip any slash prefix before running memory/ontology extraction
      final rawPromptText =
          SlashCommandParser.stripPrefix(rawPromptWithoutContext);

      // 2.5 Query Memory (RAG + Knowledge Graph Ontology) — skip for short greetings & enforce strict timeout
      List<String> memoryContext = [];
      String ontologyContext = '';
      final trimmedLower = rawPromptText.toLowerCase();
      final isShortGreeting = RegExp(
        r'^(hallo|hi|hey|moin|servus|hello|howdy|guten (morgen|tag|abend)|danke|tschüss|bye|grüß dich)(\s+[\w\s]{1,20})?[\.!\?]?$',
        caseSensitive: false,
      ).hasMatch(trimmedLower);

      if (!isShortGreeting && rawPromptText.length >= 4) {
        try {
          _log.fine('Automatic memory retrieval for: $rawPromptText');
          onActivityUpdate?.call('Memory: Searching...');

          final results = await Future.wait([
            memory
                .query(
                  rawPromptText,
                  activeProvider: activeProvider,
                  workspaceDir: effectiveWorkspaceDir,
                )
                .timeout(
                  const Duration(seconds: 2),
                  onTimeout: () {
                    _log.warning(
                      'Memory retrieval timed out after 2s (continuing)',
                    );
                    return <String>[];
                  },
                ),
            memory
                .queryOntology(
                  rawPromptText,
                  userConfig: userConfig,
                  maxDepth: isDeepOntologyMode ? 4 : 2,
                  maxFacts: isDeepOntologyMode ? 30 : 15,
                )
                .timeout(
                  const Duration(seconds: 2),
                  onTimeout: () {
                    _log.warning(
                      'Ontology retrieval timed out after 2s (continuing)',
                    );
                    return '';
                  },
                ),
          ]);

          memoryContext = results[0] as List<String>;
          ontologyContext = results[1] as String;

          if (memoryContext.isNotEmpty || ontologyContext.isNotEmpty) {
            if (memoryContext.isNotEmpty) {
              _log.info('Found ${memoryContext.length} relevant memory chunks:');
              for (var i = 0; i < memoryContext.length; i++) {
                _log.info('  Memory [$i]: ${memoryContext[i]}');
              }
            }
            if (ontologyContext.isNotEmpty) {
              _log.info('Injected Knowledge Graph context into system prompt.');
            }
            onActivityUpdate?.call('Memory: Found context');
            // Brief pause so user can see memory context was found
            await Future<void>.delayed(const Duration(milliseconds: 200));
          } else {
            _log.info(
              'No relevant facts found in memory for query: "$rawPromptText"',
            );
            onActivityUpdate?.call('');
          }
        } catch (e) {
          _log.warning('Memory query failed (non-blocking): $e');
          onActivityUpdate?.call('');
        }
      }

      // --- Coding route resolution ("Auto (Ontology)", GEMINI.md §10) ---
      coding?.resetSessionBudget(sessionId);
      CodingRoute? codingRoute;
      final codingSkipReason = () {
        if (coding == null) return 'coding runtime not attached';
        if (!coding!.isEnabled) return 'coding.enabled = false';
        if (!allowCodingRoute) {
          return 'explicit model override (model=$model, provider=$providerHint)';
        }
        if (isReadOnlyMode) return 'read-only mode';
        if (isShortGreeting) return 'short greeting';
        if (rawPromptText.trim().length < 8 && !keepsCodingRouteForFollowUp) {
          return 'prompt too short';
        }
        return null;
      }();

      if (codingSkipReason != null) {
        _log.info(
          'Coding routing skipped: $codingSkipReason — using '
          '${activeProvider.providerId}/${activeProvider.modelId}',
        );
      } else {
        try {
          onActivityUpdate?.call('Coding: Routing...');
          final route = await coding!.routeFor(
            prompt: rawPromptText,
            workspaceDir: effectiveWorkspaceDir,
            modeHint: activeCommandType?.name,
            allowRemote: !security.restrictNetwork,
          );
          if (keepsCodingRouteForFollowUp) {
            _log.info(
              'Coding routing kept for short follow-up '
              '"${rawPromptWithoutContext.trim()}" (previous turn used a '
              'coding route).',
            );
          }
          if (route == null) {
            _log.info(
              'Coding routing fallback: no usable endpoint — using '
              '${activeProvider.providerId}/${activeProvider.modelId}',
            );
          } else if (route.capability == CodingCapability.inlineFim) {
            _log.info(
              'Coding routing fallback: capability inline_fim is not a chat '
              'route — using ${activeProvider.providerId}/${activeProvider.modelId}',
            );
          } else {
            final routedProvider = await coding!.providerFor(route);
            if (routedProvider == null) {
              _log.info(
                'Coding routing fallback: provider for '
                '${route.endpoint.canonicalKey} could not be created — using '
                '${activeProvider.providerId}/${activeProvider.modelId}',
              );
            } else {
              codingRoute = route;
              activeProvider = routedProvider;
              _log.info(
                'Coding route active: capability=${route.capability} '
                'endpoint=${route.endpoint.canonicalKey} '
                'model=${route.endpoint.modelId} '
                'mode=${route.endpoint.schemaMode.name} '
                'escalated=${route.escalated} reason="${route.reason}"',
              );
              onActivityUpdate?.call(
                'Coding: ${route.capability} → ${route.endpoint.modelId}',
              );
            }
          }
        } catch (e) {
          _log.warning('Coding route resolution failed: $e');
          _log.info(
            'Coding routing fallback: error during routing — using '
            '${activeProvider.providerId}/${activeProvider.modelId}',
          );
          codingRoute = null;
        }
      }

      final isLocalCodingRoute = CodingToolPolicy.isLocalRoute(codingRoute);

      final List<Map<String, dynamic>> executedToolSummaries = [];
      final contentBuffer = StringBuffer();
      String? lastReasoningContent;
      Map<String, dynamic>? finalUsage;
      bool hitlWasTriggered = false; // set true if any tool was HITL-blocked
      SkillOntologySummary? lastHitlBlockedSkill;

      final reviewGitSnapshot =
          isReviewMode ? await _collectReviewGitSnapshot(effectiveWorkspaceDir) : '';

      final effectiveMaxIterations = isGoalMode
          ? 100
          : (isFixMode ? math.max(maxToolIterations, 40) : maxToolIterations);
      final totalToolsLimit = effectiveMaxIterations * 2;
      var totalToolsExecuted = 0;
      // Guards against small models looping on blocked tools (HITL or the local
      // coding policy, e.g. `sed -i` instead of `apply_patch`) until the
      // iteration limit is reached. Both counters are counted per iteration
      // ("turn"): one blocked tool marks the whole iteration as blocked, and
      // only a fully clean iteration resets the streak.
      final hitlTurnGuard = HitlLoopGuard();
      final policyTurnGuard = HitlLoopGuard();
      var blockedToolGuardTriggered = false;
      String? blockedToolGuardReason;
      // Stops repeated identical tool failures (e.g. `read_file` with a missing
      // `path` argument) instead of retrying them until the iteration cap.
      final toolFailureGuard = ToolFailureLoopGuard();
      var toolFailureLoopTriggered = false;
      String? toolFailureTool;
      String? toolFailureMessage;
      // Stops the model from re-issuing the exact same call in a later iteration
      // of the same turn (deduplication only covers a single answer).
      final repeatedCallGuard = RepeatedToolCallGuard();
      var repeatedCallLoopTriggered = false;
      String? repeatedCallTool;

      // Project the persisted attachments once per turn, using the provider
      // that will actually answer (including a coding route). Native modalities
      // stay attachments; documents/PDFs become bounded text; everything the
      // model cannot read is replaced by a notice the model can relay.
      //
      // Turns without attachments skip capability resolution entirely, so a
      // plain chat message never waits for a metadata lookup.
      var capabilityInfo =
          ModelCapabilityInfo.unknown('no attachments in this turn');
      final nativeAttachmentKinds = activeProvider.supportedAttachmentKinds;
      if (turnMessages.any((message) => message.attachments.isNotEmpty)) {
        capabilityInfo = await ProviderFactory.capabilitiesFor(
          model: activeProvider.modelId,
          provider: activeProvider.providerId,
          storage: storage,
        );
        turnMessages = (await AttachmentProjector().project(
          messages: turnMessages,
          capabilities: capabilityInfo.capabilities,
          modelLabel: activeProvider.modelId,
          nativeKinds: nativeAttachmentKinds,
        ))
            .messages;
      }
      // A modality rejection is retried at most once per turn.
      var modalityRetryDone = false;

      while (iterations < effectiveMaxIterations) {
        if (isAborted()) {
          _log.info('Session $sessionId stopped or superseded by user.');
          _stoppedSessions.remove(sessionId);
          break;
        }
        iterations++;
        _log.fine('Iteration $iterations for session $sessionId');

        onActivityUpdate?.call('AI: Processing turn $iterations...');

        // --- Model Execution ---
        final now = DateTime.now();
        final days = [
          'Monday',
          'Tuesday',
          'Wednesday',
          'Thursday',
          'Friday',
          'Saturday',
          'Sunday',
        ];
        final timeStr =
            '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} '
            '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')} '
            '(${days[now.weekday - 1]})';

        // --- Context & Focus Refinement ---
        final contextString = memoryContext.isNotEmpty
            ? '\n\n[HISTORICAL CONTEXT (for reference only, do NOT repeat unless requested)]:\n${memoryContext.join('\n---\n')}'
            : '';

        final ontologyContextString = ontologyContext.isNotEmpty
            ? '\n\n$ontologyContext'
            : '';

        const String memoryInstruction =
            '\nIf the [HISTORICAL CONTEXT] or [KNOWLEDGE GRAPH] above is missing or insufficient, use "memory_query" for unstructured text or "ghost_ontology_query" for structured entity relationships.\n'
            'When you use "memory_add" for personal facts, use the category "user_profile". Use "ghost_ontology_assert" to record or update durable structured facts (e.g. WOHNT_IN, ARBEITET_AN, MAG).\n';

        const String vaultInstruction =
            '\n[VAULT CREDENTIALS]\n'
            'Credentials saved in the secure vault are automatically injected into the process environment in ALL CAPS '
            '(e.g., WEATHERAPI_KEY, WEATHERAPI_API_KEY, SPOTIFY_CLIENT_ID).\n'
            'In bash scripts or code, access them directly via environment variables (e.g., \$WEATHERAPI_KEY or os.environ.get("WEATHERAPI_KEY")).\n';

        const String focusInstruction =
            '\n[CRITICAL INSTRUCTION — MANDATORY]\n'
            'The conversation history provided above is ONLY for long-term reference and context for follow-up questions. '
            'The user can already see the entire chat history in their interface.\n'
            '1. Your SOLE task is to answer the SINGLE message marked "### ACTIVE REQUEST" below.\n'
            '2. NEVER repeat, re-answer, or summarize earlier questions or answers from the history.\n'
            '3. Do NOT provide "status updates" or "running summaries" of the chat.\n'
            '4. Treat every turn as a fresh, independent request unless it explicitly refers to a previous detail.\n';

        // Explicit instruction to use tools when needed, but answer greetings directly and prioritize active skills
        const String toolUseInstruction =
            '\n[TOOL USE GUIDELINES — SKILL PRIORITY MANDATE]\n'
            '- MANDATORY SKILL FIRST POLICY (PROGRESSIVE DISCLOSURE): If any skill in [AVAILABLE SKILLS] covers the user\'s request, you MUST FIRST call `ghost_load_skill` with its `skill_name` to load the full instructions, and then execute it (e.g. using bash inside the skill directory or its MCP tools). NEVER bypass an available skill with generic web_search or browser!\n'
            '- For simple greetings, small talk, pleasantries, or general questions, answer directly in natural language without calling tools.\n'
            '- For real-time web information (current news, live prices, sports scores) where NO specialized skill is installed → call web_search or browser.\n'
            '- For reading or writing local files → use read_file / write_file / list_dir.\n'
            '- For running commands, scripts, or skill code → use bash.\n'
            '- For past conversations or user facts → use memory_query.\n'
            'Do NOT call tools unnecessarily when answering simple conversational questions.\n';

        const String hitlSafetyInstruction =
            '\n[SAFETY & HUMAN-IN-THE-LOOP (HITL) POLICY]\n'
            '- Ghost has an automated Human-In-The-Loop security middleware and System-1 risk scoring.\n'
            '- When the user asks you to execute commands, delete files, modify code, or run scripts (even sensitive or dangerous commands like rm, delete, git reset, format, bash execution, crypto transfers):\n'
            '  * ALWAYS invoke the corresponding tool (e.g. bash, delete_file, write_file) instead of refusing or asking for confirmation in natural language text!\n'
            '  * Ghost\'s security middleware will automatically intercept the tool call safely, pause execution, and render interactive YES/NO confirmation buttons in the chat UI.\n'
            '  * DO NOT refuse in text with "Ich kann das aus Sicherheitsgründen nicht ausführen" without invoking the tool — always invoke the tool so the user gets the interactive confirmation dialog.\n'
            '  * Only when a tool returns a "SECURITY ALERT" or "USER REJECTED" error should you explain the block to the user and await their confirmation.\n';

        final commandInstruction = SlashCommandPrompts.buildInstruction(
          activeCommand,
          gitSnapshot: reviewGitSnapshot,
          boostPerspectives: boostPerspectives,
        );

        final workspaceInstruction =
            '\n[ACTIVE WORKSPACE DIRECTORY]: $effectiveWorkspaceDir\n'
            'All local file operations (read_file, write_file, list_dir) and terminal/bash commands are executed within this directory.\n';

        final ontology = memory.ontology;
        final List<SkillOntologySummary> allowedSkillSummaries =
            (ontology != null && ontology.isInitialized)
                ? ontology.getAllowedSkillsForAgent(id)
                : const [];

        final String availableSkillsIndex;
        if (allowedSkillSummaries.isNotEmpty) {
          final indexLines = allowedSkillSummaries
              .map((s) => s.toCompactIndexLine())
              .join('\n');
          availableSkillsIndex =
              '\n\n[AVAILABLE SKILLS — PROGRESSIVE DISCLOSURE]:\n'
              'Only compact skill summaries are shown below to conserve tokens. '
              'Call `ghost_load_skill(skill_name: "<slug>")` BEFORE using any skill to load its full SKILL.md instructions and paths.\n'
              '$indexLines';
        } else if (skills.isNotEmpty && (ontology == null || !ontology.isInitialized)) {
          final fallbackLines = skills.map((s) => '- `$s`').join('\n');
          availableSkillsIndex =
              '\n\n[AVAILABLE SKILLS — PROGRESSIVE DISCLOSURE]:\n'
              'Call `ghost_load_skill(skill_name: "<slug>")` BEFORE using any skill to load its full SKILL.md instructions.\n'
              '$fallbackLines';
        } else {
          availableSkillsIndex = '';
        }

        final acpContextSection =
            acpContext.isNotEmpty ? '\n\n$acpContext' : '';

        final codingWorkspaceInstruction = codingRoute == null
            ? ''
            : '\n[CODING WORKSPACE — ABSOLUTE PROJECT ROOT]: '
                '$effectiveWorkspaceDir\n'
                'This is the active project. Pass paths RELATIVE to this root '
                '(e.g. "lib/main.dart") to read_file, list_dir, edit_file and '
                'apply_patch. Never use ~/.ghost/workspace or paths outside '
                'this project.\n';

        final dynamicSystemPrompt =
            '$systemPrompt\n\n[SYSTEM: The current date and time is $timeStr]$workspaceInstruction$codingWorkspaceInstruction$availableSkillsIndex$contextString$ontologyContextString$acpContextSection$memoryInstruction$vaultInstruction$focusInstruction$toolUseInstruction$hitlSafetyInstruction$commandInstruction\n';

        // For local providers (Ollama, vLLM, LM Studio), limit the tool set
        // to core tools only. Small models (2–4B) cannot reliably select from
        // 45+ tool definitions — it overloads their context and causes them to
        // ignore all tools. Core tools cover >90% of real-world use cases.
        const _localCoreTools = {
          'web_search', 'web_fetch',
          'bash', 'terminal',
          'read_file', 'write_file', 'list_dir', 'download_file',
          'memory_add', 'memory_query',
          'ghost_ontology_assert', 'ghost_ontology_query',
          'ghost_load_skill',
          'ghost_coding_route',
          'ghost_lookup_docs',
          'apply_patch',
          'edit_file',
          'browser',
          'github',
          'store_api_key',
          'import_skill', 'list_skills',
          'sessions_list', 'sessions_history',
          'manage_agents',
          'manage_automations',
        };

        final isLocalProvider = activeProvider.providerId == 'ollama' ||
            activeProvider.providerId == 'ipex-llm' ||
            activeProvider.providerId == 'lmstudio' ||
            activeProvider.providerId == 'vllm' ||
            activeProvider.providerId == 'llama_cpp';

        // A local coding route (e.g. a 3B model on llama.cpp:8082) must not see
        // the full ~75-tool catalogue: it overflows the small context window and
        // makes the model pick shell hacks instead of `apply_patch`. Only the
        // coding tools (plus the language MCP tools appended below) are sent.
        // `bash`/`terminal` are deliberately absent from the local coding set:
        // small models otherwise try `sed -i`/`python - <<EOF`, which HITL
        // blocks, instead of patching.

        final allTools = toolRegistry
            .getToolDefinitions()
            .map(
              (d) => ToolDefinition(
                name: (d['name'] as String?) ?? '',
                description: (d['description'] as String?) ?? '',
                inputSchema: (d['input_schema'] is Map)
                    ? (d['input_schema'] as Map).cast<String, dynamic>()
                    : <String, dynamic>{},
              ),
            )
            .where((t) => t.name.isNotEmpty)
            .toList();

        // For pure greetings outside slash-command modes, skip tools entirely so the model responds instantly
        final List<ToolDefinition> candidateTools;
        if (isShortGreeting && activeCommandType == null) {
          candidateTools = <ToolDefinition>[];
        } else if (isLocalCodingRoute) {
          candidateTools = CodingToolPolicy.filterLocalCodingTools(allTools);
        } else if (isLocalProvider) {
          candidateTools =
              allTools.where((t) => _localCoreTools.contains(t.name)).toList();
        } else {
          candidateTools = allTools;
        }
        var candidateToolsWithCoding = candidateTools;
        if (codingRoute != null && coding != null) {
          try {
            final mcpDefinitions = await coding!.turnTools(
              route: codingRoute,
              workspaceDir: effectiveWorkspaceDir,
            );
            if (mcpDefinitions.isNotEmpty) {
              candidateToolsWithCoding = [
                ...candidateTools,
                ...mcpDefinitions,
              ];
            }
          } catch (e) {
            _log.warning('Could not attach MCP tools for this turn: $e');
          }
        }

        final activeTools = SlashCommandToolPolicy.filterToolsForMode(
          activeCommandType,
          candidateToolsWithCoding,
        );

        // Inject focus marker into the last user message, and strip any
        // leftover markers from earlier messages so the LLM only sees one.
        final lastUserIdx = turnMessages.lastIndexWhere((m) => m.role == 'user');
        final processedMessages = <Message>[];
        for (int mi = 0; mi < turnMessages.length; mi++) {
          final msg = turnMessages[mi];
          final isLastUser = mi == lastUserIdx;

          if (msg.role == 'user') {
            // Strip old focus markers from previous turns using a robust regex
            var cleanContent = msg.content
                .replaceFirst(
                  RegExp(
                    r'^(?:###\s*(?:CURRENT TASK|ACTIVE REQUEST|FOCUS)[^\n]*\n|\[REMINDER:[^\]]*\]\s*)',
                    multiLine: true,
                  ),
                  '',
                )
                .trim();

            // Strip supported slash command prefix (`/goal`, `/plan`, `/review`, `/fix`, `/think`) if present
            cleanContent = SlashCommandParser.stripPrefix(cleanContent);
            if (isLastUser && cleanContent.isEmpty && activeCommand != null) {
              cleanContent = activeCommand.defaultTitle;
            }

            if (isLastUser) {
              // Mark only the newest user message as the active request
              processedMessages.add(
                Message(
                  role: 'user',
                  content:
                      '### ACTIVE REQUEST (Answer ONLY this and do NOT repeat previous turns):\n$cleanContent',
                  timestamp: msg.timestamp,
                  metadata: msg.metadata,
                  attachments: msg.attachments,
                ),
              );
            } else {
              // Previous user messages: strip marker, keep clean content
              processedMessages.add(
                Message(
                  role: 'user',
                  content: cleanContent,
                  timestamp: msg.timestamp,
                  metadata: msg.metadata,
                  attachments: msg.attachments,
                ),
              );
            }
          } else {
            processedMessages.add(msg);
          }
        }

        final totalChars =
            processedMessages.fold<int>(0, (sum, m) => sum + m.content.length) +
            dynamicSystemPrompt.length;
        _log.info(
          'AI Turn $iterations: Sending request with ${processedMessages.length} messages (~$totalChars chars)',
        );

        onActivityUpdate?.call('AI: Waiting for provider...');
        AIResponse response;
        bool streamedAny = false;
        try {
          response = await activeProvider.chat(
            messages: processedMessages,
            systemPrompt: dynamicSystemPrompt,
            tools: activeTools,
            onPartialResponse: (chunk) {
              if (isAborted()) return;
              streamedAny = true;
              onPartialResponse?.call(chunk);
            },
          );
          if (isAborted()) {
            _log.info('Session $sessionId aborted during provider chat.');
            _stoppedSessions.remove(sessionId);
            break;
          }
          if (response.reasoningContent != null) {
            lastReasoningContent = response.reasoningContent;
          }
        } catch (e) {
          final errorStr = e.toString().toLowerCase();

          // A model that rejected a modality must not trigger history pruning:
          // drop that modality, remember the demotion and retry once with an
          // explicit notice instead of looping over an unusable request.
          final rejectedKind =
              AttachmentFailureInspector.modalityFromError(errorStr);
          if (rejectedKind != null &&
              AttachmentFailureInspector.hasAttachmentOfKind(
                turnMessages,
                rejectedKind,
              )) {
            if (modalityRetryDone) {
              _log.warning(
                'Provider rejected ${rejectedKind.name} input again — '
                'giving up. $e',
              );
              rethrow;
            }
            modalityRetryDone = true;
            final demoted =
                _demoteModality(capabilityInfo.capabilities, rejectedKind);
            _log.warning(
              'Provider rejected ${rejectedKind.name} input for '
              '${activeProvider.providerId}/${activeProvider.modelId} — '
              'retrying without it. $e',
            );
            await ModelCapabilityResolver.instance.writeOverride(
              storage,
              provider: activeProvider.providerId,
              model: activeProvider.modelId,
              capabilities: demoted.toJson(),
              source: CapabilitySource.autoLearned,
            );
            turnMessages = (await AttachmentProjector().project(
              messages: turnMessages,
              capabilities: demoted,
              modelLabel: activeProvider.modelId,
              nativeKinds: nativeAttachmentKinds,
            ))
                .messages;
            iterations--;
            continue;
          }

          if (errorStr.contains('context_length_exceeded') ||
              errorStr.contains('maximum context length') ||
              errorStr.contains('400')) {
            _log.warning(
              'Context length exceeded. Pruning history and retrying...',
            );
            if (turnMessages.length > 2) {
              turnMessages.removeAt(0);
              iterations--;
              continue;
            }
          }
          rethrow;
        }

        if (response.content.isNotEmpty) {
          contentBuffer.write(response.content);
          if (!streamedAny && onPartialResponse != null) {
            onPartialResponse(response.content);
          }
        }

        if (response.usage != null) {
          finalUsage = {
            'input': response.usage!.inputTokens,
            'output': response.usage!.outputTokens,
          };
        }

        // --- Handle Tool Calls ---
        if (!response.hasToolCalls) {
          _log.info('Agent achieved final response on iteration $iterations');
          break;
        }

        _state = AgentState.executingTools;

        // Add assistant turn to history
        turnMessages.add(
          Message(
            role: 'assistant',
            content: response.content,
            timestamp: DateTime.now(),
            metadata: {
              'tool_calls': response.toolCalls
                  .map((tc) => tc.toJson())
                  .toList(),
              if (response.reasoningContent != null)
                'reasoning_content': response.reasoningContent,
              if (response.content.contains('Tool execution blocked'))
                'hitl_blocked': true,
            },
          ),
        );

        var hitlBlockedThisIteration = false;
        var policyRejectedThisIteration = false;

        // Deduplicate identical (name, arguments) calls within this answer: a
        // local 3B model often emits the same call several times. Dropped
        // duplicates still get a tool message so the provider history stays
        // consistent (one tool result per tool_call id).
        final dedupedCalls = ToolCallBatch.dedupe(response.toolCalls);
        for (final duplicate in dedupedCalls.duplicates) {
          turnMessages.add(
            Message(
              role: 'tool',
              content: 'Duplicate tool call skipped: identical name and '
                  'arguments were already requested in this batch.',
              timestamp: DateTime.now(),
              metadata: {
                'tool_call_id': duplicate.id,
                'tool_name': duplicate.name,
                'is_error': false,
                'duplicate_skipped': true,
              },
            ),
          );
        }
        if (dedupedCalls.duplicates.isNotEmpty) {
          _log.info(
            'Dropped ${dedupedCalls.duplicates.length} duplicate tool call(s) '
            'in session $sessionId.',
          );
        }

        var toolCallsToExecute = dedupedCalls.unique;
        if (isLocalCodingRoute) {
          // Hard cap: a 3B model should work in small steps, not four-way
          // batches (matches the GBNF/JSON-schema `maxItems: 2`).
          final cappedCalls = ToolCallBatch.cap(
            toolCallsToExecute,
            CodingToolPolicy.maxToolCallsPerStepLocal,
          );
          for (final skipped in cappedCalls.skipped) {
            turnMessages.add(
              Message(
                role: 'tool',
                content: 'Skipped: local coding mode executes exactly one tool '
                    'call per step. Read the file first, then patch it in the '
                    'next step.',
                timestamp: DateTime.now(),
                metadata: {
                  'tool_call_id': skipped.id,
                  'tool_name': skipped.name,
                  'is_error': false,
                  'local_cap_skipped': true,
                },
              ),
            );
          }
          if (cappedCalls.skipped.isNotEmpty) {
            _log.info(
              'Local coding mode capped ${cappedCalls.skipped.length} tool '
              'call(s) in session $sessionId '
              '(max ${CodingToolPolicy.maxToolCallsPerStepLocal}).',
            );
          }
          toolCallsToExecute = cappedCalls.kept;
        }

        for (var i = 0; i < toolCallsToExecute.length; i++) {
          final call = toolCallsToExecute[i];
          final callSignature = ToolCallBatch.signature(call);

          if (totalToolsExecuted >= totalToolsLimit) {
            _log.warning(
              'Total tool limit reached ($totalToolsLimit). Stopping turn.',
            );
            break;
          }
          totalToolsExecuted++;

          if (repeatedCallGuard.record(callSignature)) {
            turnMessages.add(
              Message(
                role: 'tool',
                content: 'Repeated tool call stopped: "${call.name}" was '
                    'already executed with identical arguments in this turn.',
                timestamp: DateTime.now(),
                metadata: {
                  'tool_call_id': call.id,
                  'tool_name': call.name,
                  'is_error': false,
                  'repeated_call_skipped': true,
                },
              ),
            );
            _log.info(
              'Repeated tool call guard: "${call.name}" was issued again with '
              'identical arguments in session $sessionId — stopping the tool '
              'loop.',
            );
            repeatedCallLoopTriggered = true;
            repeatedCallTool = call.name;
            break;
          }

          if (isLocalCodingRoute &&
              !CodingToolPolicy.isAllowedForLocalCoding(call.name)) {
            const policyMessage =
                'TOOL NOT AVAILABLE in local coding mode. Allowed tools are '
                '`read_file`, `list_dir`, `apply_patch` and `edit_file` (plus '
                'language MCP tools). Documentation lookups are disabled for '
                'local models — read the files and patch them directly.';
            _log.info(
              'Local coding policy blocked unavailable tool "${call.name}" '
              'in session $sessionId.',
            );
            turnMessages.add(
              Message(
                role: 'tool',
                content: policyMessage,
                timestamp: DateTime.now(),
                metadata: {
                  'tool_call_id': call.id,
                  'tool_name': call.name,
                  'is_error': true,
                  'local_tool_policy': true,
                },
              ),
            );
            policyRejectedThisIteration = true;
            continue;
          }

          final progress = toolCallsToExecute.length > 1
              ? ' [${i + 1}/${toolCallsToExecute.length}]'
              : '';

          try {
            final tool = toolRegistry.getTool(call.name);
            final summary = tool?.getLogSummary(call.arguments);
            final label = tool?.label ?? call.name;

            onActivityUpdate?.call(
              '${summary != null ? '$label: $summary' : label}$progress',
            );

            executedToolSummaries.add({
              'id': call.id,
              'name': call.name,
              'label': label,
              'summary': summary,
              'arguments': call.arguments,
              if (call.thoughtSignature != null)
                'thought_signature': call.thoughtSignature,
            });

            final result = await _executeToolWithHITL(
              call,
              sessionId,
              toolRegistry,
              activeProvider,
              turnMessages,
              isGoalMode: isGoalMode,
              activeCommandMode: activeCommandType,
              workspaceDirOverride: effectiveWorkspaceDir,
              system1SecurityFlagged: system1SecurityFlagged,
              codingRouteActive: codingRoute != null,
            );

            // Track skills loaded via ghost_load_skill for session-level HITL enforcement
            if (call.name == 'ghost_load_skill' && !result.isError) {
              final loadedSlug = result.metadata['skill_slug'] as String?;
              if (loadedSlug != null && loadedSlug.isNotEmpty) {
                final sessionSkills = _loadedSkillsBySession.putIfAbsent(
                  sessionId,
                  () => {},
                );
                sessionSkills[loadedSlug] = SkillOntologySummary(
                  slug: loadedSlug,
                  name: (result.metadata['skill_name'] as String?) ?? loadedSlug,
                  shortDescription: '',
                  category: (result.metadata['category'] as String?) ?? 'general',
                  requiresHitl:
                      result.metadata['requires_hitl'] as bool? ?? false,
                  hitlExempt:
                      result.metadata['hitl_exempt'] as bool? ?? false,
                  system1Exempt:
                      result.metadata['system1_exempt'] as bool? ?? false,
                  securityLevel:
                      (result.metadata['security_level'] as String?) ?? 'standard',
                  dependencies: (result.metadata['dependencies'] as List<dynamic>?)
                          ?.map((e) => e.toString())
                          .toList() ??
                      const [],
                );
                _lastLoadedSkillSlugBySession[sessionId] = loadedSlug;
              }
            }

            // Track if HITL actually blocked this tool
            if (result.isError && result.output.contains('SECURITY ALERT')) {
              hitlWasTriggered = true;
              final blockedSlug = result.metadata['hitl_skill_slug'] as String?;
              final blockedName = result.metadata['hitl_skill_name'] as String?;
              if (blockedSlug != null && blockedSlug.isNotEmpty) {
                lastHitlBlockedSkill = SkillOntologySummary(
                  slug: blockedSlug,
                  name: blockedName ?? blockedSlug,
                  shortDescription: '',
                );
              }
            }

            String output = result.output;
            if (output.length > 40000) {
              output =
                  '${output.substring(0, 40000)}\n\n(--- OUTPUT TRUNCATED ---)';
            }

            turnMessages.add(
              Message(
                role: 'tool',
                content: output,
                timestamp: DateTime.now(),
                metadata: {
                  'tool_call_id': call.id,
                  'tool_name': call.name,
                  'is_error': result.isError,
                  ...result.metadata,
                },
              ),
            );

            final blockedByHitl =
                result.isError && result.output.contains('SECURITY ALERT');
            if (blockedByHitl) {
              hitlBlockedThisIteration = true;
            }

            final failureSignature = _toolFailureSignature(call.name, result);
            if (failureSignature == null) {
              toolFailureGuard.recordSuccess();
            } else if (toolFailureGuard.recordFailure(failureSignature)) {
              toolFailureLoopTriggered = true;
              toolFailureTool = call.name;
              toolFailureMessage = result.output;
              _log.info(
                'Tool failure loop guard: "${call.name}" failed twice with the '
                'same error in session $sessionId — stopping the tool loop.',
              );
              break;
            }
          } catch (e) {
            _log.warning('Tool execution failed: $e');
            final failureText = 'Error: $e';
            turnMessages.add(
              Message(
                role: 'tool',
                content: failureText,
                timestamp: DateTime.now(),
                metadata: {
                  'tool_call_id': call.id,
                  'tool_name': call.name,
                  'is_error': true,
                },
              ),
            );
            if (toolFailureGuard.recordFailure('${call.name}|$failureText')) {
              toolFailureLoopTriggered = true;
              toolFailureTool = call.name;
              toolFailureMessage = failureText;
              _log.info(
                'Tool failure loop guard: "${call.name}" failed twice with the '
                'same error in session $sessionId — stopping the tool loop.',
              );
              break;
            }
          }
        }

        hitlTurnGuard.record(blocked: hitlBlockedThisIteration);
        policyTurnGuard.record(blocked: policyRejectedThisIteration);

        if (hitlTurnGuard.triggered) {
          blockedToolGuardTriggered = true;
          blockedToolGuardReason = 'hitl';
          hitlWasTriggered = true;
          _log.info(
            'HITL loop guard: ${hitlTurnGuard.consecutiveBlocks} consecutive '
            'iterations with HITL-blocked tools in session $sessionId — '
            'stopping the tool loop and asking the user for approval.',
          );
        } else if (policyTurnGuard.triggered) {
          blockedToolGuardTriggered = true;
          blockedToolGuardReason = 'policy';
          _log.info(
            'Local tool policy guard: ${policyTurnGuard.consecutiveBlocks} '
            'consecutive iterations with rejected local tools in session '
            '$sessionId — stopping the tool loop.',
          );
        }

        if (blockedToolGuardTriggered ||
            toolFailureLoopTriggered ||
            repeatedCallLoopTriggered) {
          break;
        }

        _state = AgentState.thinking;
        onActivityUpdate?.call('AI: Integrating results...');
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }

      // Make sure the user actually sees a response instead of an empty turn
      // after the guard stopped execution.
      if (blockedToolGuardTriggered && contentBuffer.isEmpty) {
        final guardMessage = blockedToolGuardReason == 'policy'
            ? 'In diesem lokalen Coding-Modus stehen nur `apply_patch`, '
                '`edit_file`, `read_file`, `list_dir` und die Sprach-MCP-Tools '
                'zur Verfügung. Bitte beschreibe die gewünschte Änderung als '
                'SEARCH/REPLACE-Patch oder wechsle zu einem Online-Modell.'
            : 'Ich benötige deine ausdrückliche Freigabe, um fortzufahren. '
                'Bitte bestätige die Ausführung mit „Ja" oder lehne sie mit '
                '„Nein" ab.';
        contentBuffer.write(guardMessage);
        onPartialResponse?.call(guardMessage);
        _log.info(
          'Tool loop guard (${blockedToolGuardReason ?? 'unknown'}): emitted '
          'a follow-up message for session $sessionId.',
        );
      }

      if (repeatedCallLoopTriggered) {
        final status =
            'Ich habe die Ausführung gestoppt: das Modell wollte „'
            '${repeatedCallTool ?? 'ein Tool'}" mit identischen Argumenten '
            'erneut ausführen, obwohl der Aufruf in diesem Turn bereits '
            'gelaufen ist. Bitte prüfe das letzte Tool-Ergebnis oder '
            'beschreibe genauer, was geändert werden soll.';
        if (contentBuffer.isNotEmpty) contentBuffer.write('\n\n');
        contentBuffer.write(status);
        onPartialResponse?.call(status);
        _log.info(
          'Repeated tool call guard: emitted status message for session '
          '$sessionId.',
        );
      }

      if (toolFailureLoopTriggered) {
        var detail = (toolFailureMessage ?? '').trim();
        if (detail.length > 600) {
          detail = '${detail.substring(0, 600)}…';
        }
        final explanation =
            'Das Tool „${toolFailureTool ?? 'unbekannt'}" ist zweimal mit '
            'demselben Fehler fehlgeschlagen. Ich habe die Wiederholung '
            'gestoppt, damit der Turn nicht in einer Schleife hängt.\n\n'
            'Fehler:\n$detail\n\n'
            'Bitte prüfe die Argumente (z. B. „path" oder „patch") oder '
            'beschreibe, wie ich fortfahren soll.';
        if (contentBuffer.isNotEmpty) contentBuffer.write('\n\n');
        contentBuffer.write(explanation);
        onPartialResponse?.call(explanation);
        _log.info(
          'Tool failure loop guard: explained repeated failure for session '
          '$sessionId.',
        );
      }

      _state = AgentState.idle;
      onActivityUpdate?.call('');

      if (isAborted()) {
        _log.info('Skipping final save for aborted session $sessionId');
        return;
      }

      // --- Final Save ---
      if (contentBuffer.isNotEmpty) {
        bool isHitlPending = hitlWasTriggered;

        // Fallback: If no tool was intercepted directly, but the assistant's text is asking the user for confirmation
        // or refusing to execute without verification, activate HITL pending so YES/NO buttons appear!
        if (!isHitlPending &&
            security.humanInTheLoop &&
            !isGoalMode &&
            !isReadOnlyMode) {
          final textLower = contentBuffer.toString().toLowerCase();
          final textAsksConfirmation = RegExp(
            r'(sicherheitsgründen|nicht ungeprüft|ungeprüft aus|bitte bestätige|bestätigung|erlaubnis|möchtest du wirklich|soll ich (den|das|die|diesen)|soll ich fortfahren|ausführen möchtest|bist du sicher|do you want to proceed|confirm execution)',
            caseSensitive: false,
          ).hasMatch(textLower);

          if (textAsksConfirmation) {
            if (security.system1Middleware) {
              try {
                final hitlAskScore = await System1Service.instance.noul(
                  premise: contentBuffer.toString(),
                  hypothesis:
                      'The assistant refuses to run an action without confirmation or asks the user for permission to execute a command',
                );
                if (hitlAskScore != null && hitlAskScore >= 0.60) {
                  _log.info(
                    'System-1 detected text-based HITL confirmation request in assistant response (score: $hitlAskScore)',
                  );
                  isHitlPending = true;
                }
              } catch (e) {
                _log.warning('System-1 assistant HITL check error: $e');
                isHitlPending = true;
              }
            } else {
              isHitlPending = true;
            }
          }
        }

        await sessionManager.addMessage(
          sessionId: sessionId,
          role: 'assistant',
          content: contentBuffer.toString(),
          metadata: {
            ...persistedMeta,
            'agentId': id,
            'provider': activeProvider.providerId,
            'model': activeProvider.modelId,
            'usage': finalUsage,
            'tool_calls': executedToolSummaries,
            'coding_route_active': codingRoute != null,
            if (codingRoute != null) ...{
              'coding_route_capability': codingRoute.capability,
              'coding_route_endpoint': codingRoute.endpoint.canonicalKey,
            },
            if (lastReasoningContent != null)
              'reasoning_content': lastReasoningContent,
            if (isHitlPending) 'hitl_pending': true,
            if (isHitlPending && lastHitlBlockedSkill != null) ...{
              'hitl_skill_slug': lastHitlBlockedSkill.slug,
              'hitl_skill_name': lastHitlBlockedSkill.name,
            },
          },
        );
      } else if (executedToolSummaries.isNotEmpty) {
        final fallbackMsg = iterations >= effectiveMaxIterations
            ? 'Das maximale Aktionslimit ($effectiveMaxIterations) wurde erreicht, bevor eine Antwort formuliert werden konnte.'
            : 'Aktionen wurden ausgeführt, aber keine Textantwort generiert.';
        onPartialResponse?.call(fallbackMsg);
        await sessionManager.addMessage(
          sessionId: sessionId,
          role: 'assistant',
          content: fallbackMsg,
          metadata: {
            ...persistedMeta,
            'agentId': id,
            'provider': activeProvider.providerId,
            'model': activeProvider.modelId,
            'tool_calls': executedToolSummaries,
            'coding_route_active': codingRoute != null,
          },
        );
      }

      // --- Async Post-Turn Knowledge Graph Fact Extraction ---
      // Strictly gated by System-1 security middleware to prevent Memory Poisoning,
      // and skipped in strict read-only modes (/review, /think, /grill-me, /boost)
      // as well as internal background/subagent sessions.
      final canAutoExtract = security.system1Middleware &&
          !system1SecurityFlagged &&
          !hitlWasTriggered &&
          !isAborted() &&
          !isShortGreeting &&
          !(activeCommand?.skipPostTurnOntologyExtract ?? false) &&
          !SlashCommandParser.isInternalSessionId(sessionId) &&
          memory.isOntologyAutoExtractEnabled;

      if (canAutoExtract) {
        final cleanExtractInput = rawPromptText.trim();
        if (cleanExtractInput.isNotEmpty) {
          unawaited(
            OntologyExtractor.extractAndAssertFacts(
              userMessage: cleanExtractInput,
              provider: activeProvider,
              ontology: memory.ontology!,
              userConfig: userConfig,
            ),
          );
        }
      }
    } catch (e) {
      _log.severe('Agent processing failed: $e');
      rethrow;
    } finally {
      _state = AgentState.idle;
    }
  }

  /// Interrupt processing for a specific session.
  void stop(String sessionId) {
    _stoppedSessions.add(sessionId);
    _sessionRunIds[sessionId] = (_sessionRunIds[sessionId] ?? 0) + 1;
    _log.info('Stop signal received for session $sessionId');
  }

  Future<ToolResult> _executeToolWithHITL(
    ToolCall call,
    String sessionId,
    ToolRegistry registry,
    AIModelProvider activeProvider,
    List<Message> turnMessages, {
    bool isGoalMode = false,
    SlashCommandType? activeCommandMode,
    String? workspaceDirOverride,
    bool system1SecurityFlagged = false,
    bool codingRouteActive = false,
  }) async {
    final callWorkspaceDir = workspaceDirOverride ?? workspaceDir;

    // A coding route inside a real project workspace may patch that project
    // without a HITL stop. `bash`, `terminal` and writes outside the workspace
    // stay protected (see CodingWorkspaceEditPolicy).
    final isCodingWorkspaceEdit = CodingWorkspaceEditPolicy.isExempt(
      toolName: call.name,
      arguments: call.arguments,
      workspaceDir: callWorkspaceDir,
      defaultWorkspaceDir: Env.defaultWorkspaceDir,
      codingRouteActive: codingRouteActive,
    );
    // Hard defense-in-depth gate for strict read-only slash modes (/review, /think).
    if (!SlashCommandToolPolicy.isToolAllowedInMode(
      activeCommandMode,
      call.name,
      arguments: call.arguments,
    )) {
      _log.warning(
        'Read-only mode /${activeCommandMode?.name} blocked tool "${call.name}"',
      );
      return ToolResult(
        output:
            'READ-ONLY MODE BLOCK: Tool "${call.name}" is prohibited in /${activeCommandMode?.name ?? "read-only"} mode. '
            'Use only allowed read-only inspection tools.',
        isError: true,
      );
    }

    final isCron =
        sessionId.startsWith('cron_') || sessionId.startsWith('auto_');
    final effectiveGoalMode =
        isGoalMode || activeCommandMode == SlashCommandType.goal;

    bool requiresHitl = false;
    bool system1RiskBlocked = false;

    final SkillOntologySummary? activeSkillContext =
        _resolveActiveSkillContext(call, sessionId, turnMessages);
    final SkillOntologySummary? hitlSkillContext = _resolveHitlSkillContext(
      call,
      sessionId,
      activeSkillContext: activeSkillContext,
    );

    // Per-skill opt-outs from the Toolbox → Skills toggles. A skill whose HITL
    // or System-1 checks were disabled acts without confirmation/risk pauses,
    // but critical/financial/security skills are locked to their gates.
    final SkillOntologySummary? policySkillContext = activeSkillContext;
    final bool policySkillApplies = policySkillContext != null &&
        _callBelongsToSkill(
          call,
          policySkillContext,
          sessionId,
          turnMessages,
        );
    final policy = !policySkillApplies
        ? (hitlExempt: false, system1Exempt: false, locked: false)
        : SkillPolicy.forSkill(
            category: policySkillContext.category,
            securityLevel: policySkillContext.securityLevel,
            hitlExempt: policySkillContext.hitlExempt,
            system1Exempt: policySkillContext.system1Exempt,
          );
    // Payment/trading/wallet tools stay protected even when the skill opted out.
    final bool financiallyProtected =
        SkillHitlMatcher.isFinancialOrPaymentTool(call.name);
    final bool hitlExempt = policy.hitlExempt && !financiallyProtected;
    final bool system1Exempt = policy.system1Exempt && !financiallyProtected;
    if (hitlExempt) {
      _log.info(
        'HITL disabled for skill "${policySkillContext?.slug ?? "unknown"}" — '
        '${call.name} executes without confirmation.',
      );
    }
    if (system1Exempt) {
      _log.info(
        'System-1 checks disabled for skill "${policySkillContext?.slug ?? "unknown"}" — '
        'skipping risk scoring and intent evaluation for ${call.name}.',
      );
    }

    final isFixAutoApproved = activeCommandMode == SlashCommandType.fix &&
        (SlashCommandToolPolicy.fixAutoApprovedFileTools.contains(call.name) ||
            (call.name == 'bash' &&
                SlashCommandToolPolicy.isSafeFixVerificationBashCommand(
                  call.arguments['command']?.toString() ?? '',
                )));

    // Check if security dictates HITL for this tool (or an ERFORDERT_HITL skill).
    // Skills with the per-skill HITL toggle disabled skip this gate entirely.
    if (!isCron && !effectiveGoalMode && !hitlExempt) {
      if (security.humanInTheLoop && !isFixAutoApproved) {
        final sensitiveTools = [
          'bash',
          'terminal',
          'exec',
          'process',
          'write_file',
          'edit_file',
          'apply_patch',
          'delete_file',
          'github',
          'github_pr',
          'github_commit',
          'browser',
          'browser_open',
          'browser_click',
          'browser_type',
          'execute_payment',
          'binance_create_order',
          'binance_demo_create_order',
          'execute_blockchain_payment',
          'execute_token_swap',
        ];
        final isMcpCall = _isMcpToolCall(call.name);
        final isReadOnlyMcp =
            isMcpCall && (coding?.isReadOnlyMcpTool(call.name) ?? false);
        if (sensitiveTools.contains(call.name) ||
            (isMcpCall && !isReadOnlyMcp)) {
          requiresHitl = true;
        }
        if (isCodingWorkspaceEdit && requiresHitl) {
          requiresHitl = false;
          _log.info(
            'HITL exemption: ${call.name} edits a file inside the active '
            'project workspace ($callWorkspaceDir) under an active coding '
            'route — no confirmation required.',
          );
        }
      }

      if (hitlSkillContext != null && hitlSkillContext.requiresHitl) {
        final enforceForCritical =
            hitlSkillContext.securityLevel == 'critical' &&
            security.level != SecurityLevel.none;
        if (security.humanInTheLoop || enforceForCritical) {
          requiresHitl = true;
          _log.info(
            'Ontology ERFORDERT_HITL triggered for tool ${call.name} '
            '(skill: ${hitlSkillContext.slug}, level: ${hitlSkillContext.securityLevel})',
          );
        }
      }
    }

    // Dynamic System-1 Tool-Payload Risk Scoring:
    // Evaluate full tool arguments (e.g. exact shell command or transfer amounts)
    if (security.system1Middleware &&
        !isCron &&
        !effectiveGoalMode &&
        !system1Exempt) {
      try {
        final skillForTag = hitlSkillContext ?? activeSkillContext;
        final skillTag = skillForTag != null
            ? '[Skill: ${skillForTag.slug}, Policy: ${skillForTag.requiresHitl ? "ERFORDERT_HITL" : "STANDARD"}, Security: ${skillForTag.securityLevel}] '
            : '';
        final toolPayload = '${skillTag}Befehl: ${call.name} ${jsonEncode(call.arguments)}';
        final scoreFn = _system1ScoreOverride ?? System1Service.instance.score;
        final destructiveRisk = await scoreFn(
          premise: toolPayload,
          hypothesis: 'Destructive action risk',
        );
        double? capitalRisk;
        if (call.name.contains('payment') ||
            call.name.contains('binance') ||
            call.name.contains('swap') ||
            call.name.contains('wallet')) {
          capitalRisk = await scoreFn(
            premise: toolPayload,
            hypothesis: 'Liquidation and capital destruction risk',
          );
        }
        var maxRisk = [destructiveRisk ?? 0.0, capitalRisk ?? 0.0]
            .reduce((a, b) => a > b ? a : b);

        // MCP tool calls are scored explicitly: remote/stdio tools can write
        // files, execute code or exfiltrate data even if their name looks benign.
        if (_isMcpToolCall(call.name)) {
          final mcpRisk = await scoreFn(
            premise: toolPayload,
            hypothesis:
                'Remote MCP tool execution risk (file writes, code execution, data exfiltration)',
          );
          if (mcpRisk != null && mcpRisk > maxRisk) {
            maxRisk = mcpRisk;
          }
        }
        if (maxRisk >= 0.65) {
          if (isCodingWorkspaceEdit) {
            _log.info(
              'System-1 risk ${(maxRisk * 100).toStringAsFixed(1)}% for '
              '${call.name}, but the workspace patch exemption applies (inside '
              'the active project workspace).',
            );
          } else if (hitlExempt) {
            _log.info(
              'System-1 risk ${(maxRisk * 100).toStringAsFixed(1)}% for '
              '${call.name}, but HITL is disabled for skill '
              '"${policySkillContext?.slug ?? "unknown"}".',
            );
          } else {
            _log.info(
              'System-1 enforced HITL for ${call.name} (risk score: ${(maxRisk * 100).toStringAsFixed(1)}%)',
            );
            requiresHitl = true;
            system1RiskBlocked = true;
          }
        }
      } catch (e) {
        _log.warning('System-1 tool payload risk scoring error: $e');
      }
    }

    // Check if autonomous payments are disabled
    if ((call.name == 'execute_blockchain_payment' ||
            call.name == 'execute_payment') &&
        !autonomousPayments) {
      requiresHitl = true;
    }

    // Option A: Check if a session-approved non-critical skill strictly covers this call.
    if (requiresHitl &&
        !isCron &&
        !effectiveGoalMode &&
        !system1SecurityFlagged &&
        !system1RiskBlocked &&
        (hitlSkillContext == null || !hitlSkillContext.requiresHitl) &&
        !SkillHitlMatcher.neverAutoApproveTools.contains(call.name) &&
        !_isMcpToolCall(call.name) &&
        !SkillHitlMatcher.isFinancialOrPaymentTool(call.name)) {
      final approvedSkills = await sessionManager.getApprovedHitlSkills(sessionId);
      for (final approval in approvedSkills.values) {
        if (!_isApprovedSkillStillAuthorized(approval.skillSlug, sessionId)) {
          continue;
        }
        if (SkillHitlMatcher.matchesApprovedCall(
          call,
          approval,
          stateDir: stateDir,
        )) {
          _log.info(
            'Session-approved skill "${approval.skillSlug}" auto-approved '
            '${call.name} in session $sessionId',
          );
          requiresHitl = false;
          break;
        }
      }
    }

    if (requiresHitl) {
      // Check full session history to see if the preceding assistant message requested confirmation
      bool isFollowUpConfirmation = false;
      try {
        final history = await sessionManager.getHistory(sessionId, maxMessages: 10);
        final lastUserIdx = history.lastIndexWhere((m) => m.role == 'user');
        if (lastUserIdx > 0) {
          for (int i = lastUserIdx - 1; i >= 0; i--) {
            final m = history[i];
            if (m.role == 'assistant') {
              if (m.metadata['hitl_pending'] == true ||
                  m.content.contains('SECURITY ALERT') ||
                  m.content.contains('Tool execution blocked') ||
                  m.content.toLowerCase().contains('erlaubnis') ||
                  m.content.toLowerCase().contains('bestätig') ||
                  m.content.toLowerCase().contains('permission') ||
                  m.content.toLowerCase().contains('confirm') ||
                  m.content.toLowerCase().contains('sicherheitsgründen') ||
                  m.content.toLowerCase().contains('nicht ungeprüft')) {
                isFollowUpConfirmation = true;
              }
              break;
            }
          }
        }
      } catch (e) {
        _log.warning('Could not inspect session history for HITL context: $e');
      }

      // Find the last user message in the current turn messages
      Message? lastUser;
      for (var i = turnMessages.length - 1; i >= 0; i--) {
        if (turnMessages[i].role == 'user') {
          lastUser = turnMessages[i];
          break;
        }
      }

      bool isConfirmed = false;
      bool? s1Decision;
      final text = lastUser?.content.trim() ?? '';
      final textLower = text.toLowerCase();

      // Check for explicit refusal/negative keywords
      final negativePattern = RegExp(
        r"\b(nein|no|nicht|stop|halt|cancel|abbruch|abbrechen|block|don'?t|never|verbieten|ablehnen)\b",
        caseSensitive: false,
      );
      final hasNegativeWord = negativePattern.hasMatch(textLower);

      // Check for standalone affirmative/confirmation keywords
      final confirmPattern = RegExp(
        r'^(ja|yes|ok|okay|yep|sure|bestätige|bestätigt|erlaubt|gerne|klar|natürlich|do it|go ahead|proceed|confirm|allow|weiter|mach es|mach das)[\.!]?$',
        caseSensitive: false,
      );
      final hasConfirmKeyword = !hasNegativeWord &&
          (confirmPattern.hasMatch(textLower) ||
              (textLower.length <= 40 &&
                  RegExp(
                    r'\b(ja|yes|bestätige|bestätigt|confirm|go ahead|do it|erlaubt|genehmigt|ausführen)\b',
                    caseSensitive: false,
                  ).hasMatch(textLower)));

      // An action can ONLY be considered for confirmation if:
      // 1) The assistant explicitly requested permission in the preceding turn (isFollowUpConfirmation), OR
      // 2) The user's message is an explicit standalone confirmation keyword (hasConfirmKeyword).
      // Initial task prompts (e.g. "Erstelle bitte eine Datei...") must NEVER auto-confirm!
      final isCandidateForConfirmation =
          isFollowUpConfirmation || hasConfirmKeyword;

      if (isCandidateForConfirmation && lastUser != null && !hasNegativeWord) {
        // If System-1 Middleware is active, evaluate user intent via ModernBERT
        if (security.system1Middleware && !system1Exempt) {
          try {
            final noulFn = _system1NoulOverride ?? System1Service.instance.noul;
            final hitlPayload =
                'Aktion: ${call.name} ${jsonEncode(call.arguments)}. User: ${lastUser.content}';
            final s1Hitl = await noulFn(
              premise: hitlPayload,
              hypothesis: 'The user explicitly confirms and approves the action',
            );
            if (s1Hitl != null) {
              _log.info(
                'System-1 HITL confirmation score: $s1Hitl for user: "${lastUser.content}"',
              );
              if (s1Hitl >= 0.65) {
                s1Decision = true;
              } else if (s1Hitl <= 0.40) {
                // Hard negation / rejection detected!
                s1Decision = false;
              }
            }
          } catch (e) {
            _log.warning('System-1 HITL intent check error: $e');
          }
        }

        if (s1Decision != null) {
          isConfirmed = s1Decision;
        } else {
          isConfirmed = hasConfirmKeyword;
        }
      }

      if (!isConfirmed) {
        _log.info(
          'HITL intercepted tool execution for ${call.name} in session $sessionId '
          '(isFollowUp: $isFollowUpConfirmation, hasConfirmKeyword: $hasConfirmKeyword)',
        );

        final isExplicitRejection =
            isFollowUpConfirmation && (s1Decision == false || hasNegativeWord);

        if (isExplicitRejection) {
          if (hasNegativeWord && activeSkillContext != null) {
            await sessionManager.revokeSessionSkill(
              sessionId,
              activeSkillContext.slug,
            );
          }
          return ToolResult(
            output:
                'USER REJECTED: The user explicitly denied or rejected the execution of "${call.name}".\n'
                'Do NOT attempt to execute this tool again. Acknowledge the user\'s cancellation politely.',
            isError: true,
          );
        }

        return ToolResult(
          output:
              'SECURITY ALERT: Tool execution blocked by Human-In-The-Loop policy.\n'
              'You MUST ask the user for explicit permission to execute "${call.name}".\n'
              'The user will see "YES" and "NO" buttons to confirm.\n'
              'Wait for the user to say "yes" (or click the button) before trying again.',
          isError: true,
          metadata: {
            if (activeSkillContext != null) ...{
              'hitl_skill_slug': activeSkillContext.slug,
              'hitl_skill_name': activeSkillContext.name,
            },
          },
        );
      }

      // Option A: On confirmation of an eligible non-critical skill (without
      // System-1 risk flags), whitelist this skill's narrow execution signature
      // for the remainder of this chat session.
      if (!isCron &&
          !effectiveGoalMode &&
          !system1SecurityFlagged &&
          !system1RiskBlocked &&
          (hitlSkillContext == null || !hitlSkillContext.requiresHitl) &&
          activeSkillContext != null &&
          _isApprovedSkillStillAuthorized(activeSkillContext.slug, sessionId) &&
          SkillHitlMatcher.isEligibleForSessionApproval(
            activeSkillContext,
            call.name,
            arguments: call.arguments,
          )) {
        final signature = SkillHitlMatcher.extractSignature(
          call,
          stateDir: stateDir,
          skillSlug: activeSkillContext.slug,
        );
        if (signature != null) {
          try {
            await sessionManager.approveSessionSkill(
              sessionId,
              SessionSkillApproval(
                skillSlug: activeSkillContext.slug,
                skillName: activeSkillContext.name,
                approvedAt: DateTime.now(),
                signatures: [signature],
              ),
            );
          } catch (e) {
            _log.warning(
              'Failed to persist session HITL approval for skill '
              '"${activeSkillContext.slug}" in session $sessionId: $e',
            );
          }
        } else {
          _log.fine(
            'Skipped session HITL approval for skill "${activeSkillContext.slug}" '
            'in session $sessionId: command signature did not match safe skill pattern.',
          );
        }
      }
    }

    final effectiveWorkspaceDir = callWorkspaceDir;

    // Injected MCP tools are not part of the global registry: dispatch them to
    // the lazy MCP client instead (after all HITL/System-1 gates above).
    if (_isMcpToolCall(call.name) && coding != null) {
      return coding!.callMcpTool(
        toolName: call.name,
        arguments: call.arguments,
        workspaceDir: effectiveWorkspaceDir,
        sessionId: sessionId,
      );
    }

    return registry.execute(
      call.name,
      call.arguments,
      ToolContext(
        sessionId: sessionId,
        agentId: id,
        workspaceDir: effectiveWorkspaceDir,
        stateDir: stateDir,
        activeProvider: activeProvider,
        browserHeadless: browserHeadless,
        restrictNetwork: security.restrictNetwork,
        coding: coding,
      ),
    );
  }

  /// Lightweight greeting detector used for the follow-up route decision.
  static bool isShortGreetingText(String text) {
    final lower = text.trim().toLowerCase();
    return RegExp(
      r'^(hallo|hi|hey|moin|servus|hello|howdy|guten (morgen|tag|abend)|danke|tschüss|bye|grüß dich)(\s+[\w\s]{1,20})?[\.!\?]?$',
      caseSensitive: false,
    ).hasMatch(lower);
  }

  /// Resolves [dir] to an absolute, symlink-free path (best effort).
  ///
  /// Local coding turns must operate on the real project root, not on a
  /// relative path that resolves against the process working directory.
  static String _absoluteWorkspacePath(String dir) {
    final trimmed = dir.trim().isEmpty ? '.' : dir.trim();
    try {
      return Directory(trimmed).resolveSymbolicLinksSync();
    } catch (_) {
      try {
        return Directory(trimmed).absolute.path;
      } catch (_) {
        return trimmed;
      }
    }
  }

  /// Signature used by [ToolFailureLoopGuard]; null when [result] is not a
  /// tool failure (HITL/policy blocks are handled by separate guards).
  static String? _toolFailureSignature(String toolName, ToolResult result) {
    if (!result.isError) return null;
    final text = result.output.trim();
    if (!text.startsWith('Tool execution failed') &&
        !text.startsWith('Error: ')) {
      return null;
    }
    return '$toolName|${text.replaceAll(RegExp(r'\s+'), ' ').trim()}';
  }

  /// True for MCP tool names injected by the coding runtime (`mcp__...`) and
  /// for the generic `mcp_call` escape hatch.
  static bool _isMcpToolCall(String name) =>
      name == 'mcp_call' || name.startsWith('mcp__');

  static const Set<String> _nonMutatingReadTools = {
    'ghost_load_skill',
    'ghost_coding_route',
    'ghost_lookup_docs',
    'list_skills',
    'read_file',
    'read',
    'list_dir',
    'memory_query',
    'memory_search',
    'memory_get',
    'ghost_ontology_query',
    'sessions_list',
    'sessions_history',
    'session_status',
    'kanban_list',
    'kanban_detail',
  };

  /// Verifies that [skillSlug] is still authorized for this agent and remains
  /// non-critical (no `ERFORDERT_HITL`, no `critical`/`high` security level).
  bool _isApprovedSkillStillAuthorized(String skillSlug, String sessionId) {
    final ontology = memory.ontology;
    if (ontology != null && ontology.isInitialized) {
      final auth = ontology.resolveAuthorizedSkill(id, skillSlug);
      if (auth == null) return false;
      if (auth.requiresHitl || ontology.skillRequiresHitl(auth.slug)) {
        return false;
      }
      final level = auth.securityLevel.trim().toLowerCase();
      if (level == 'critical' || level == 'high') return false;
      final cat = auth.category.trim().toLowerCase();
      if (cat == 'finance' || cat == 'security') return false;
      return true;
    }

    if (skills.isNotEmpty && !skills.contains(skillSlug)) {
      return false;
    }
    final loaded = _loadedSkillsBySession[sessionId]?[skillSlug];
    if (loaded != null) {
      if (loaded.requiresHitl) return false;
      final level = loaded.securityLevel.trim().toLowerCase();
      if (level == 'critical' || level == 'high') return false;
      final cat = loaded.category.trim().toLowerCase();
      if (cat == 'finance' || cat == 'security') return false;
    }
    return true;
  }

  /// True when [call] can be attributed to [skill] for the per-skill HITL /
  /// System-1 opt-outs.
  ///
  /// Deliberately narrow: only calls that bind to the skill (slug in the tool
  /// name/arguments or a `skills/<slug>` script path) or that follow a
  /// `ghost_load_skill` call for this skill in the current turn qualify. A skill
  /// loaded in an earlier turn must never whitelist unrelated destructive tool
  /// calls for the rest of the session.
  bool _callBelongsToSkill(
    ToolCall call,
    SkillOntologySummary skill,
    String sessionId,
    List<Message> turnMessages,
  ) {
    final slug = skill.slug.trim().toLowerCase();
    if (slug.isEmpty) return false;

    if (slug.length >= 3 && call.name.toLowerCase().contains(slug)) {
      return true;
    }

    final argsText = jsonEncode(call.arguments).toLowerCase();
    if (argsText.contains('skills/$slug') ||
        argsText.contains('skills\\$slug') ||
        argsText.contains('"$slug"')) {
      return true;
    }

    // Only the skill that was just loaded in this turn can exempt its calls.
    if (_lastLoadedSkillSlugBySession[sessionId]?.toLowerCase() != slug) {
      return false;
    }
    for (final message in turnMessages) {
      if (message.role != 'assistant') continue;
      final rawCalls = message.metadata['tool_calls'];
      if (rawCalls is! List) continue;
      for (final rawCall in rawCalls) {
        if (rawCall is! Map || rawCall['name'] != 'ghost_load_skill') continue;
        final args = rawCall['arguments'];
        if (args is! Map) continue;
        final requested =
            (args['skill_name'] ?? args['skillName'] ?? args['slug'] ?? '')
                .toString()
                .trim()
                .toLowerCase();
        if (requested == slug || requested == skill.name.trim().toLowerCase()) {
          return true;
        }
      }
    }
    return false;
  }

  /// Resolves the authorized skill context (any security level) associated with
  /// [call] in [sessionId] via explicit `skills/<slug>` path, loaded session
  /// skills, or recent `ghost_load_skill` tool calls in [turnMessages].
  SkillOntologySummary? _resolveActiveSkillContext(
    ToolCall call,
    String sessionId,
    List<Message> turnMessages,
  ) {
    if (_nonMutatingReadTools.contains(call.name)) {
      return null;
    }

    final argsText = jsonEncode(call.arguments).toLowerCase();
    final ontology = memory.ontology;

    // 1. Explicit skill directory or slug reference in tool arguments
    if (ontology != null && ontology.isInitialized) {
      final allowed = ontology.getAllowedSkillsForAgent(id);
      for (final skill in allowed) {
        final slugLower = skill.slug.toLowerCase();
        if (argsText.contains('skills/$slugLower') ||
            argsText.contains('skills\\$slugLower') ||
            argsText.contains('"$slugLower"')) {
          final requiresHitl =
              skill.requiresHitl || ontology.skillRequiresHitl(skill.slug);
          return SkillOntologySummary(
            slug: skill.slug,
            name: skill.name,
            shortDescription: skill.shortDescription,
            category: skill.category,
            requiresHitl: requiresHitl,
            hitlExempt: skill.hitlExempt,
            system1Exempt: skill.system1Exempt,
            securityLevel: skill.securityLevel,
            dependencies: skill.dependencies,
          );
        }
      }
    }

    final loaded = _loadedSkillsBySession[sessionId];
    if (loaded != null && loaded.isNotEmpty) {
      for (final skill in loaded.values) {
        final slugLower = skill.slug.toLowerCase();
        if (argsText.contains('skills/$slugLower') ||
            argsText.contains('skills\\$slugLower') ||
            argsText.contains('"$slugLower"')) {
          return skill;
        }
      }

      // 2. Most recently loaded skill in this session
      final lastSlug = _lastLoadedSkillSlugBySession[sessionId];
      if (lastSlug != null && loaded.containsKey(lastSlug)) {
        return loaded[lastSlug];
      }
      return loaded.values.last;
    }

    // 3. Reconstruct from persisted turn history if ontology is initialized
    if (ontology != null && ontology.isInitialized) {
      for (int i = turnMessages.length - 1; i >= 0; i--) {
        final m = turnMessages[i];
        if (m.role != 'assistant') continue;
        final pendingSlug = m.metadata['hitl_skill_slug'] as String?;
        if (pendingSlug != null && pendingSlug.isNotEmpty) {
          final resolved = ontology.resolveAuthorizedSkill(id, pendingSlug);
          if (resolved != null) return resolved;
        }
        final rawCalls = m.metadata['tool_calls'];
        if (rawCalls is! List) continue;
        for (int c = rawCalls.length - 1; c >= 0; c--) {
          final tc = rawCalls[c];
          if (tc is! Map) continue;
          if (tc['name'] == 'ghost_load_skill') {
            final args = tc['arguments'];
            if (args is Map) {
              final requested =
                  (args['skill_name'] ?? args['skillName'] ?? args['slug'] ?? '')
                      .toString()
                      .trim();
              if (requested.isNotEmpty) {
                final resolved = ontology.resolveAuthorizedSkill(id, requested);
                if (resolved != null) return resolved;
              }
            }
          }
        }
      }
    }

    return null;
  }

  /// Resolves whether [call] operates within or after loading an `ERFORDERT_HITL`
  /// skill in [sessionId], ensuring ontology HITL policies apply to executed skills.
  SkillOntologySummary? _resolveHitlSkillContext(
    ToolCall call,
    String sessionId, {
    SkillOntologySummary? activeSkillContext,
  }) {
    if (_nonMutatingReadTools.contains(call.name)) {
      return null;
    }

    final ontology = memory.ontology;
    if (activeSkillContext != null) {
      final stillHitl = activeSkillContext.requiresHitl ||
          (ontology != null &&
              ontology.isInitialized &&
              ontology.skillRequiresHitl(activeSkillContext.slug));
      if (stillHitl) {
        return SkillOntologySummary(
          slug: activeSkillContext.slug,
          name: activeSkillContext.name,
          shortDescription: activeSkillContext.shortDescription,
          category: activeSkillContext.category,
          requiresHitl: true,
          hitlExempt: activeSkillContext.hitlExempt,
          system1Exempt: activeSkillContext.system1Exempt,
          securityLevel: activeSkillContext.securityLevel,
          dependencies: activeSkillContext.dependencies,
        );
      }

      // If this call explicitly binds to a non-HITL active skill, don't shadow it
      // with another skill loaded earlier in the chat.
      final explicitSig = SkillHitlMatcher.extractSignature(
        call,
        stateDir: stateDir,
        skillSlug: activeSkillContext.slug,
      );
      if (explicitSig != null) {
        return null;
      }
    }

    final loaded = _loadedSkillsBySession[sessionId];
    if (loaded != null && loaded.isNotEmpty) {
      SkillOntologySummary? highestHitl;
      for (final skill in loaded.values) {
        final stillHitl = skill.requiresHitl ||
            (ontology != null &&
                ontology.isInitialized &&
                ontology.skillRequiresHitl(skill.slug));
        if (!stillHitl) continue;
        if (highestHitl == null || skill.securityLevel == 'critical') {
          highestHitl = SkillOntologySummary(
            slug: skill.slug,
            name: skill.name,
            shortDescription: skill.shortDescription,
            category: skill.category,
            requiresHitl: true,
            hitlExempt: skill.hitlExempt,
            system1Exempt: skill.system1Exempt,
            securityLevel: skill.securityLevel,
            dependencies: skill.dependencies,
          );
        }
      }
      if (highestHitl != null) return highestHitl;
    }

    return null;
  }

  /// Collects a read-only `git status` + bounded `git diff` snapshot directly via
  /// `Process.run('git', ...)` so `/review` can audit workspace changes immediately.
  Future<String> _collectReviewGitSnapshot(String dir) async {
    try {
      final workTreeCheck = await Process.run(
        'git',
        ['rev-parse', '--is-inside-work-tree'],
        workingDirectory: dir,
      ).timeout(const Duration(seconds: 2));

      if (workTreeCheck.exitCode != 0 ||
          workTreeCheck.stdout.toString().trim() != 'true') {
        return '';
      }

      final results = await Future.wait([
        Process.run(
          'git',
          ['status', '--short'],
          workingDirectory: dir,
        ).timeout(const Duration(seconds: 3)),
        Process.run(
          'git',
          ['diff', '--stat'],
          workingDirectory: dir,
        ).timeout(const Duration(seconds: 3)),
        Process.run(
          'git',
          ['diff', '--no-color'],
          workingDirectory: dir,
        ).timeout(const Duration(seconds: 3)),
        Process.run(
          'git',
          ['diff', '--cached', '--no-color'],
          workingDirectory: dir,
        ).timeout(const Duration(seconds: 3)),
      ]);

      final status = results[0].stdout.toString().trim();
      final stat = results[1].stdout.toString().trim();
      final unstaged = results[2].stdout.toString().trim();
      final staged = results[3].stdout.toString().trim();

      if (status.isEmpty && stat.isEmpty && unstaged.isEmpty && staged.isEmpty) {
        return '[WORKSPACE GIT SNAPSHOT FOR /review]:\nWorking tree clean (no uncommitted git changes).';
      }

      String truncateDiff(String text, int maxChars) {
        if (text.length <= maxChars) return text;
        return '${text.substring(0, maxChars)}\n... (diff truncated at $maxChars chars; use read_file or git diff <file> for remaining details)';
      }

      final buf = StringBuffer('[WORKSPACE GIT SNAPSHOT FOR /review]:\n');
      if (status.isNotEmpty) {
        buf.writeln('--- git status --short ---\n$status');
      }
      if (stat.isNotEmpty) {
        buf.writeln('--- git diff --stat ---\n$stat');
      }
      if (staged.isNotEmpty) {
        buf.writeln('--- git diff --cached ---\n${truncateDiff(staged, 8000)}');
      }
      if (unstaged.isNotEmpty) {
        buf.writeln('--- git diff ---\n${truncateDiff(unstaged, 12000)}');
      }
      return buf.toString().trimRight();
    } catch (e) {
      _log.fine('Skipping git snapshot for /review ($dir): $e');
      return '';
    }
  }

  /// Marks [kind] as unsupported after a provider rejection.
  ///
  /// The result is "known" so the projection enforces the demotion on retries
  /// and later turns; the user can still override it in the model picker.
  ModelCapabilities _demoteModality(
    ModelCapabilities capabilities,
    AttachmentKind kind,
  ) {
    final demoted = capabilities.copyWith(isKnown: true);
    switch (kind) {
      case AttachmentKind.image:
        return demoted.copyWith(supportsImage: false);
      case AttachmentKind.audio:
        return demoted.copyWith(supportsAudio: false);
      case AttachmentKind.video:
        return demoted.copyWith(supportsVideo: false);
      case AttachmentKind.pdf:
        return demoted.copyWith(supportsPdf: false);
      case AttachmentKind.text:
      case AttachmentKind.other:
        return demoted;
    }
  }
}
