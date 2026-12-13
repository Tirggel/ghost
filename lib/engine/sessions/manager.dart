// Ghost — Session manager.

import 'dart:async';

import 'package:logging/logging.dart';
import 'package:uuid/uuid.dart';

import '../agent/skill_hitl_approval.dart';
import '../agent/slash_commands.dart';
import '../models/message.dart';
import 'session.dart';
import 'store.dart';

final _log = Logger('Ghost.SessionManager');

const _uuid = Uuid();

/// Manages sessions: creation, lookup, and message routing.
class SessionManager {
  SessionManager({
    required this.store,
    this.defaultAgentId = 'default',
    this.maxHistory = 100,
  });

  final SessionStore store;
  final String defaultAgentId;
  final int maxHistory;

  /// In-memory session cache.
  final Map<String, Session> _sessions = {};

  final _approvalsChangedController = StreamController<String>.broadcast();

  /// Fires with `sessionId` whenever session-scoped HITL skill approvals change.
  Stream<String> get onSessionApprovalsChanged =>
      _approvalsChangedController.stream;

  void _emitApprovalsChanged(String sessionId) {
    if (!_approvalsChangedController.isClosed) {
      _approvalsChangedController.add(sessionId);
    }
  }

  static Map<String, SessionSkillApproval> _extractApprovedSkillsFromMessages(
    List<Message> messages,
  ) {
    final approved = <String, SessionSkillApproval>{};
    for (final m in messages) {
      if (m.role != 'system') continue;
      if (m.content == 'session_hitl_skill_approved') {
        final approval = SessionSkillApproval.fromJson(m.metadata);
        if (approval.skillSlug.isNotEmpty) {
          final existing = approved[approval.skillSlug];
          if (existing == null) {
            approved[approval.skillSlug] = approval;
          } else {
            var merged = existing;
            for (final sig in approval.signatures) {
              merged = merged.mergeSignature(sig);
            }
            approved[approval.skillSlug] = merged;
          }
        }
      } else if (m.content == 'session_hitl_skill_revoked') {
        final slug = m.metadata['skillSlug'] as String?;
        if (slug != null && slug.isNotEmpty) {
          approved.remove(slug);
        }
      }
    }
    return approved;
  }

  /// Builds the session metadata from a stored transcript.
  ///
  /// Exposed for tests; the provider/model pin is only taken from the
  /// explicit `session_config_update` marker.
  Session hydrateSessionFromTranscript({
    required String id,
    required List<Message> messages,
    required String channelType,
    required String peerId,
    String? groupId,
  }) {
    String? sessionModel;
    String? sessionProvider;
    String? sessionThinkingEffort;
    String? sessionWorkspaceId;
    String? sessionWorkspaceName;
    String? sessionAgentId;
    String? sessionAgentName;
    String? sessionTitle;
    bool isTitleManual = false;
    bool modelExplicit = false;

    for (final m in messages) {
      if (m.metadata.containsKey('agentId')) {
        sessionAgentId = m.metadata['agentId'] as String?;
      }
      if (m.metadata.containsKey('agentName')) {
        sessionAgentName = m.metadata['agentName'] as String?;
      }
      // Provider/model metadata is also written on user and assistant messages
      // (display of what was used). Only the explicit config-update marker may
      // pin the session, otherwise a single turn would freeze the provider.
      if (m.content == 'session_config_update') {
        final rawModel = m.metadata['model'] as String?;
        // "auto" is the marker used by `agent.setSessionModel` to clear a pin.
        sessionModel =
            (rawModel == null || rawModel == 'auto') ? null : rawModel;
        sessionProvider = m.metadata['provider'] as String?;
        final rawEffort = m.metadata['thinkingEffort'] as String?;
        sessionThinkingEffort = (rawModel == null ||
                rawModel == 'auto' ||
                rawEffort == null ||
                rawEffort.trim().isEmpty ||
                rawEffort.trim() == 'auto')
            ? null
            : rawEffort.trim();
        modelExplicit = m.metadata['modelExplicit'] == true;
      }
      if (m.metadata.containsKey('workspaceId')) {
        sessionWorkspaceId = m.metadata['workspaceId'] as String?;
      }
      if (m.metadata.containsKey('workspaceName')) {
        sessionWorkspaceName = m.metadata['workspaceName'] as String?;
      }
      if (m.metadata.containsKey('title')) {
        sessionTitle = m.metadata['title'] as String?;
        if (m.metadata['manual'] == true) {
          isTitleManual = true;
        } else if (m.metadata['auto'] == true) {
          isTitleManual = false;
        }
      }
      if (m.metadata['manual'] == true &&
          m.content == 'session_rename' &&
          sessionTitle != null) {
        isTitleManual = true;
      }
    }

    final approvedHitlSkills = _extractApprovedSkillsFromMessages(messages);

    return Session(
      id: id,
      agentId: sessionAgentId ?? defaultAgentId,
      agentName: sessionAgentName,
      channelType: channelType,
      peerId: peerId,
      groupId: groupId,
      model: sessionModel,
      provider: sessionProvider,
      thinkingEffort: sessionThinkingEffort,
      workspaceId: sessionWorkspaceId,
      workspaceName: sessionWorkspaceName,
      title: sessionTitle,
      isTitleManual: isTitleManual,
      modelExplicit: modelExplicit,
      approvedHitlSkills: approvedHitlSkills,
      type: groupId != null ? SessionType.group : SessionType.main,
      history: messages,
      createdAt: messages.first.timestamp,
      lastActiveAt: messages.last.timestamp,
    );
  }

