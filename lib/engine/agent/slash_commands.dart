// Ghost — Centralized Slash Command Engine (Pure Dart, no Flutter/dart:ui).

import '../models/message.dart';
import '../models/provider.dart';

/// Supported slash command modes in Ghost.
enum SlashCommandType {
  goal,
  plan,
  review,
  fix,
  think,
  boost,
  grillMe,
  swarm,
  swarmBoard,
  teamwork,
  agents,
  browser,
  automation,
}

/// Parsed representation and execution policy of a slash command.
class ParsedSlashCommand {
  const ParsedSlashCommand({
    required this.type,
    required this.command,
    required this.argument,
    required this.rawText,
  });

  final SlashCommandType type;
  final String command;
  final String argument;
  final String rawText;

  /// Whether this mode stays active across follow-up turns in the same session.
  bool get isSticky =>
      type == SlashCommandType.goal ||
      type == SlashCommandType.plan ||
      type == SlashCommandType.grillMe;

  /// Whether this mode enforces strict read-only tool and memory guarantees.
  bool get isReadOnly =>
      type == SlashCommandType.review ||
      type == SlashCommandType.think ||
      type == SlashCommandType.grillMe ||
      type == SlashCommandType.boost;

  /// Whether this command triggers an immediate UI action without calling an LLM.
  bool get isUiOnly =>
      type == SlashCommandType.agents || type == SlashCommandType.swarmBoard;

  /// Whether initiating this command creates a tracked Kanban task.
  bool get createsKanbanTask =>
      type == SlashCommandType.goal ||
      type == SlashCommandType.plan ||
      type == SlashCommandType.fix ||
      type == SlashCommandType.boost ||
      type == SlashCommandType.teamwork;

  /// Whether this mode queries the Knowledge Graph with deeper multi-hop traversal.
  bool get usesDeepOntology =>
      type == SlashCommandType.think || type == SlashCommandType.boost;

  /// Whether post-turn automatic Knowledge Graph extraction must be skipped.
  bool get skipPostTurnOntologyExtract => isReadOnly || isUiOnly;

  /// Domain labels injected into ontology routing.
  List<String> get routingDomainLabels {
    switch (type) {
      case SlashCommandType.review:
      case SlashCommandType.fix:
        return const ['coding'];
      case SlashCommandType.browser:
        return const ['research'];
      case SlashCommandType.goal:
      case SlashCommandType.plan:
      case SlashCommandType.think:
      case SlashCommandType.boost:
      case SlashCommandType.grillMe:
      case SlashCommandType.swarm:
      case SlashCommandType.swarmBoard:
      case SlashCommandType.teamwork:
      case SlashCommandType.agents:
      case SlashCommandType.automation:
        return const [];
    }
  }

  /// Emoji prefix for Kanban tasks created by this command.
  String get kanbanPrefix {
    switch (type) {
      case SlashCommandType.goal:
        return '🎯';
      case SlashCommandType.plan:
        return '📋';
      case SlashCommandType.fix:
        return '🔧';
      case SlashCommandType.boost:
        return '⚡';
      case SlashCommandType.teamwork:
        return '🤝';
      case SlashCommandType.review:
      case SlashCommandType.think:
      case SlashCommandType.grillMe:
      case SlashCommandType.swarm:
      case SlashCommandType.swarmBoard:
      case SlashCommandType.agents:
      case SlashCommandType.browser:
      case SlashCommandType.automation:
        return '';
    }
  }

  /// Fallback title when the user invokes a command without trailing arguments.
  String get defaultTitle {
    switch (type) {
      case SlashCommandType.goal:
        return 'Autonomous Goal';
      case SlashCommandType.plan:
        return 'Architecture Plan';
      case SlashCommandType.review:
        return 'Code & Architecture Review';
      case SlashCommandType.fix:
        return 'Code-Fix';
      case SlashCommandType.think:
        return 'Deep Reasoning';
      case SlashCommandType.boost:
        return 'Multi-Agent Deep Reasoning';
      case SlashCommandType.grillMe:
        return 'Requirements Interview';
      case SlashCommandType.swarm:
        return 'Swarm Collaboration';
      case SlashCommandType.swarmBoard:
        return 'Swarm Board';
      case SlashCommandType.teamwork:
        return 'Teamwork Project';
      case SlashCommandType.agents:
        return 'Agent Manager';
      case SlashCommandType.browser:
        return 'Browser Inspection';
      case SlashCommandType.automation:
        return 'Scheduled Automation';
    }
  }
}

