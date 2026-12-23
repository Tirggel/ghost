// Ghost — Automatic Session Title Generation & Generic Title Detection (Pure Dart).

import '../config/config.dart';
import '../sessions/session.dart';
import 'slash_commands.dart';

/// Helpers for detecting generic/placeholder session titles and generating
/// concise, meaningful session titles (4–6 words max).
class SessionTitleGenerator {
  SessionTitleGenerator._();

  static const Set<String> _genericPlaceholders = {
    'neuer chat',
    'new chat',
    'neue unterhaltung',
    'new conversation',
    'chat',
    'sitzung',
    'session',
    'unnamed',
    'untitled',
  };

  static final RegExp _genericIdPattern = RegExp(
    r'^(sitzung|session)\s+[a-z0-9-]+$',
    caseSensitive: false,
  );

  static final RegExp _shortGreetingPattern = RegExp(
    r'^(hallo|hi|hey|moin|servus|hello|howdy|guten\s+(morgen|tag|abend)|danke|tschüss|bye|grüß\s+dich)[\.!\?]?$',
    caseSensitive: false,
  );

  static final RegExp _fillerLeadInPattern = RegExp(
    r'^(?:kannst\s+du\s+mir\s+bitte|kannst\s+du\s+mir|kannst\s+du|könntest\s+du\s+mir|könntest\s+du|würdest\s+du|erkläre\s+mir\s+bitte|erkläre\s+mir|sag\s+mir\s+bitte|sag\s+mir|hilf\s+mir\s+bei|hilf\s+mir|bitte|ich\s+möchte\s+gern|ich\s+möchte|was\s+sind\s+(?:die|den|der)?|was\s+ist\s+(?:der|die|das|ein|eine)?|wie\s+ist\s+(?:der|die|das)?|wie\s+sind\s+(?:die)?|welche\s+(?:sind\s+)?(?:die)?|can\s+you\s+please|can\s+you|could\s+you\s+please|could\s+you|would\s+you|please|tell\s+me|explain|help\s+me\s+with|help\s+me|i\s+want\s+to|what\s+are\s+(?:the)?|what\s+is\s+(?:the|a|an)?|how\s+is\s+(?:the)?|how\s+are\s+(?:the)?)\s+',
    caseSensitive: false,
  );

  static const Set<String> _danglingTrailingWords = {
    'der', 'die', 'das', 'den', 'dem', 'des',
    'ein', 'eine', 'einer', 'eines', 'einem', 'einen',
    'in', 'im', 'an', 'am', 'auf', 'für', 'von', 'vom', 'zu', 'zum', 'zur',
    'mit', 'bei', 'beim', 'nach', 'aus', 'über', 'unter', 'vor', 'hinter',
    'und', 'oder', 'sowie', 'als', 'wie',
    'the', 'a', 'of', 'on', 'at', 'to', 'for', 'from', 'with',
    'by', 'about', 'into', 'and', 'or', 'as',
  };

  /// Returns `true` if [title] is a known short greeting (e.g. "Hallo", "Hi").
  static bool isShortGreeting(String text) =>
      _shortGreetingPattern.hasMatch(text.trim());

  /// Returns `true` if [session] has no meaningful title yet and was NOT
  /// manually renamed by the user.
  static bool isGenericSessionTitle(Session session, {GhostConfig? config}) {
    if (session.isTitleManual) return false;

    final rawTitle = session.title?.trim() ?? '';
    if (rawTitle.isEmpty) return true;

    final lower = rawTitle.toLowerCase();
    if (_genericPlaceholders.contains(lower)) return true;
    if (_genericIdPattern.hasMatch(rawTitle)) return true;
    if (lower.contains('cron_')) return true;

    final agentNames = <String>{};
    void addAgentName(String? value) {
      final trimmed = value?.trim().toLowerCase() ?? '';
      if (trimmed.isEmpty) return;
      agentNames.add(trimmed);
      if (trimmed.endsWith(' agent')) {
        final base = trimmed.substring(0, trimmed.length - ' agent'.length).trim();
        if (base.isNotEmpty) agentNames.add(base);
      } else {
        agentNames.add('$trimmed agent');
      }
    }

    addAgentName(session.agentName);
    if (session.agentId.isNotEmpty &&
        session.agentId != 'default' &&
        session.agentId != 'default-agent') {
      addAgentName(session.agentId);
    }
    if (config != null) {
      addAgentName(config.identity.name);
      for (final a in config.customAgents) {
        addAgentName(a.name);
        addAgentName(a.id);
      }
    }

    return agentNames.contains(lower);
  }