  /// Load all existing session summaries from disk into memory lazily.
  /// Full transcripts are decrypted and hydrated on demand when accessed.
  Future<void> loadAll() async {
    final sessionIds = await store.listSessionIds();
    if (sessionIds.isEmpty) return;

    final summaries = await Future.wait(
      sessionIds.map(store.loadSessionSummary),
    );

    for (int i = 0; i < sessionIds.length; i++) {
      final id = sessionIds[i];
      final summary = summaries[i];
      try {
        if (summary != null) {
          final mergedSummary = Map<String, dynamic>.from(summary);
          mergedSummary.putIfAbsent('agentId', () => defaultAgentId);
          _sessions[id] = Session.fromMetaSummaryJson(id, mergedSummary);
          _log.fine('Loaded lazy session summary for $id');
          continue;
        }

        // Legacy fallback: hydrate once, persist __meta__ summary, then release history.
        final messages = await store.loadTranscript(id);
        if (messages.isNotEmpty) {
          final firstMsg = messages.first;
          final meta = firstMsg.metadata;

          final channelType = meta['channelType'] as String? ?? 'gateway';
          final peerId = meta['senderId'] as String? ?? 'unknown';
          final groupId = meta['groupId'] as String?;

          final session = hydrateSessionFromTranscript(
            id: id,
            messages: messages,
            channelType: channelType,
            peerId: peerId,
            groupId: groupId,
          );
          await store.saveSessionSummary(
            id,
            session.toMetaSummaryJson(legacyCount: messages.length),
          );
          session.dehydrateHistory();
          _sessions[id] = session;
          _log.fine('Migrated legacy session summary $id');
        } else {
          await store.deleteTranscript(id);
        }
      } catch (e) {
        _log.warning('Failed to load session $id: $e');
      }
    }
  }

  Future<void> _ensureHistoryLoaded(Session session) async {
    if (session.historyLoaded) return;
    final messages = await store.loadTranscript(session.id);
    final trimmed = messages.length > maxHistory
        ? messages.sublist(messages.length - maxHistory)
        : messages;
    session.setLoadedHistory(trimmed);
    session.approvedHitlSkills
      ..clear()
      ..addAll(_extractApprovedSkillsFromMessages(messages));
  }

