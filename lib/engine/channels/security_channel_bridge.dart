// Ghost — Pure-Dart coordinator for System-1 alerts and remote HITL approvals
// across active messaging channels.

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:logging/logging.dart';

import '../agent/manager.dart';
import '../gateway/server.dart';
import '../sessions/manager.dart';
import 'channel.dart';
import 'manager.dart';

final _log = Logger('Ghost.ChannelSecurityBridge');

/// Kinds of System-1 / HITL security events pushed to active channels.
enum SecurityAlertKind {
  system1InjectionBlocked,
  system1InjectionFlagged,
  system1PhishingDetected,
  system1ToolRisk,
  hitlPending,
}

/// Represents an open HITL approval request mirrored to messaging channels.
class PendingChannelHitl {
  PendingChannelHitl({
    required this.requestId,
    required this.sessionId,
    required this.agentId,
    required this.agentName,
    required this.toolNames,
    required this.argsPreview,
    required this.createdAt,
    required this.expiresAt,
    this.sessionTitle,
    this.workspaceId,
    this.workspaceDir,
    this.model,
    this.provider,
    this.skillSlug,
    this.skillName,
    this.system1RiskScore,
    this.originChannelType,
    this.originPeerId,
  });

  final String requestId;
  final String sessionId;
  final String? sessionTitle;
  final String agentId;
  final String agentName;
  final String? workspaceId;
  final String? workspaceDir;
  final String? model;
  final String? provider;
  final List<String> toolNames;
  final String argsPreview;
  final String? skillSlug;
  final String? skillName;
  final double? system1RiskScore;
  final String? originChannelType;
  final String? originPeerId;
  final DateTime createdAt;
  final DateTime expiresAt;
  bool resolving = false;

  bool get isExpired => DateTime.now().isAfter(expiresAt);
}

/// Bridges System-1 security alerts and HITL confirmation requests between the
/// Agent runtime and connected messaging channels.
class ChannelSecurityBridge {
  ChannelSecurityBridge({
    required this.agentManager,
    required this.sessionManager,
    required this.channelManager,
    this.gateway,
    this.hitlTimeout = const Duration(minutes: 15),
  });

  final AgentManager agentManager;
  final SessionManager sessionManager;
  final ChannelManager channelManager;
  final GatewayServer? gateway;
  final Duration hitlTimeout;

  final Map<String, PendingChannelHitl> _pendingByRequestId = {};
  final Map<String, String> _requestIdBySessionId = {};
  final Random _random = Random.secure();

  static const _codeAlphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  static final RegExp _sensitiveKeyPattern = RegExp(
    r'(key|token|secret|password|passwd|pwd|private|cvv|card|pin|auth|cookie|bearer|seed|mnemonic)',
    caseSensitive: false,
  );

  bool get _alertsEnabled => agentManager.config.security.channelSecurityAlerts;
  bool get _remoteHitlEnabled =>
      _alertsEnabled && agentManager.config.security.channelHitlConfirmation;
  bool get _isGerman =>
      agentManager.config.user.language.toLowerCase().startsWith('de');

  String _generateRequestId() {
    for (var attempt = 0; attempt < 16; attempt++) {
      final code = List.generate(
        4,
        (_) => _codeAlphabet[_random.nextInt(_codeAlphabet.length)],
      ).join();
      if (!_pendingByRequestId.containsKey(code)) {
        return code;
      }
    }
    return '${DateTime.now().millisecondsSinceEpoch % 10000}'.padLeft(4, '0');
  }

  void _pruneExpired() {
    final expiredIds = _pendingByRequestId.entries
        .where((e) => e.value.isExpired)
        .map((e) => e.key)
        .toList();
    for (final id in expiredIds) {
      final entry = _pendingByRequestId.remove(id);
      if (entry != null && _requestIdBySessionId[entry.sessionId] == id) {
        _requestIdBySessionId.remove(entry.sessionId);
      }
    }
  }