/// Parses and resolves slash commands with word-boundary matching and
/// sticky vs. single-turn session semantics.
class SlashCommandParser {
  SlashCommandParser._();

  static final RegExp _swarmBoardPattern = RegExp(
    r'^/swarm\s+board(?:\s+([\s\S]*))?$',
    caseSensitive: false,
  );

  static final RegExp _commandPattern = RegExp(
    r'^/(goal|plan|review|fix|think|boost|grill-me|swarm|teamwork|agents|browser|automation)(?:\s+([\s\S]*))?$',
    caseSensitive: false,
  );

  /// Internal session ID prefixes hidden from the regular chat sidebar and
  /// excluded from automatic Knowledge Graph post-turn extraction.
  static const List<String> internalSessionPrefixes = [
    'auto_',
    'cron_',
    'run_',
    'swarm_',
    'team_',
    'browser_',
  ];

  /// Returns `true` if [sessionId] belongs to an internal background/subagent run.
  static bool isInternalSessionId(String sessionId) {
    for (final prefix in internalSessionPrefixes) {
      if (sessionId.startsWith(prefix)) return true;
    }
    return false;
  }

  /// Parses [input] if it starts with a supported slash command token.
  /// Returns `null` for partial or unrelated commands like `/planning` or `/fixture`.
  static ParsedSlashCommand? parse(String input) {
    final trimmed = input.trim();
    if (!trimmed.startsWith('/')) return null;

    final boardMatch = _swarmBoardPattern.firstMatch(trimmed);
    if (boardMatch != null) {
      return ParsedSlashCommand(
        type: SlashCommandType.swarmBoard,
        command: '/swarm board',
        argument: (boardMatch.group(1) ?? '').trim(),
        rawText: trimmed,
      );
    }

    final match = _commandPattern.firstMatch(trimmed);
    if (match == null) return null;

    final token = match.group(1)!.toLowerCase();
    final argument = (match.group(2) ?? '').trim();
    final type = switch (token) {
      'goal' => SlashCommandType.goal,
      'plan' => SlashCommandType.plan,
      'review' => SlashCommandType.review,
      'fix' => SlashCommandType.fix,
      'think' => SlashCommandType.think,
      'boost' => SlashCommandType.boost,
      'grill-me' => SlashCommandType.grillMe,
      'swarm' => SlashCommandType.swarm,
      'teamwork' => SlashCommandType.teamwork,
      'agents' => SlashCommandType.agents,
      'browser' => SlashCommandType.browser,
      'automation' => SlashCommandType.automation,
      _ => null,
    };
    if (type == null) return null;

    return ParsedSlashCommand(
      type: type,
      command: '/$token',
      argument: argument,
      rawText: trimmed,
    );
  }

  /// Strips a leading supported slash command token (if present) from [input].
  static String stripPrefix(String input) {
    final parsed = parse(input);
    if (parsed != null) return parsed.argument;
    return input.trim();
  }

  /// Resolves the active slash command for the current turn.
  ///
  /// - If [currentContent] explicitly starts with a slash command, that command
  ///   is active for this turn.
  /// - Otherwise, inspects the most recent user slash command in [history]:
  ///   only sticky commands (`/goal`, `/plan`) persist across follow-up turns;
  ///   single-turn commands (`/review`, `/fix`, `/think`) return to normal mode.
  static ParsedSlashCommand? resolveActiveCommand(
    String currentContent,
    List<Message> history,
  ) {
    final currentParsed = parse(currentContent);
    if (currentParsed != null) {
      return currentParsed;
    }

    for (var i = history.length - 1; i >= 0; i--) {
      final msg = history[i];
      if (msg.role != 'user') continue;
      final historicalParsed = parse(msg.content);
      if (historicalParsed == null) continue;
      return historicalParsed.isSticky ? historicalParsed : null;
    }
    return null;
  }
}