  /// Display prefix label for slash commands (e.g. `"Review"`, `"Plan"`).
  static String commandPrefixLabel(SlashCommandType type) {
    switch (type) {
      case SlashCommandType.goal:
        return 'Goal';
      case SlashCommandType.plan:
        return 'Plan';
      case SlashCommandType.review:
        return 'Review';
      case SlashCommandType.fix:
        return 'Fix';
      case SlashCommandType.think:
        return 'Think';
      case SlashCommandType.boost:
        return 'Boost';
      case SlashCommandType.grillMe:
        return 'Grill-Me';
      case SlashCommandType.swarm:
        return 'Swarm';
      case SlashCommandType.swarmBoard:
        return 'Swarm Board';
      case SlashCommandType.teamwork:
        return 'Teamwork';
      case SlashCommandType.agents:
        return 'Agent Manager';
      case SlashCommandType.browser:
        return 'Browser';
      case SlashCommandType.automation:
        return 'Automation';
    }
  }

  /// Deterministic default title when a slash command is invoked without arguments.
  static String defaultSlashTitle(
    SlashCommandType type, {
    String language = 'de',
  }) {
    final isDe = language.toLowerCase().startsWith('de');
    switch (type) {
      case SlashCommandType.review:
        return isDe ? 'Review: Workspace-Stand' : 'Review: Workspace Status';
      case SlashCommandType.plan:
        return isDe ? 'Plan: Architektur-Entwurf' : 'Plan: Architecture Plan';
      case SlashCommandType.goal:
        return isDe ? 'Goal: Autonome Aufgabe' : 'Goal: Autonomous Goal';
      case SlashCommandType.fix:
        return isDe ? 'Fix: Fehlerbehebung' : 'Fix: Code Fix';
      case SlashCommandType.think:
        return isDe ? 'Think: Tiefenanalyse' : 'Think: Deep Reasoning';
      case SlashCommandType.boost:
        return isDe
            ? 'Boost: Multi-Agent-Analyse'
            : 'Boost: Multi-Agent Analysis';
      case SlashCommandType.grillMe:
        return isDe
            ? 'Grill-Me: Anforderungsklärung'
            : 'Grill-Me: Requirements';
      case SlashCommandType.swarm:
        return isDe ? 'Swarm: Team-Ausführung' : 'Swarm: Collaboration';
      case SlashCommandType.swarmBoard:
        return 'Swarm Board';
      case SlashCommandType.teamwork:
        return isDe ? 'Teamwork: Projekt-Pipeline' : 'Teamwork: Project Pipeline';
      case SlashCommandType.agents:
        return 'Agent Manager';
      case SlashCommandType.browser:
        return isDe ? 'Browser: Web-Inspektion' : 'Browser: Web Inspection';
      case SlashCommandType.automation:
        return isDe ? 'Automation: Zeitplan' : 'Automation: Schedule';
    }
  }

  /// Returns an immediate deterministic title if the prompt requires no LLM call
  /// (e.g. bare slash commands like `/review`, or short greetings), or `null`
  /// when LLM summarization should be attempted.
  static String? tryImmediateTitle(
    String rawPrompt, {
    String language = 'de',
  }) {
    final trimmed = rawPrompt.trim();
    if (trimmed.isEmpty) return 'Chat';

    final parsed = SlashCommandParser.parse(trimmed);
    if (parsed != null) {
      if (parsed.argument.isEmpty || parsed.isUiOnly) {
        return defaultSlashTitle(parsed.type, language: language);
      }
      return null;
    }

    if (isShortGreeting(trimmed)) {
      final clean = trimmed.replaceAll(RegExp(r'[\.\?!]+$'), '').trim();
      if (clean.isEmpty) return 'Chat';
      return '${clean[0].toUpperCase()}${clean.substring(1)}';
    }

    if (!trimmed.startsWith('/') &&
        trimmed.length <= 16 &&
        !trimmed.contains('\n')) {
      final clean = trimmed.replaceAll(RegExp(r'[\.\?!:,;]+$'), '').trim();
      if (clean.isNotEmpty) {
        return '${clean[0].toUpperCase()}${clean.substring(1)}';
      }
    }

    return null;
  }