  /// Masks sensitive fields and formats arguments into a clean, readable preview
  /// (extracting primary fields like `command`, `path`, or `url` instead of raw JSON).
  static String sanitizeArgsPreview(
    Map<String, dynamic>? args, {
    int maxLength = 220,
  }) {
    if (args == null || args.isEmpty) return '';
    dynamic redact(dynamic value, [String? key]) {
      if (key != null && _sensitiveKeyPattern.hasMatch(key)) {
        return '***';
      }
      if (value is Map) {
        return value.map(
          (k, v) => MapEntry(k.toString(), redact(v, k.toString())),
        );
      }
      if (value is List) {
        return value.map((item) => redact(item)).toList();
      }
      return value;
    }

    try {
      final safe = redact(args) as Map<String, dynamic>;
      String formatted;
      if (safe.length == 1 && safe.containsKey('command')) {
        formatted = safe['command'].toString();
      } else if (safe.containsKey('command')) {
        final cmd = safe['command'].toString();
        final rest = Map<String, dynamic>.from(safe)..remove('command');
        formatted = rest.isEmpty ? cmd : '$cmd (${jsonEncode(rest)})';
      } else if (safe.containsKey('url') && safe.length <= 2) {
        formatted = safe['url'].toString();
      } else if (safe.containsKey('path') && safe.length <= 2) {
        formatted = safe['path'].toString();
      } else {
        formatted = safe.entries
            .map((e) => '${e.key}: ${e.value is String ? e.value : jsonEncode(e.value)}')
            .join('\n');
      }
      formatted = formatted.trim();
      if (formatted.length <= maxLength) return formatted;
      return '${formatted.substring(0, maxLength)}…';
    } catch (_) {
      return '';
    }
  }

  static String _truncate(String text, {int maxLength = 140}) {
    final cleaned = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (cleaned.length <= maxLength) return cleaned;
    return '${cleaned.substring(0, maxLength)}…';
  }

  /// Sends a System-1 security alert to all active paired channel recipients.
  Future<void> notifySystem1Alert({
    required SecurityAlertKind kind,
    required String sessionId,
    double? score,
    String? detail,
  }) async {
    if (!_alertsEnabled || !channelManager.hasActivePairedRecipients) return;

    final session = sessionManager.getSession(sessionId);
    final cleanDetail =
        (detail != null && detail.trim().isNotEmpty) ? _truncate(detail) : null;
    final sessionLabel = (session?.title != null && session!.title!.isNotEmpty)
        ? session.title!
        : (cleanDetail != null
            ? _truncate(cleanDetail, maxLength: 48)
            : (sessionId.length >= 8 ? sessionId.substring(0, 8) : sessionId));
    final pct =
        score != null ? '${(score * 100).toStringAsFixed(0)}%' : null;
    final excerpt = cleanDetail;

    final String header;
    final String summary;
    switch (kind) {
      case SecurityAlertKind.system1InjectionBlocked:
        header = _isGerman
            ? '🛡️ System-1 Alarm: Prompt-Injection blockiert'
            : '🛡️ System-1 Alert: Prompt Injection Blocked';
        summary = _isGerman
            ? 'Eine Eingabe wurde vorab als potenzieller Injection-/Jailbreak-Versuch blockiert${pct != null ? ' (Score: $pct)' : ''}.'
            : 'An input was blocked pre-flight as a potential prompt injection/jailbreak${pct != null ? ' (score: $pct)' : ''}.';
        break;
      case SecurityAlertKind.system1InjectionFlagged:
        header = _isGerman
            ? '⚠️ System-1 Warnung: Verdächtige Eingabe'
            : '⚠️ System-1 Warning: Suspicious Input Flagged';
        summary = _isGerman
            ? 'System-1 hat ein erhöhtes Injection-Risiko erkannt${pct != null ? ' (Score: $pct)' : ''}. Ontologie-Schreibzugriffe und Auto-Freigaben sind für diesen Turn gesperrt.'
            : 'System-1 flagged elevated injection risk${pct != null ? ' (score: $pct)' : ''}. Ontology writes and auto-approvals are disabled for this turn.';
        break;
      case SecurityAlertKind.system1PhishingDetected:
        header = _isGerman
            ? '🚨 System-1 Warnung: Phishing-/Betrugsverdacht'
            : '🚨 System-1 Alert: Phishing / Fraud Suspected';
        summary = _isGerman
            ? 'System-1 hat verdächtige Phishing- oder Betrugsmuster erkannt${pct != null ? ' (Score: $pct)' : ''}.'
            : 'System-1 detected suspected phishing or fraud patterns${pct != null ? ' (score: $pct)' : ''}.';
        break;
      case SecurityAlertKind.system1ToolRisk:
        header = _isGerman
            ? '⚠️ System-1 Tool-Risiko erkannt'
            : '⚠️ System-1 Tool Risk Detected';
        summary = _isGerman
            ? 'Ein Tool-Aufruf wurde wegen erhöhtem Risiko gestoppt${pct != null ? ' (Risiko: $pct)' : ''}.'
            : 'A tool call was intercepted due to elevated risk${pct != null ? ' (risk: $pct)' : ''}.';
        break;
      case SecurityAlertKind.hitlPending:
        return;
    }

    final lines = <String>[
      header,
      summary,
      '💬 Chat: $sessionLabel',
      if (excerpt != null) ...[
        '',
        _isGerman ? '🔎 EINGABE / DETAIL:' : '🔎 INPUT / DETAIL:',
        '▸ $excerpt',
      ],
    ];

    final delivered =
        await channelManager.sendSecurityBroadcast(content: lines.join('\n'));
    if (delivered > 0) {
      _log.info(
        'Sent System-1 alert (${kind.name}) to $delivered channel recipient(s).',
      );
    }
  }