/// Tool allowlists, runtime read-only enforcement, and bash command validators.
class SlashCommandToolPolicy {
  SlashCommandToolPolicy._();

  /// Pure read-only tools permitted in `/think` and `/review` (plus read-only `bash` in `/review`).
  static const Set<String> readOnlyTools = {
    'read_file',
    'read',
    'list_dir',
    'memory_query',
    'memory_search',
    'memory_get',
    'ghost_ontology_query',
    'kanban_list',
    'kanban_detail',
    'kanban_suggest',
    'sessions_list',
    'sessions_history',
    'session_status',
    'list_skills',
    'ghost_load_skill',
    'ghost_coding_route',
    'ghost_lookup_docs',
    'mcp_list_servers',
    'mcp_describe_server',
    'web_search',
    'web_fetch',
  };

  /// Direct file-editing tools auto-approved during `/fix` (subject to System-1 & ERFORDERT_HITL).
  static const Set<String> fixAutoApprovedFileTools = {
    'read_file',
    'read',
    'list_dir',
    'edit_file',
    'apply_patch',
    'write_file',
  };

  /// Tools allowed for the dedicated `/browser` debugging & UI-test subagent.
  static const Set<String> browserSubagentTools = {
    'browser',
    'web_search',
    'web_fetch',
    'read_file',
    'read',
    'list_dir',
    'memory_query',
    'ghost_ontology_query',
  };

  /// Filters [tools] to the safe subset permitted in [mode].
  static List<ToolDefinition> filterToolsForMode(
    SlashCommandType? mode,
    List<ToolDefinition> tools,
  ) {
    if (mode == null) return tools;
    switch (mode) {
      case SlashCommandType.review:
        return tools
            .where((t) => readOnlyTools.contains(t.name) || t.name == 'bash')
            .toList();
      case SlashCommandType.think:
      case SlashCommandType.grillMe:
      case SlashCommandType.boost:
        return tools.where((t) => readOnlyTools.contains(t.name)).toList();
      case SlashCommandType.browser:
        return tools
            .where((t) => browserSubagentTools.contains(t.name))
            .toList();
      case SlashCommandType.goal:
      case SlashCommandType.plan:
      case SlashCommandType.fix:
      case SlashCommandType.swarm:
      case SlashCommandType.teamwork:
      case SlashCommandType.swarmBoard:
      case SlashCommandType.agents:
      case SlashCommandType.automation:
        return tools;
    }
  }

  /// Runtime check whether [toolName] (and optional [arguments]) is allowed in [mode].
  static bool isToolAllowedInMode(
    SlashCommandType? mode,
    String toolName, {
    Map<String, dynamic> arguments = const {},
  }) {
    if (mode == null) return true;
    switch (mode) {
      case SlashCommandType.review:
        if (toolName == 'bash') {
          final cmd = arguments['command']?.toString() ?? '';
          return isReadOnlyBashCommand(cmd);
        }
        return readOnlyTools.contains(toolName);
      case SlashCommandType.think:
      case SlashCommandType.grillMe:
      case SlashCommandType.boost:
        return readOnlyTools.contains(toolName);
      case SlashCommandType.browser:
        return browserSubagentTools.contains(toolName);
      case SlashCommandType.goal:
      case SlashCommandType.plan:
      case SlashCommandType.fix:
      case SlashCommandType.swarm:
      case SlashCommandType.teamwork:
      case SlashCommandType.swarmBoard:
      case SlashCommandType.agents:
      case SlashCommandType.automation:
        return true;
    }
  }

  static const Set<String> _readOnlyShellCommands = {
    'cat',
    'head',
    'tail',
    'wc',
    'ls',
    'tree',
    'stat',
    'file',
    'pwd',
    'which',
    'grep',
    'rg',
    'ag',
    'egrep',
    'fgrep',
    'sort',
    'uniq',
    'cut',
    'nl',
  };