  /// Create a specific session (e.g. for a new chat in the UI).
  Session createSession({
    required String id,
    required String channelType,
    required String peerId,
    String? groupId,
  }) {
    final session = Session(
      id: id,
      agentId: defaultAgentId,
      channelType: channelType,
      peerId: peerId,
      groupId: groupId,
      type: groupId != null ? SessionType.group : SessionType.main,
    );
    _sessions[id] = session;
    _log.info('Created specific session $id for $channelType:$peerId');
    return session;
  }

  /// Resolve a session for the given channel/peer, creating if needed.
  Future<Session> resolveSession({
    required String channelType,
    required String peerId,
    String? groupId,
  }) async {
    // Check in-memory cache
    for (final s in _sessions.values) {
      if (s.channelType == channelType &&
          s.peerId == peerId &&
          (groupId == null || s.groupId == groupId)) {
        return s;
      }
    }

    // Create new session
    final session = Session(
      id: _uuid.v4(),
      agentId: defaultAgentId,
      channelType: channelType,
      peerId: peerId,
      groupId: groupId,
      type: groupId != null ? SessionType.group : SessionType.main,
    );

    // Try to load existing session via lightweight summary first
    final existingIds = await store.listSessionIds();
    for (final existingId in existingIds) {
      final summary = await store.loadSessionSummary(existingId);
      if (summary != null) {
        final sChannel = summary['channelType'] as String? ?? 'gateway';
        final sPeer = summary['peerId'] as String? ?? 'unknown';
        final sGroup = summary['groupId'] as String?;
        if (sChannel == channelType &&
            sPeer == peerId &&
            (groupId == null || sGroup == groupId)) {
          final mergedSummary = Map<String, dynamic>.from(summary);
          mergedSummary.putIfAbsent('agentId', () => defaultAgentId);
          final restored =
              Session.fromMetaSummaryJson(existingId, mergedSummary);
          _sessions[restored.id] = restored;
          _log.fine('Restored lazy session $existingId for $channelType:$peerId');
          return restored;
        }
        continue;
      }

      final transcript = await store.loadTranscript(existingId);
      if (transcript.isNotEmpty) {
        final firstMsg = transcript.first;
        final meta = firstMsg.metadata;
        if (meta['channelType'] == channelType &&
            meta['senderId'] == peerId &&
            (groupId == null || meta['groupId'] == groupId)) {
          // Restore existing session
          final restored = hydrateSessionFromTranscript(
            id: existingId,
            messages: transcript,
            channelType: channelType,
            peerId: peerId,
            groupId: groupId,
          );

          _sessions[restored.id] = restored;
          _log.fine('Restored session $existingId for $channelType:$peerId');
          return restored;
        }
      }
    }

    _sessions[session.id] = session;
    _log.info('Created new session ${session.id} for $channelType:$peerId');
    return session;
  }

  /// Add a message to a session and persist it.
  Future<void> addMessage({
    required String sessionId,
    required String role,
    required String content,
    Map<String, dynamic> metadata = const {},
    List<MessageAttachment> attachments = const [],
  }) async {
    final message = Message(
      role: role,
      content: content,
      timestamp: DateTime.now(),
      metadata: metadata,
      attachments: attachments,
    );

    // Update in-memory session if cached
    final cachedSession = _sessions[sessionId];
    if (cachedSession != null) {
      cachedSession.addMessage(message);

      // Prune history if too long
      if (cachedSession.historyLoaded &&
          cachedSession.history.length > maxHistory) {
        cachedSession.history.removeRange(
          0,
          cachedSession.history.length - maxHistory,
        );
      }
    }

    // Persist to disk
    await store.appendMessage(sessionId, message);
  }