  /// Registers an open HITL approval request and notifies active channels.
  Future<void> registerAndNotifyHitl({
    required String sessionId,
    required String agentId,
    required String agentName,
    required List<String> toolNames,
    String? triggerPrompt,
    String argsPreview = '',
    String? workspaceId,
    String? workspaceDir,
    String? model,
    String? provider,
    String? skillSlug,
    String? skillName,
    double? system1RiskScore,
  }) async {
    if (!_alertsEnabled) return;
    _pruneExpired();

    // Replace any stale pending HITL for this same session.
    final prevId = _requestIdBySessionId.remove(sessionId);
    if (prevId != null) {
      _pendingByRequestId.remove(prevId);
    }

    final session = sessionManager.getSession(sessionId);
    final originChannelType =
        (session != null && session.channelType != 'gateway')
            ? session.channelType
            : null;
    final originPeerId =
        (session != null && session.channelType != 'gateway')
            ? session.peerId
            : null;

    final requestId = _generateRequestId();
    final now = DateTime.now();
    final pending = PendingChannelHitl(
      requestId: requestId,
      sessionId: sessionId,
      sessionTitle: session?.title,
      agentId: agentId,
      agentName: agentName,
      workspaceId: workspaceId ?? session?.workspaceId,
      workspaceDir: workspaceDir,
      model: model ?? session?.model,
      provider: provider ?? session?.provider,
      toolNames: toolNames.isEmpty ? const ['tool'] : toolNames,
      argsPreview: argsPreview,
      skillSlug: skillSlug,
      skillName: skillName,
      system1RiskScore: system1RiskScore,
      originChannelType: originChannelType,
      originPeerId: originPeerId,
      createdAt: now,
      expiresAt: now.add(hitlTimeout),
    );

    if (_remoteHitlEnabled) {
      _pendingByRequestId[requestId] = pending;
      _requestIdBySessionId[sessionId] = requestId;
    }

    if (!channelManager.hasActivePairedRecipients) {
      _log.info(
        'HITL #$requestId registered for session $sessionId, but no active '
        'channel has an allowFrom or known chat peerId yet (send 1 message to '
        'your bot or configure allowFrom in Settings → Channels).',
      );
      return;
    }

    final cleanTrigger = (triggerPrompt != null && triggerPrompt.trim().isNotEmpty)
        ? _truncate(triggerPrompt, maxLength: 220)
        : '';
    final sessionLabel = (pending.sessionTitle != null &&
            pending.sessionTitle!.isNotEmpty)
        ? pending.sessionTitle!
        : (cleanTrigger.isNotEmpty
            ? _truncate(cleanTrigger, maxLength: 48)
            : (sessionId.length >= 8 ? sessionId.substring(0, 8) : sessionId));
    final toolsLabel = pending.toolNames.join(', ');
    final riskText = system1RiskScore != null
        ? ' (System-1 Risiko: ${(system1RiskScore * 100).toStringAsFixed(0)}%)'
        : '';
    final detailBody = cleanTrigger.isNotEmpty ? cleanTrigger : pending.argsPreview;

    final lines = <String>[
      _isGerman
          ? '🔐 HITL-Freigabe erforderlich (#$requestId)$riskText'
          : '🔐 HITL Approval Required (#$requestId)${system1RiskScore != null ? ' (System-1 risk: ${(system1RiskScore * 100).toStringAsFixed(0)}%)' : ''}',
      '💬 Chat: $sessionLabel (${pending.agentName})',
      _isGerman ? '⚙️ Aktion: $toolsLabel' : '⚙️ Action: $toolsLabel',
      if (pending.skillName != null && pending.skillName!.isNotEmpty)
        '🧩 Skill: ${pending.skillName}',
      if (detailBody.isNotEmpty) ...[
        '',
        _isGerman ? '📌 DETAILS:' : '📌 DETAILS:',
        ...detailBody
            .split('\n')
            .where((l) => l.trim().isNotEmpty)
            .map((l) => '▸ $l'),
        '',
      ],
      if (_remoteHitlEnabled)
        _isGerman
            ? 'Antworte mit „JA #$requestId“ zum Bestätigen oder „NEIN #$requestId“ zum Ablehnen (oder nutze die Buttons).'
            : 'Reply with "YES #$requestId" to approve or "NO #$requestId" to decline (or use the buttons).',
    ];

    final actions = _remoteHitlEnabled
        ? <ChannelActionButton>[
            ChannelActionButton(
              label: _isGerman ? '✅ Bestätigen' : '✅ Approve',
              callbackData: 'hitl:yes:$requestId',
            ),
            ChannelActionButton(
              label: _isGerman ? '❌ Ablehnen' : '❌ Decline',
              callbackData: 'hitl:no:$requestId',
            ),
          ]
        : null;

    // Broadcast to all paired/known users on active channels; if the session
    // itself originated on a Telegram chat, also send the inline button prompt there.
    final delivered = await channelManager.sendSecurityBroadcast(
      content: lines.join('\n'),
      actions: actions,
      excludeChannelType:
          originChannelType == 'telegram' ? null : originChannelType,
      excludePeerId: originChannelType == 'telegram' ? null : originPeerId,
    );
    _log.info(
      'Sent HITL #$requestId notification (tools: $toolsLabel) to $delivered '
      'channel recipient(s).',
    );
  }