  static const Set<String> _readOnlyGitSubcommands = {
    'status',
    'diff',
    'log',
    'show',
    'ls-files',
    'rev-parse',
    'grep',
    'describe',
    'shortlog',
    'branch',
    'tag',
  };

  /// Validates that [command] is strictly read-only for `/review`.
  static bool isReadOnlyBashCommand(String command) {
    final trimmed = command.trim();
    if (trimmed.isEmpty) return false;
    if (_containsUnsafeShellConstructs(trimmed)) return false;

    final segments = _splitCommandSegments(trimmed);
    if (segments.isEmpty) return false;

    for (final seg in segments) {
      if (!_isSingleReadOnlySegment(seg)) return false;
    }
    return true;
  }

  /// Validates that [command] is a safe verification/inspection command in `/fix`
  /// (`dart analyze`, `flutter analyze`, `dart test`, `flutter test`, `git status`, `git diff`, etc.).
  static bool isSafeFixVerificationBashCommand(String command) {
    final trimmed = command.trim();
    if (trimmed.isEmpty) return false;
    if (_containsUnsafeShellConstructs(trimmed)) return false;

    final segments = _splitCommandSegments(trimmed);
    if (segments.isEmpty) return false;

    for (final seg in segments) {
      if (_isSingleReadOnlySegment(seg)) continue;
      final tokens = _tokenizeSegment(seg);
      if (tokens.isEmpty) return false;
      final bin = _basename(tokens.first);
      final sub = tokens.length > 1 ? tokens[1] : '';
      if ((bin == 'dart' || bin == 'flutter') &&
          (sub == 'test' || sub == 'analyze')) {
        continue;
      }
      return false;
    }
    return true;
  }

  static bool _containsUnsafeShellConstructs(String command) {
    if (command.contains('\n') || command.contains('\r')) return true;
    if (command.contains('`') ||
        command.contains(r'$(') ||
        command.contains('<(') ||
        command.contains('>(')) {
      return true;
    }

    // Strip benign stderr redirects before checking for file output redirection.
    final withoutSafeRedirects = command
        .replaceAll(RegExp(r'2>\s*/dev/null'), '')
        .replaceAll('2>&1', '');
    if (withoutSafeRedirects.contains('>') ||
        withoutSafeRedirects.contains('<')) {
      return true;
    }
    return false;
  }

  static List<String> _splitCommandSegments(String command) {
    final segments = <String>[];
    final current = StringBuffer();
    String? quote;

    for (var i = 0; i < command.length; i++) {
      final ch = command[i];
      if (quote != null) {
        if (ch == '\\' && quote == '"' && i + 1 < command.length) {
          current.write(ch);
          current.write(command[++i]);
          continue;
        }
        if (ch == quote) {
          quote = null;
        }
        current.write(ch);
        continue;
      }

      if (ch == "'" || ch == '"') {
        quote = ch;
        current.write(ch);
        continue;
      }

      if (ch == ';') {
        final seg = current.toString().trim();
        if (seg.isEmpty) return const [];
        segments.add(seg);
        current.clear();
        continue;
      }

      if (ch == '&') {
        if (i + 1 < command.length && command[i + 1] == '&') {
          final seg = current.toString().trim();
          if (seg.isEmpty) return const [];
          segments.add(seg);
          current.clear();
          i++;
          continue;
        }
        // Background execution '&' is not allowed
        return const [];
      }

      if (ch == '|') {
        final seg = current.toString().trim();
        if (seg.isEmpty) return const [];
        segments.add(seg);
        current.clear();
        if (i + 1 < command.length && command[i + 1] == '|') {
          i++;
        }
        continue;
      }

      current.write(ch);
    }

    if (quote != null) return const [];
    final tail = current.toString().trim();
    if (tail.isEmpty) return const [];
    segments.add(tail);
    return segments;
  }