  /// Truncate a session's history starting from the [userMessageIndex]-th visible
  /// user message (0-based), removing that message and all subsequent messages.
  /// If [userMessageIndex] is negative or >= the number of visible user messages,
  /// truncates from the last visible user message.
  Future<bool> truncateFromUserMessage(
    String sessionId,
    int userMessageIndex,
  ) async {
    final session = getSession(sessionId);
    if (session != null) {
      await _ensureHistoryLoaded(session);
    }
    final List<Message> history = session != null
        ? session.history
        : await store.loadTranscript(sessionId);

    if (history.isEmpty) return false;

    final userIndices = <int>[];
    for (int i = 0; i < history.length; i++) {
      final m = history[i];
      if (m.role == 'user' && m.isVisible) {
        userIndices.add(i);
      }
    }

    if (userIndices.isEmpty) return false;

    final int targetIdx;
    if (userMessageIndex < 0 || userMessageIndex >= userIndices.length) {
      targetIdx = userIndices.last;
    } else {
      targetIdx = userIndices[userMessageIndex];
    }

    history.removeRange(targetIdx, history.length);
    if (session != null) {
      session.lastActiveAt = DateTime.now();
      session.approvedHitlSkills
        ..clear()
        ..addAll(_extractApprovedSkillsFromMessages(history));
    }

    await store.saveTranscript(sessionId, history);
    _emitApprovalsChanged(sessionId);
    _log.info(
      'Truncated session $sessionId from userMessageIndex=$userMessageIndex (raw index $targetIdx)',
    );
    return true;
  }

  /// Returns the currently approved HITL skills for [sessionId], hydrating
  /// from the persisted transcript if the session is not yet cached in memory.
  Future<Map<String, SessionSkillApproval>> getApprovedHitlSkills(
    String sessionId,
  ) async {
    final session = getSession(sessionId);
    if (session != null) {
      return Map.unmodifiable(session.approvedHitlSkills);
    }
    final messages = await store.loadTranscript(sessionId);
    return _extractApprovedSkillsFromMessages(messages);
  }

  /// Approves (or merges a new execution signature for) a non-critical skill
  /// strictly for [sessionId].
  Future<SessionSkillApproval> approveSessionSkill(
    String sessionId,
    SessionSkillApproval approval,
  ) async {
    final session = getSession(sessionId);
    SessionSkillApproval effective = approval;

    if (session != null) {
      final existing = session.approvedHitlSkills[approval.skillSlug];
      if (existing != null) {
        var merged = existing;
        for (final sig in approval.signatures) {
          merged = merged.mergeSignature(sig);
        }
        effective = merged;
      }
      session.approvedHitlSkills[approval.skillSlug] = effective;
    } else {
      final current = await getApprovedHitlSkills(sessionId);
      final existing = current[approval.skillSlug];
      if (existing != null) {
        var merged = existing;
        for (final sig in approval.signatures) {
          merged = merged.mergeSignature(sig);
        }
        effective = merged;
      }
    }

    await addMessage(
      sessionId: sessionId,
      role: 'system',
      content: 'session_hitl_skill_approved',
      metadata: effective.toJson(),
    );
    _emitApprovalsChanged(sessionId);
    _log.info(
      'Approved skill "${effective.skillSlug}" for session $sessionId',
    );
    return effective;
  }

  /// Revokes a session-scoped HITL skill approval for [sessionId].
  Future<bool> revokeSessionSkill(
    String sessionId,
    String skillSlug,
  ) async {
    final session = getSession(sessionId);
    bool removed = false;
    if (session != null) {
      removed = session.approvedHitlSkills.remove(skillSlug) != null;
    } else {
      final current = await getApprovedHitlSkills(sessionId);
      removed = current.containsKey(skillSlug);
    }

    if (removed) {
      await addMessage(
        sessionId: sessionId,
        role: 'system',
        content: 'session_hitl_skill_revoked',
        metadata: {'skillSlug': skillSlug},
      );
      _emitApprovalsChanged(sessionId);
      _log.info('Revoked skill "$skillSlug" approval for session $sessionId');
    }
    return removed;
  }

  /// Get a session by ID.
  Session? getSession(String sessionId) {
    return _sessions[sessionId];
  }