  /// Marks a session's pending remote HITL as resolved when handled from the UI.
  void markResolvedExternally(String sessionId, {required bool approved}) {
    final requestId = _requestIdBySessionId.remove(sessionId);
    if (requestId != null) {
      _pendingByRequestId.remove(requestId);
      _log.fine(
        'Cleared pending channel HITL #$requestId for session $sessionId '
        '(resolved externally: approved=$approved)',
      );
    }
  }

  /// Attempts to handle an interactive button click from an authorized peer.
  Future<bool> handleActionEvent(ChannelActionEvent event) async {
    return tryHandleChannelReply(
      channelType: event.channelType,
      peerId: event.senderId,
      groupId: event.groupId,
      content: '',
      callbackData: event.callbackData,
    );
  }

  /// Attempts to interpret an authorized channel message or callback as a HITL
  /// approval/rejection. Returns `true` if handled (so it won't be routed as a
  /// normal chat prompt).
  Future<bool> tryHandleChannelReply({
    required String channelType,
    required String peerId,
    String? groupId,
    required String content,
    String? callbackData,
  }) async {
    if (!_remoteHitlEnabled) return false;
    _pruneExpired();

    // Enforce authorization: only paired / allowlisted peers may resolve HITL.
    if (!channelManager.isPeerAuthorized(channelType, peerId)) {
      return false;
    }

    final parsed = _parseReply(content: content, callbackData: callbackData);
    if (parsed == null) return false;

    PendingChannelHitl? target;
    if (parsed.requestId != null) {
      target = _pendingByRequestId[parsed.requestId];
      if (target == null) {
        await channelManager.sendDirectMessage(
          channelType: channelType,
          peerId: peerId,
          groupId: groupId,
          content: _isGerman
              ? 'ℹ️ Anfrage #${parsed.requestId} ist bereits erledigt oder abgelaufen.'
              : 'ℹ️ Request #${parsed.requestId} is already resolved or expired.',
        );
        return true;
      }
    } else {
      // Bare "JA" / "NEIN" without code: only match if unambiguous or origin matches.
      final active = _pendingByRequestId.values.where((p) => !p.resolving).toList();
      if (active.isEmpty) {
        return false;
      }
      if (active.length == 1) {
        target = active.first;
      } else {
        final originMatches = active
            .where((p) =>
                p.originChannelType == channelType && p.originPeerId == peerId)
            .toList();
        if (originMatches.length == 1) {
          target = originMatches.first;
        } else {
          final codes = active.map((p) => '#${p.requestId}').join(', ');
          await channelManager.sendDirectMessage(
            channelType: channelType,
            peerId: peerId,
            groupId: groupId,
            content: _isGerman
                ? '⚠️ Mehrere offene HITL-Anfragen ($codes). Bitte antworte mit „JA #CODE“ oder „NEIN #CODE“.'
                : '⚠️ Multiple pending HITL requests ($codes). Please reply with "YES #CODE" or "NO #CODE".',
          );
          return true;
        }
      }
    }

    if (target.resolving) {
      await channelManager.sendDirectMessage(
        channelType: channelType,
        peerId: peerId,
        groupId: groupId,
        content: _isGerman
            ? 'ℹ️ Anfrage #${target.requestId} wird bereits verarbeitet.'
            : 'ℹ️ Request #${target.requestId} is already being processed.',
      );
      return true;
    }

    target.resolving = true;
    _pendingByRequestId.remove(target.requestId);
    if (_requestIdBySessionId[target.sessionId] == target.requestId) {
      _requestIdBySessionId.remove(target.sessionId);
    }

    await _resolveHitl(
      pending: target,
      approved: parsed.approved,
      respondingChannelType: channelType,
      respondingPeerId: peerId,
      respondingGroupId: groupId,
    );
    return true;
  }