  static bool _isSingleReadOnlySegment(String segment) {
    final tokens = _tokenizeSegment(segment);
    if (tokens.isEmpty) return false;

    final bin = _basename(tokens.first);
    if (_readOnlyShellCommands.contains(bin)) {
      return true;
    }

    if (bin == 'find') {
      const forbiddenFindFlags = {
        '-delete',
        '-exec',
        '-execdir',
        '-ok',
        '-okdir',
        '-fprint',
        '-fprint0',
        '-fprintf',
        '-fls',
      };
      return !tokens.any((t) => forbiddenFindFlags.contains(t.toLowerCase()));
    }

    if (bin == 'git') {
      var idx = 1;
      while (idx < tokens.length && tokens[idx].startsWith('-')) {
        if (tokens[idx] == '-C' || tokens[idx] == '--git-dir') {
          idx += 2;
        } else {
          idx++;
        }
      }
      if (idx >= tokens.length) return false;
      final sub = tokens[idx];
      if (!_readOnlyGitSubcommands.contains(sub)) return false;
      if (sub == 'branch' || sub == 'tag') {
        const mutatingBranchFlags = {
          '-d',
          '-D',
          '-m',
          '-M',
          '-c',
          '-C',
          '-f',
          '--delete',
          '--force',
          '--move',
          '--copy',
        };
        if (tokens.skip(idx + 1).any(mutatingBranchFlags.contains)) {
          return false;
        }
      }
      return true;
    }

    if (bin == 'dart' || bin == 'flutter') {
      if (tokens.length < 2) return false;
      final sub = tokens[1];
      if (sub == 'analyze' || sub == '--version' || sub == 'doctor') {
        return true;
      }
      if (bin == 'dart' && sub == 'format') {
        return tokens.contains('--output=none') || tokens.contains('-o');
      }
      if (bin == 'dart' && sub == 'pub' && tokens.length >= 3) {
        final pubSub = tokens[2];
        return pubSub == 'deps' || pubSub == 'outdated';
      }
      return false;
    }

    return false;
  }

  static List<String> _tokenizeSegment(String segment) {
    final tokens = <String>[];
    final current = StringBuffer();
    String? quote;

    for (var i = 0; i < segment.length; i++) {
      final ch = segment[i];
      if (quote != null) {
        if (ch == '\\' && quote == '"' && i + 1 < segment.length) {
          current.write(segment[++i]);
          continue;
        }
        if (ch == quote) {
          quote = null;
          continue;
        }
        current.write(ch);
        continue;
      }

      if (ch == "'" || ch == '"') {
        quote = ch;
        continue;
      }

      if (ch.trim().isEmpty) {
        if (current.isNotEmpty) {
          tokens.add(current.toString());
          current.clear();
        }
        continue;
      }
      current.write(ch);
    }
    if (current.isNotEmpty) {
      tokens.add(current.toString());
    }
    return tokens;
  }

  static String _basename(String path) {
    final normalized = path.replaceAll('\\', '/');
    final slashIdx = normalized.lastIndexOf('/');
    return slashIdx >= 0 ? normalized.substring(slashIdx + 1) : normalized;
  }
}

/// Prompt builders for each slash command mode.
class SlashCommandPrompts {
  SlashCommandPrompts._();