  /// Cleans and constrains an LLM-generated or extracted title to at most
  /// [maxWords] words and [maxLength] characters without mid-word cutoffs.
  static String sanitizeGeneratedTitle(
    String raw, {
    SlashCommandType? commandType,
    int maxWords = 6,
    int maxLength = 56,
  }) {
    // Take first non-empty line
    final firstLine = raw
        .split('\n')
        .map((l) => l.trim())
        .firstWhere((l) => l.isNotEmpty, orElse: () => '');
    if (firstLine.isEmpty) return '';

    var cleaned = firstLine
        .replaceAll(RegExp(r'[`*_#>]'), '')
        .replaceAll(RegExp(r'''["'„“”«»]'''), '')
        .replaceFirst(
          RegExp(
            r'^(Titel|Title|Sujet|Título|Thema|Topic)\s*:\s*',
            caseSensitive: false,
          ),
          '',
        )
        .replaceFirst(RegExp(r'^[-•]\s+'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    if (commandType != null) {
      final prefix = commandPrefixLabel(commandType);
      cleaned = cleaned
          .replaceFirst(
            RegExp('^${RegExp.escape(prefix)}\\s*:\\s*', caseSensitive: false),
            '',
          )
          .replaceFirst(
            RegExp('^/${RegExp.escape(prefix)}\\s+', caseSensitive: false),
            '',
          )
          .trim();
      cleaned = cleaned.replaceAll(RegExp(r'[\.\?!,:;]+$'), '').trim();
      if (cleaned.isEmpty) return '';

      final topicWords = _limitWords(cleaned, maxWords - 1);
      final topic = _capitalizeFirst(topicWords);
      final combined = '$prefix: $topic';
      return _clampLengthAtWordBoundary(combined, maxLength);
    }

    cleaned = cleaned.replaceAll(RegExp(r'[\.\?!,:;]+$'), '').trim();
    if (cleaned.isEmpty) return '';

    final limited = _limitWords(cleaned, maxWords);
    final capitalized = _capitalizeFirst(limited);
    return _clampLengthAtWordBoundary(capitalized, maxLength);
  }

  /// Deterministic fallback title derived directly from [rawPrompt].
  static String buildFallbackTitle(
    String rawPrompt, {
    String language = 'de',
    int maxWords = 6,
  }) {
    final immediate = tryImmediateTitle(rawPrompt, language: language);
    if (immediate != null) return immediate;

    final trimmed = rawPrompt.trim();
    final parsed = SlashCommandParser.parse(trimmed);
    if (parsed != null) {
      final cleanedArg = _stripFillerLeadIns(parsed.argument);
      final sanitized = sanitizeGeneratedTitle(
        cleanedArg,
        commandType: parsed.type,
        maxWords: maxWords,
      );
      if (sanitized.isNotEmpty) return sanitized;
      return defaultSlashTitle(parsed.type, language: language);
    }

    final firstLine = trimmed
        .split('\n')
        .map((l) => l.trim())
        .firstWhere((l) => l.isNotEmpty, orElse: () => trimmed);
    final withoutFillers = _stripFillerLeadIns(firstLine);
    final sanitized = sanitizeGeneratedTitle(
      withoutFillers,
      maxWords: maxWords,
    );
    return sanitized.isNotEmpty ? sanitized : 'Chat';
  }

  static String _stripFillerLeadIns(String text) {
    var result = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    for (var i = 0; i < 2; i++) {
      final match = _fillerLeadInPattern.firstMatch(result);
      if (match == null) break;
      final rest = result.substring(match.end).trim();
      if (rest.split(RegExp(r'\s+')).length >= 2) {
        result = rest;
      } else {
        break;
      }
    }
    return result;
  }

  static String _limitWords(String text, int maxWords) {
    if (maxWords <= 0) return '';
    final words = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.length <= maxWords) return words.join(' ');
    return _trimDanglingStopWords(words.take(maxWords).toList()).join(' ');
  }

  static String _capitalizeFirst(String text) {
    if (text.isEmpty) return text;
    return '${text[0].toUpperCase()}${text.substring(1)}';
  }

  static String _clampLengthAtWordBoundary(String text, int maxLength) {
    if (text.length <= maxLength) return text;
    final words = text.split(' ');
    final kept = <String>[];
    var currentLen = 0;
    var truncated = false;
    for (final w in words) {
      if (kept.isEmpty) {
        if (w.length > maxLength) {
          return w.substring(0, maxLength).trimRight();
        }
        kept.add(w);
        currentLen = w.length;
      } else if (currentLen + 1 + w.length <= maxLength) {
        kept.add(w);
        currentLen += 1 + w.length;
      } else {
        truncated = true;
        break;
      }
    }
    final finalWords = truncated ? _trimDanglingStopWords(kept) : kept;
    return finalWords
        .join(' ')
        .replaceAll(RegExp(r'[\.\?!,:;]+$'), '')
        .trim();
  }

  static List<String> _trimDanglingStopWords(List<String> words) {
    final trimmed = List<String>.from(words);
    while (trimmed.length > 2 &&
        _danglingTrailingWords.contains(trimmed.last.toLowerCase())) {
      trimmed.removeLast();
    }
    return trimmed;
  }
}