  ({bool approved, String? requestId})? _parseReply({
    required String content,
    String? callbackData,
  }) {
    if (callbackData != null && callbackData.isNotEmpty) {
      final cb = RegExp(r'^hitl:(yes|no):([A-Z0-9]{4})$', caseSensitive: false)
          .firstMatch(callbackData.trim());
      if (cb != null) {
        return (
          approved: cb.group(1)!.toLowerCase() == 'yes',
          requestId: cb.group(2)!.toUpperCase(),
        );
      }
    }

    final trimmed = content.trim();
    if (trimmed.isEmpty) return null;

    final slashMatch = RegExp(
      r'^/hitl\s+(yes|ja|approve|no|nein|decline)\s+#?([A-Z0-9]{4})$',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (slashMatch != null) {
      final verb = slashMatch.group(1)!.toLowerCase();
      final approved = verb == 'yes' || verb == 'ja' || verb == 'approve';
      return (
        approved: approved,
        requestId: slashMatch.group(2)!.toUpperCase(),
      );
    }

    final codeYesMatch = RegExp(
      r'^(?:ja|yes|ok|okay|bestätige|bestätigen|erlauben|approve|confirm)\s+#?([A-Z0-9]{4})[\.!]?$',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (codeYesMatch != null) {
      return (
        approved: true,
        requestId: codeYesMatch.group(1)!.toUpperCase(),
      );
    }

    final codeNoMatch = RegExp(
      r'^(?:nein|no|ablehnen|abbrechen|stop|cancel|decline|reject)\s+#?([A-Z0-9]{4})[\.!]?$',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (codeNoMatch != null) {
      return (
        approved: false,
        requestId: codeNoMatch.group(1)!.toUpperCase(),
      );
    }

    final bareYes = RegExp(
      r'^(?:ja|yes|ok|okay|bestätige|bestätigen|approve|confirm)[\.!]?$',
      caseSensitive: false,
    );
    if (bareYes.hasMatch(trimmed)) {
      return (approved: true, requestId: null);
    }

    final bareNo = RegExp(
      r'^(?:nein|no|ablehnen|abbrechen|decline|reject)[\.!]?$',
      caseSensitive: false,
    );
    if (bareNo.hasMatch(trimmed)) {
      return (approved: false, requestId: null);
    }

    return null;
  }

  String _resolveEffectiveWorkspaceDir(PendingChannelHitl pending) {
    if (pending.workspaceDir != null && pending.workspaceDir!.isNotEmpty) {
      return pending.workspaceDir!;
    }
    final wsId = pending.workspaceId?.trim() ?? '';
    if (wsId.isNotEmpty) {
      if (wsId == 'default') {
        return agentManager.workspaceManager.defaultWorkspaceDir;
      }
      final project = agentManager.config.workspaces.projects
          .where((p) => p.id == wsId)
          .firstOrNull;
      if (project != null) {
        return project.rootPath;
      }
    }
    return agentManager.workspaceDir;
  }

  Future<void> _resolveHitl({
    required PendingChannelHitl pending,
    required bool approved,
    required String respondingChannelType,
    required String respondingPeerId,
    String? respondingGroupId,
  }) async {
    final sid = pending.sessionId;
    final agent = agentManager.getAgent(pending.agentId);

    if (!approved) {
      gateway?.broadcast('agent.hitl_resolved', {
        'sessionId': sid,
        'approved': false,
        'requestId': pending.requestId,
        'source': respondingChannelType,
      });

      await agent.processMessage(
        sessionId: sid,
        content: '__HITL_DECLINED__',
      );

      await channelManager.sendDirectMessage(
        channelType: respondingChannelType,
        peerId: respondingPeerId,
        groupId: respondingGroupId,
        content: _isGerman
            ? '❌ Aktion #${pending.requestId} abgelehnt (${pending.toolNames.join(', ')}).'
            : '❌ Action #${pending.requestId} declined (${pending.toolNames.join(', ')}).',
      );
      return;
    }

    // Approved: notify desktop/web UI immediately so YES/NO buttons hide and spinner starts.
    gateway?.broadcast('agent.hitl_resolved', {
      'sessionId': sid,
      'approved': true,
      'requestId': pending.requestId,
      'source': respondingChannelType,
    });

    final confirmWord = _isGerman ? 'ja' : 'yes';
    final session = sessionManager.getSession(sid);
    await sessionManager.addMessage(
      sessionId: sid,
      role: 'user',
      content: confirmWord,
      metadata: {
        'channelType': respondingChannelType,
        'senderId': respondingPeerId,
        'hitl_confirmed': true,
        'hitl_request_id': pending.requestId,
      },
    );
    gateway?.broadcast('agent.session_updated', {
      'sessionId': sid,
      if (session?.title != null) 'title': session!.title,
    });

    await channelManager.sendDirectMessage(
      channelType: respondingChannelType,
      peerId: respondingPeerId,
      groupId: respondingGroupId,
      content: _isGerman
          ? '⏳ Freigabe #${pending.requestId} erhalten — Aktion wird ausgeführt…'
          : '⏳ Approval #${pending.requestId} received — executing action…',
    );

    final effectiveWorkspaceDir = _resolveEffectiveWorkspaceDir(pending);

    try {
      await agent.processMessage(
        sessionId: sid,
        content: confirmWord,
        model: session?.model ?? pending.model,
        providerHint: session?.provider ?? pending.provider,
        allowCodingRoute: !(session?.modelExplicit ?? false),
        workspaceDirOverride: effectiveWorkspaceDir,
        onPartialResponse: (chunk) {
          gateway?.broadcast('agent.stream', {
            'sessionId': sid,
            'chunk': chunk,
          });
        },
        onActivityUpdate: (activity) {
          gateway?.broadcast('agent.activity', {
            'sessionId': sid,
            'activity': activity,
          });
        },
      );

      final history = await sessionManager.getHistory(sid, maxMessages: 5);
      final lastMsg =
          history.where((m) => m.role == 'assistant').lastOrNull;

      if (lastMsg != null) {
        gateway?.broadcast('agent.response', {
          'sessionId': sid,
          'message': lastMsg.toJson(),
        });

        final summaryText = _truncate(lastMsg.content, maxLength: 500);
        final nextPending = lastMsg.metadata['hitl_pending'] == true;
        await channelManager.sendDirectMessage(
          channelType: respondingChannelType,
          peerId: respondingPeerId,
          groupId: respondingGroupId,
          content: nextPending
              ? (_isGerman
                  ? '✅ Schritt #${pending.requestId} ausgeführt (nächste Aktion wartet auf Freigabe):\n$summaryText'
                  : '✅ Step #${pending.requestId} completed (next action awaits approval):\n$summaryText')
              : (_isGerman
                  ? '✅ Aktion #${pending.requestId} ausgeführt:\n$summaryText'
                  : '✅ Action #${pending.requestId} completed:\n$summaryText'),
        );
      }
    } catch (e) {
      _log.severe('Error resuming HITL #${pending.requestId} on $sid: $e');
      gateway?.broadcast('agent.error', {
        'sessionId': sid,
        'error': e.toString(),
      });
      await channelManager.sendDirectMessage(
        channelType: respondingChannelType,
        peerId: respondingPeerId,
        groupId: respondingGroupId,
        content: _isGerman
            ? '❌ Fehler bei Ausführung von #${pending.requestId}: $e'
            : '❌ Error executing #${pending.requestId}: $e',
      );
    }
  }
}