  /// List all active sessions.
  List<Map<String, dynamic>> listSessions() {
    final sorted = _sessions.values.toList()
      ..sort((a, b) => a.lastActiveAt.compareTo(b.lastActiveAt));
    return sorted.map((s) => s.toSummary()).toList();
  }

  /// Searches visible user-facing sessions by metadata (title, agent, workspace)
  /// and full message content (case-insensitive).
  Future<List<String>> searchSessions(String query, {int limit = 100}) async {
    final needle = query.trim().toLowerCase();
    if (needle.isEmpty || limit <= 0) return const [];

    final matched = <String>{};
    final skipDisk = <String>{};

    for (final s in _sessions.values) {
      if (SlashCommandParser.isInternalSessionId(s.id) ||
          s.channelType == 'automation' ||
          s.channelType == 'system') {
        skipDisk.add(s.id);
        continue;
      }

      final titleHit = (s.title ?? '').toLowerCase().contains(needle);
      final agentHit = (s.agentName ?? '').toLowerCase().contains(needle);
      final wsHit = (s.workspaceName ?? '').toLowerCase().contains(needle);
      if (titleHit || agentHit || wsHit) {
        matched.add(s.id);
        skipDisk.add(s.id);
        if (matched.length >= limit) return matched.toList();
        continue;
      }

      if (s.historyLoaded) {
        skipDisk.add(s.id);
        for (final m in s.history) {
          if (!m.isVisible || m.content.isEmpty) continue;
          if (m.content.toLowerCase().contains(needle)) {
            matched.add(s.id);
            break;
          }
        }
        if (matched.length >= limit) return matched.toList();
      }
    }

    final remaining = limit - matched.length;
    if (remaining > 0) {
      final diskMatches = await store.searchSessionIds(
        needle,
        skipSessionIds: skipDisk,
        limit: remaining,
      );
      for (final id in diskMatches) {
        if (SlashCommandParser.isInternalSessionId(id)) continue;
        matched.add(id);
        if (matched.length >= limit) break;
      }
    }

    return matched.toList();
  }


  /// Get session history.
  Future<List<Message>> getHistory(String sessionId, {int? maxMessages}) async {
    final session = getSession(sessionId);
    if (session != null) {
      if (session.historyLoaded) {
        if (maxMessages != null) {
          return session.lastMessages(maxMessages);
        }
        return List.unmodifiable(session.history);
      }
      if (maxMessages != null) {
        return store.loadLastMessages(sessionId, maxMessages);
      }
      await _ensureHistoryLoaded(session);
      return List.unmodifiable(session.history);
    }

    // Fall back to disk
    if (maxMessages != null) {
      return store.loadLastMessages(sessionId, maxMessages);
    }
    return store.loadTranscript(sessionId);
  }

  /// Clear a session from memory.
  void evictSession(String sessionKeyOrId) {
    _sessions.remove(sessionKeyOrId);
    _sessions.removeWhere((_, s) => s.sessionKey == sessionKeyOrId);
  }

  /// Delete a session by ID: remove from cache and delete transcript.
  Future<void> deleteSession(String sessionId) async {
    _sessions.remove(sessionId);
    await store.deleteTranscript(sessionId);
    _log.info('Deleted session $sessionId');
  }

  /// Delete multiple sessions by ID.
  Future<void> deleteSessions(List<String> sessionIds) async {
    for (final id in sessionIds) {
      _sessions.remove(id);
    }
    await store.deleteTranscripts(sessionIds);
    _log.info('Deleted ${sessionIds.length} sessions');
  }

  /// Delete all sessions: clear cache and delete all transcripts.
  Future<void> deleteAllSessions() async {
    _sessions.clear();
    await store.deleteAllTranscripts();
    _log.info('Deleted all sessions');
  }

  /// Clear all cached sessions.
  void clearCache() {
    _sessions.clear();
  }

  /// Shutdown the session manager.
  Future<void> shutdown() async {
    await _approvalsChangedController.close();
    await store.close();
    clearCache();
  }
}