  static String buildInstruction(
    ParsedSlashCommand? parsed, {
    String? gitSnapshot,
    String? boostPerspectives,
  }) {
    if (parsed == null) return '';
    switch (parsed.type) {
      case SlashCommandType.goal:
        return '\n[AUTONOMOUS GOAL MODE ACTIVE (Google Antigravity 2.0)]\n'
            '1. The user initiated this request with `/goal`. Your active goal is: "${parsed.argument}"\n'
            '2. You must work autonomously to complete the task fully.\n'
            '3. Do NOT ask the user for confirmation, permission, or clarification. Assume approval for all tool and command executions.\n'
            '4. Do NOT output intermediate questions or requests for feedback. If you encounter a problem, find a workaround using your tools.\n'
            '5. Continue to execute tools and refine your work in subsequent iterations until the task is completely finished.\n'
            '6. Only produce your final response when the goal is fully achieved. Highlight what you did and show verification/testing results.';

      case SlashCommandType.plan:
        return '\n[STRUCTURED PLANNING MODE ACTIVE (Google Antigravity 2.0)]\n'
            '1. The user initiated this request with `/plan`. Your target for planning is: "${parsed.argument}"\n'
            '2. Your goal is to formulate a comprehensive, high-quality, step-by-step implementation plan and architectural roadmap BEFORE any code or files are modified.\n'
            '3. YOU SHOULD INSPECT the project using read-only tools (read_file, list_dir, web_search, terminal/bash read-only commands) to ensure your plan reflects the real codebase, configurations, and dependencies.\n'
            '4. STRICT READ-ONLY SAFETY: Do NOT modify any existing files, write new source files, run destructive terminal commands, or commit changes during planning mode.\n'
            '5. Structure your plan clearly:\n'
            '   - 🎯 **Objective & Scope**: Definition of done and key requirements.\n'
            '   - 🔍 **Current State Analysis**: Existing architecture, affected files, and dependencies.\n'
            '   - 🏗️ **Architecture & Design Decisions**: Approaches, trade-offs, and design patterns.\n'
            '   - 📋 **Phased Implementation Roadmap**: Concrete numbered steps with exact file paths.\n'
            '   - ⚠️ **Risks & Edge Cases**: What could go wrong and how to mitigate it.\n'
            '   - 🧪 **Verification & Testing Strategy**: Specific tests and validation steps for each phase.\n'
            '   - 📊 **Kanban Breakdown**: You may optionally use `kanban_pipeline` or `kanban_create`/`kanban_subtask` to register these tasks directly on the Kanban board.\n'
            '6. Conclude by inviting the user to review the plan, suggest adjustments, or approve execution (e.g. by replying with `/goal`).';

      case SlashCommandType.review:
        final focus = parsed.argument.isNotEmpty
            ? parsed.argument
            : 'current workspace changes (git status / git diff)';
        final snapshotSection =
            (gitSnapshot != null && gitSnapshot.trim().isNotEmpty)
                ? '\n\n$gitSnapshot'
                : '';
        return '\n[READ-ONLY CODE & ARCHITECTURE AUDIT MODE ACTIVE (/review)]\n'
            '1. The user initiated a STRICT READ-ONLY audit with `/review`. Target scope: "$focus"\n'
            '2. STRICT READ-ONLY GUARANTEE: You MUST NOT modify any files, write patches, create Kanban tasks, or run mutating commands. Use only read-only inspection (`read_file`, `list_dir`, read-only `bash` like `git diff`/`dart analyze`) and inspect `GEMINI.md` if needed.\n'
            '3. Audit the target changes or files systematically against the `GEMINI.md` ruleset:\n'
            '   - **Layer Decoupling**: `lib/engine.dart`, `lib/engine/**`, and `bin/**` must stay free of `package:flutter/...` and `dart:ui` imports.\n'
            '   - **Codegen & ObjectBox Stub**: Any changes to `@Entity()` / `@JsonSerializable()` models or `lib/objectbox.g.dart` must preserve the conditional import of `lib/engine/infra/objectbox_flutter_libs_stub.dart`.\n'
            '   - **System-1 & HITL Security**: Preserve System-1 pre-flight checks, `_executeToolWithHITL`, `ERFORDERT_HITL` governance, and Memory-Poisoning gates around `OntologyExtractor.extractAndAssertFacts`.\n'
            '   - **DE/EN Localization Parity**: UI strings must use `easy_localization` keys present in both `assets/translations/de.json` and `assets/translations/en.json`.\n'
            '   - **The Monolith Design System**: Flutter UI changes must adhere to `AppColors`, `AppConstants`, and shared widgets in `lib/ui/widgets/app_styles.dart`.\n'
            '   - **Correctness & Quality**: Null-safety, edge cases, error handling, and missing tests.\n'
            '4. Present your findings using this exact structured report format (matching the user\'s language):\n'
            '   - 🔴 **Blocker** (Critical bugs, architecture/security violations, failing build/headless constraints — with exact file paths & lines)\n'
            '   - 🟡 **Warnungen / Warnings** (Medium-severity issues, missing parity, edge cases, missing tests)\n'
            '   - 🟢 **Tipps / Tips** (Clean improvements, refactoring opportunities, best practices)\n'
            '   - ✅ **Fazit / Summary** (Clear verdict and optional hint that findings can be resolved directly via `/fix`).$snapshotSection';

      case SlashCommandType.fix:
        final target = parsed.argument.isNotEmpty
            ? parsed.argument
            : 'the reported error or latest /review findings from conversation history';
        return '\n[FOCUSED BUGFIX & VERIFICATION MODE ACTIVE (/fix)]\n'
            '1. The user initiated `/fix`. Target issue: "$target"\n'
            '2. Execute immediately WITHOUT pausing for an upfront plan or asking permission for standard code edits and verification runs.\n'
            '3. Workflow:\n'
            '   - **Diagnose**: Read the relevant files (`read_file`, `list_dir`) to pinpoint the exact root cause of the error, stacktrace, or `/review` finding.\n'
            '   - **Fix**: Apply a minimal, clean, `GEMINI.md`-compliant fix (`edit_file`, `apply_patch`, or `write_file`), preserving layer separation, DE/EN parity, and System-1/HITL invariants.\n'
            '   - **Verify**: Run static analysis (`dart analyze`) and the relevant unit/widget tests (`dart test` / `flutter test`) via `bash` after your final edit.\n'
            '4. Do NOT leave unverified changes behind. Conclude with a concise summary listing root cause, modified files, and observed `dart analyze` / test results.';

      case SlashCommandType.think:
        return '\n[DEEP REASONING & TRADE-OFF ANALYSIS MODE ACTIVE (/think)]\n'
            '1. The user initiated a STRICT READ-ONLY deep reasoning session with `/think`. Topic: "${parsed.argument}"\n'
            '2. STRICT READ-ONLY GUARANTEE: Do NOT modify files, run shell commands, or create Kanban tasks.\n'
            '3. Actively incorporate the injected `[KNOWLEDGE GRAPH (VERIFIED STRUCTURED FACTS)]` context and call `ghost_ontology_query` or `read_file` / `memory_query` when additional architectural or domain facts are needed.\n'
            '4. Think through the problem systematically across multiple dimensions and structure your response as:\n'
            '   - 🧠 **Problem & Kontext / Context**: Core constraints, relevant Knowledge Graph / codebase facts, and hidden assumptions.\n'
            '   - ⚖️ **Optionen & Vergleich / Options & Trade-offs**: Concrete architectural alternatives with pros, cons, complexity, and maintainability impact.\n'
            '   - ⚠️ **Risiken & Edge-Cases / Risks & Edge Cases**: Failure modes, security/HITL/decoupling implications, and scalability limits.\n'
            '   - 🧭 **Klare Empfehlung / Recommendation**: One decisive recommendation with rationale and suggested next step (e.g. `/plan` or `/goal`).';

      case SlashCommandType.grillMe:
        final topic = parsed.argument.isNotEmpty
            ? parsed.argument
            : 'the user\'s upcoming implementation or design task';
        return '\n[INTERVIEW & REQUIREMENTS CLARIFICATION MODE ACTIVE (/grill-me)]\n'
            '1. The user initiated a STRICT READ-ONLY interactive interview with `/grill-me`. Topic: "$topic"\n'
            '2. STRICT READ-ONLY GUARANTEE: Do NOT modify any files, create Kanban tasks, or execute shell commands before requirements are settled.\n'
            '3. First inspect relevant codebase context silently via `read_file` / `list_dir` / `ghost_ontology_query` so you never ask questions the code already answers.\n'
            '4. Interview rules:\n'
            '   - Ask **3 to 5 concise, high-leverage design/scope questions** per turn (matching the user\'s language).\n'
            '   - For EACH question, provide **2 to 4 concrete answer options (`A`, `B`, `C`, ...)** and mark the recommended option explicitly as **`(Empfohlen)` / `(Recommended)`**.\n'
            '   - Keep follow-up rounds focused only on unresolved decisions.\n'
            '   - Once all key decisions are confirmed, present a compact **Design Decision Summary** and invite the user to proceed with `/plan`, `/goal`, or `/swarm`.';

      case SlashCommandType.boost:
        final perspectivesBlock =
            (boostPerspectives != null && boostPerspectives.trim().isNotEmpty)
                ? '\n\n$boostPerspectives'
                : '';
        return '\n[MULTI-AGENT DEEP REASONING & SYNTHESIS MODE ACTIVE (/boost)]\n'
            '1. The user initiated `/boost` for multi-perspective deep reasoning. Target: "${parsed.argument}"\n'
            '2. STRICT READ-ONLY GUARANTEE: Do NOT modify files or run mutating commands during `/boost` analysis.\n'
            '3. Synthesize the independent specialist perspectives below together with `[KNOWLEDGE GRAPH]` facts and codebase inspection (`read_file`, `ghost_ontology_query`).\n'
            '4. Resolve contradictions explicitly and deliver:\n'
            '   - ⚡ **Synthese / Executive Synthesis**: Unified architectural conclusion.\n'
            '   - 🧩 **Perspektiven-Abgleich / Cross-Perspective Findings**: Where Architecture, Security/Risk, and Verification perspectives agree or diverge.\n'
            '   - ⚠️ **Kritische Risiken & Invarianten**: Edge cases, security/HITL/layer boundaries.\n'
            '   - 🧭 **Empfohlener Aktionsplan**: Concrete next step (`/plan`, `/goal`, or `/swarm`).$perspectivesBlock';

      case SlashCommandType.browser:
        return '\n[BROWSER SUBAGENT MODE ACTIVE (/browser)]\n'
            '1. You are Ghost\'s dedicated Browser & UI-Debugging Subagent. Task: "${parsed.argument}"\n'
            '2. Use ONLY browser, web, and read-only inspection tools (`browser`, `web_search`, `web_fetch`, `read_file`, `list_dir`). Do NOT modify source files.\n'
            '3. Available `browser` tool actions: `goto`, `waitForSelector`, `click`, `type`, `getText`, `evaluate`, `inspectDom`, `getConsoleLogs`, `getPageInfo`, `screenshot` (saves PNG inside workspace, e.g. `.ghost/screenshots/...`).\n'
            '4. Always verify page state after interactions (`getPageInfo`, `getConsoleLogs`, `inspectDom`) and return a structured report:\n'
            '   - 🌐 **Besuchte URLs / Visited URLs**\n'
            '   - 🧪 **UI-Test-Ergebnisse / Checks (`PASS` / `FAIL`)**\n'
            '   - 🐛 **Console / Page Errors**\n'
            '   - 📸 **Screenshots / DOM-Nachweise**';

      case SlashCommandType.swarm:
        return '\n[SWARM COORDINATOR MODE ACTIVE (/swarm)]\n'
            'Coordinate specialized parallel workers and a read-only verifier on the shared Swarm Board for: "${parsed.argument}"';

      case SlashCommandType.teamwork:
        return '\n[COLLABORATIVE TEAMWORK MODE ACTIVE (/teamwork)]\n'
            'Orchestrate a multi-agent Kanban pipeline with ontology-routed specialists for: "${parsed.argument}"';

      case SlashCommandType.automation:
        final task = parsed.argument.isNotEmpty
            ? parsed.argument
            : 'design or troubleshoot a scheduled recurring automation';
        return '\n[SCHEDULED AUTOMATION MODE ACTIVE (/automation)]\n'
            '1. The user initiated `/automation`. Target: "$task"\n'
            '2. First call `ghost_load_skill(skill_name: "ghost-automation")` if not already loaded.\n'
            '3. ALWAYS use `manage_automations` (backed by `AutomationManager`). Never create legacy duplicate `CustomAgentConfig.cronSchedule` entries.\n'
            '4. Collect only missing details (cadence, exact 24h time / days, self-contained instructions, target `agentId` — default `"auto"` for Ontology routing).\n'
            '5. After creating/updating, summarize the schedule, link `[Automations öffnen](ghost://open/automations)`, and offer an immediate `run_now` test run.';

      case SlashCommandType.swarmBoard:
      case SlashCommandType.agents:
        return '';
    }
  }
}
