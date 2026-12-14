// Ghost — Encrypted Hive LazyBox transcript & metadata store for sessions.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:hive_ce/hive.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../agent/skill_hitl_approval.dart';
import '../models/message.dart';

final _log = Logger('Ghost.SessionStore');

/// Stores session transcripts in an encrypted Hive CE [LazyBox].
///
/// Uses AES-256 for encryption at rest. New messages are appended in O(1) under
/// `__msg__:<sessionId>:<seq>` alongside a compact `__meta__:<sessionId>`
/// summary so startup never has to decrypt full transcripts or re-encrypt
/// existing messages (including Base64 attachments) on every message append.
/// Legacy single-array transcripts (`<sessionId>`) remain transparently readable.
class SessionStore {
  SessionStore({required this.encryptionKey, this.stateDir});

  /// The 32-byte encryption key for the Hive box.
  final Uint8List encryptionKey;
  final String? stateDir;

  static const _boxName = 'data-tressor';
  static const String backupFileName = 'sessions_backup.jsonl';
  static const _metaPrefix = '__meta__:';
  static const _msgPrefix = '__msg__:';

  bool _initialized = false;
  late LazyBox<String> _box;

  bool get isInitialized => _initialized;

  final Set<String> _knownSessionIds = {};
  final Set<String> _hasLegacyKey = {};
  final Set<String> _hasMetaKey = {};
  final Map<String, List<String>> _msgKeysBySession = {};
  final Map<String, Map<String, dynamic>> _metaCache = {};
  final Map<String, String> _searchTextCache = {};

  Future<void> _ensureOpen() async {
    if (_initialized) return;
    _box = await Hive.openLazyBox<String>(
      _boxName,
      encryptionCipher: HiveAesCipher(encryptionKey),
    );
    await _importPendingBackupIfPresent();
    _rebuildKeyIndex();
    _initialized = true;
  }

  Future<void> _importPendingBackupIfPresent() async {
    final dir = stateDir;
    if (dir == null || dir.isEmpty) return;
    final pendingFile = File(p.join(dir, backupFileName));
    if (!await pendingFile.exists()) return;

    try {
      await _box.clear();
      final batch = <String, String>{};
      var importedCount = 0;
      final lines = pendingFile
          .openRead()
          .transform(utf8.decoder)
          .transform(const LineSplitter());
      await for (final line in lines) {
        if (line.trim().isEmpty) continue;
        final decoded = jsonDecode(line);
        if (decoded is! Map) continue;
        final key = decoded['k']?.toString();
        final value = decoded['v']?.toString();
        if (key == null || key.isEmpty || value == null) continue;
        batch[key] = value;
        importedCount++;
        if (batch.length >= 100) {
          await _box.putAll(batch);
          batch.clear();
        }
      }
      if (batch.isNotEmpty) {
        await _box.putAll(batch);
      }
      await _box.flush();
      await pendingFile.delete();
      _log.info('Applied pending session backup ($importedCount entries)');
    } catch (e) {
      _log.warning('Failed to apply pending session backup: $e');
    }
  }

  /// Exports all encrypted session entries as portable JSONL to [filePath].
  /// Returns the number of exported entries.
  Future<int> exportJsonlToFile(String filePath) async {
    await _ensureOpen();
    final outFile = File(filePath);
    await outFile.parent.create(recursive: true);
    final sink = outFile.openWrite(encoding: utf8);
    var count = 0;
    try {
      for (final rawKey in _box.keys) {
        final key = rawKey.toString();
        final value = await _box.get(rawKey);
        if (value == null) continue;
        sink.writeln(jsonEncode({'k': key, 'v': value}));
        count++;
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    return count;
  }

  void _rebuildKeyIndex() {
    _knownSessionIds.clear();
    _hasLegacyKey.clear();
    _hasMetaKey.clear();
    _msgKeysBySession.clear();

    for (final rawKey in _box.keys) {
      final key = rawKey.toString();
      if (key.startsWith(_metaPrefix)) {
        final sid = key.substring(_metaPrefix.length);
        if (sid.isNotEmpty) {
          _knownSessionIds.add(sid);
          _hasMetaKey.add(sid);
        }
      } else if (key.startsWith(_msgPrefix)) {
        final rest = key.substring(_msgPrefix.length);
        final lastColon = rest.lastIndexOf(':');
        if (lastColon > 0) {
          final sid = rest.substring(0, lastColon);
          _knownSessionIds.add(sid);
          _msgKeysBySession.putIfAbsent(sid, () => []).add(key);
        }
      } else if (key.isNotEmpty) {
        _knownSessionIds.add(key);
        _hasLegacyKey.add(key);
      }
    }

    for (final keys in _msgKeysBySession.values) {
      keys.sort();
    }
  }

  static String _msgKey(String sessionId, int seq) =>
      '$_msgPrefix$sessionId:${seq.toString().padLeft(10, '0')}';

  static String _metaKey(String sessionId) => '$_metaPrefix$sessionId';

  static int? _seqFromMsgKey(String key) {
    final lastColon = key.lastIndexOf(':');
    if (lastColon < 0 || lastColon + 1 >= key.length) return null;
    return int.tryParse(key.substring(lastColon + 1));
  }

  /// Append a single message to a session's transcript in O(1).
  Future<void> appendMessage(String sessionId, Message message) async {
    await _ensureOpen();

    final meta = await _ensureMetaForAppend(sessionId);
    final seq = (meta['nextSeq'] as num?)?.toInt() ?? 0;
    final msgKey = _msgKey(sessionId, seq);

    final existingMsgKeys = _msgKeysBySession[sessionId];
    final isFirst = (existingMsgKeys == null || existingMsgKeys.isEmpty) &&
        !_hasLegacyKey.contains(sessionId);

    meta['nextSeq'] = seq + 1;
    _applyMessageToMeta(meta, message, isFirst: isFirst);

    await _box.putAll({
      msgKey: jsonEncode(message.toJson()),
      _metaKey(sessionId): jsonEncode(meta),
    });

    _knownSessionIds.add(sessionId);
    _hasMetaKey.add(sessionId);
    _msgKeysBySession.putIfAbsent(sessionId, () => []).add(msgKey);
    _metaCache[sessionId] = meta;
    final cachedText = _searchTextCache[sessionId];
    if (cachedText != null && message.isVisible && message.content.isNotEmpty) {
      _searchTextCache[sessionId] =
          '$cachedText\n${message.content.toLowerCase()}';
    }

    _log.fine('Appended message #$seq to session $sessionId');
  }

  /// Overwrite the entire transcript for a session (used e.g. by truncation).
  Future<void> saveTranscript(String sessionId, List<Message> messages) async {
    await _ensureOpen();

    final keysToDelete = <String>[];
    if (_hasLegacyKey.remove(sessionId)) {
      keysToDelete.add(sessionId);
    }
    final oldMsgKeys = _msgKeysBySession.remove(sessionId);
    if (oldMsgKeys != null && oldMsgKeys.isNotEmpty) {
      keysToDelete.addAll(oldMsgKeys);
    }
    if (keysToDelete.isNotEmpty) {
      await _box.deleteAll(keysToDelete);
    }

    final newMsgKeys = <String>[];
    final toPut = <String, String>{};
    for (int i = 0; i < messages.length; i++) {
      final key = _msgKey(sessionId, i);
      newMsgKeys.add(key);
      toPut[key] = jsonEncode(messages[i].toJson());
    }

    final meta = _buildMetaFromMessages(
      sessionId,
      messages,
      nextSeq: messages.length,
      legacyCount: 0,
    );
    toPut[_metaKey(sessionId)] = jsonEncode(meta);

    await _box.putAll(toPut);

    _knownSessionIds.add(sessionId);
    _hasMetaKey.add(sessionId);
    _msgKeysBySession[sessionId] = newMsgKeys;
    _metaCache[sessionId] = meta;
    _searchTextCache.remove(sessionId);

    _log.fine(
      'Saved transcript (${messages.length} messages) for session $sessionId',
    );
  }

  /// Load all messages for a session (combines legacy array + per-message keys).
  Future<List<Message>> loadTranscript(String sessionId) async {
    await _ensureOpen();

    final messages = <Message>[];
    if (_hasLegacyKey.contains(sessionId)) {
      messages.addAll(await _loadLegacyArray(sessionId));
    }

    final msgKeys = _msgKeysBySession[sessionId];
    if (msgKeys != null && msgKeys.isNotEmpty) {
      final rawEntries = await Future.wait(msgKeys.map(_box.get));
      for (final raw in rawEntries) {
        final msg = _decodeSingleMessage(raw, sessionId);
        if (msg != null) messages.add(msg);
      }
    }

    _log.fine('Loaded ${messages.length} messages for session $sessionId');
    return messages;
  }

  /// Load the last N messages for a session without decrypting older chunks
  /// whenever possible.
  Future<List<Message>> loadLastMessages(String sessionId, int count) async {
    await _ensureOpen();
    if (count <= 0) return [];

    final msgKeys = _msgKeysBySession[sessionId] ?? const <String>[];
    final hasLegacy = _hasLegacyKey.contains(sessionId);

    if (!hasLegacy || msgKeys.length >= count) {
      if (msgKeys.isEmpty) return [];
      final start = count >= msgKeys.length ? 0 : msgKeys.length - count;
      final tailKeys = msgKeys.sublist(start);
      final rawEntries = await Future.wait(tailKeys.map(_box.get));
      final messages = <Message>[];
      for (final raw in rawEntries) {
        final msg = _decodeSingleMessage(raw, sessionId);
        if (msg != null) messages.add(msg);
      }
      return messages;
    }

    final all = await loadTranscript(sessionId);
    if (count >= all.length) return all;
    return all.sublist(all.length - count);
  }

  /// Reads the compact `__meta__:<sessionId>` summary if available.
  Future<Map<String, dynamic>?> loadSessionSummary(String sessionId) async {
    await _ensureOpen();
    final cached = _metaCache[sessionId];
    if (cached != null) return Map<String, dynamic>.from(cached);
    if (!_hasMetaKey.contains(sessionId)) return null;

    final raw = await _box.get(_metaKey(sessionId));
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        _metaCache[sessionId] = decoded;
        return Map<String, dynamic>.from(decoded);
      }
      if (decoded is Map) {
        final map = Map<String, dynamic>.from(decoded);
        _metaCache[sessionId] = map;
        return Map<String, dynamic>.from(map);
      }
    } catch (e) {
      _log.warning('Failed to parse session summary for $sessionId: $e');
    }
    return null;
  }

  /// Persists a compact `__meta__:<sessionId>` summary (preserving `nextSeq`).
  Future<void> saveSessionSummary(
    String sessionId,
    Map<String, dynamic> summary,
  ) async {
    await _ensureOpen();
    final existing = await loadSessionSummary(sessionId);
    final merged = <String, dynamic>{
      ...?existing,
      ...summary,
      'id': sessionId,
    };
    if (!merged.containsKey('nextSeq')) {
      merged['nextSeq'] = _inferNextSeq(sessionId);
    }
    _metaCache[sessionId] = merged;
    _hasMetaKey.add(sessionId);
    _knownSessionIds.add(sessionId);
    await _box.put(_metaKey(sessionId), jsonEncode(merged));
  }

  /// Check if a session transcript exists.
  Future<bool> exists(String sessionId) async {
    await _ensureOpen();
    return _knownSessionIds.contains(sessionId);
  }

  /// Delete a session transcript and its metadata summary.
  Future<void> deleteTranscript(String sessionId) async {
    await _ensureOpen();
    final keysToDelete = _collectKeysForSession(sessionId);
    if (keysToDelete.isNotEmpty) {
      await _box.deleteAll(keysToDelete);
    }
    _clearSessionCaches(sessionId);
    _log.info('Deleted transcript for session $sessionId');
  }

  /// Delete multiple session transcripts.
  Future<void> deleteTranscripts(Iterable<String> sessionIds) async {
    await _ensureOpen();
    final keysToDelete = <String>[];
    for (final sessionId in sessionIds) {
      keysToDelete.addAll(_collectKeysForSession(sessionId));
      _clearSessionCaches(sessionId);
    }
    if (keysToDelete.isNotEmpty) {
      await _box.deleteAll(keysToDelete);
    }
    _log.info('Deleted ${sessionIds.length} transcripts');
  }

  /// Delete all session transcripts.
  Future<void> deleteAllTranscripts() async {
    await _ensureOpen();
    final count = _knownSessionIds.length;
    await _box.clear();
    _knownSessionIds.clear();
    _hasLegacyKey.clear();
    _hasMetaKey.clear();
    _msgKeysBySession.clear();
    _metaCache.clear();
    _searchTextCache.clear();
    _log.info('Deleted all $count transcripts');
  }

  /// List all session IDs that have transcripts.
  Future<List<String>> listSessionIds() async {
    await _ensureOpen();
    return _knownSessionIds.toList();
  }

  /// Searches visible message contents across stored sessions (case-insensitive).
  ///
  /// Uses a per-session lowercased text cache populated lazily on demand so
  /// repeated keystrokes avoid re-decrypting Hive entries.
  Future<List<String>> searchSessionIds(
    String query, {
    Set<String>? skipSessionIds,
    int limit = 100,
  }) async {
    await _ensureOpen();
    final needle = query.trim().toLowerCase();
    if (needle.isEmpty || limit <= 0) return const [];

    final matches = <String>[];
    for (final sessionId in _knownSessionIds) {
      if (skipSessionIds != null && skipSessionIds.contains(sessionId)) {
        continue;
      }
      var text = _searchTextCache[sessionId];
      if (text == null) {
        final messages = await loadTranscript(sessionId);
        final buf = StringBuffer();
        for (final m in messages) {
          if (!m.isVisible || m.content.isEmpty) continue;
          if (buf.isNotEmpty) buf.write('\n');
          buf.write(m.content.toLowerCase());
        }
        text = buf.toString();
        _searchTextCache[sessionId] = text;
      }
      if (text.contains(needle)) {
        matches.add(sessionId);
        if (matches.length >= limit) break;
      }
    }
    return matches;
  }

  /// Close the session store.
  Future<void> close() async {
    if (_initialized) {
      await _box.close();
      _initialized = false;
      _knownSessionIds.clear();
      _hasLegacyKey.clear();
      _hasMetaKey.clear();
      _msgKeysBySession.clear();
      _metaCache.clear();
      _searchTextCache.clear();
      _log.info('Session store closed');
    }
  }

  List<String> _collectKeysForSession(String sessionId) {
    final keys = <String>[];
    if (_hasLegacyKey.contains(sessionId)) keys.add(sessionId);
    if (_hasMetaKey.contains(sessionId)) keys.add(_metaKey(sessionId));
    final msgKeys = _msgKeysBySession[sessionId];
    if (msgKeys != null) keys.addAll(msgKeys);
    return keys;
  }

  void _clearSessionCaches(String sessionId) {
    _knownSessionIds.remove(sessionId);
    _hasLegacyKey.remove(sessionId);
    _hasMetaKey.remove(sessionId);
    _msgKeysBySession.remove(sessionId);
    _metaCache.remove(sessionId);
    _searchTextCache.remove(sessionId);
  }

  int _inferNextSeq(String sessionId) {
    final msgKeys = _msgKeysBySession[sessionId];
    if (msgKeys != null && msgKeys.isNotEmpty) {
      final lastSeq = _seqFromMsgKey(msgKeys.last);
      if (lastSeq != null) return lastSeq + 1;
    }
    return 0;
  }

  Future<List<Message>> _loadLegacyArray(String sessionId) async {
    final jsonStr = await _box.get(sessionId);
    if (jsonStr == null || jsonStr.isEmpty) return const [];
    try {
      final list = jsonDecode(jsonStr) as List<dynamic>;
      return list
          .map((e) => Message.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (e) {
      _log.warning('Failed to parse legacy session $sessionId: $e');
      return const [];
    }
  }

  Message? _decodeSingleMessage(String? raw, String sessionId) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return Message.fromJson(decoded);
      }
      if (decoded is Map) {
        return Message.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (e) {
      _log.warning('Failed to parse message in session $sessionId: $e');
    }
    return null;
  }

  Future<Map<String, dynamic>> _ensureMetaForAppend(String sessionId) async {
    final existing = await loadSessionSummary(sessionId);
    if (existing != null) {
      existing.putIfAbsent('nextSeq', () => _inferNextSeq(sessionId));
      return existing;
    }

    if (_hasLegacyKey.contains(sessionId)) {
      final legacy = await _loadLegacyArray(sessionId);
      final msgKeys = _msgKeysBySession[sessionId];
      final extraMessages = <Message>[];
      if (msgKeys != null && msgKeys.isNotEmpty) {
        final rawEntries = await Future.wait(msgKeys.map(_box.get));
        for (final raw in rawEntries) {
          final m = _decodeSingleMessage(raw, sessionId);
          if (m != null) extraMessages.add(m);
        }
      }
      final combined = [...legacy, ...extraMessages];
      final inferredSeq = _inferNextSeq(sessionId);
      final nextSeq = inferredSeq > legacy.length ? inferredSeq : legacy.length;
      return _buildMetaFromMessages(
        sessionId,
        combined,
        nextSeq: nextSeq,
        legacyCount: legacy.length,
      );
    }

    return <String, dynamic>{
      'id': sessionId,
      'channelType': 'gateway',
      'peerId': 'unknown',
      'nextSeq': _inferNextSeq(sessionId),
      'legacyCount': 0,
      'messageCount': 0,
      'inputTokens': 0,
      'outputTokens': 0,
    };
  }

  static Map<String, dynamic> _buildMetaFromMessages(
    String sessionId,
    List<Message> messages, {
    required int nextSeq,
    required int legacyCount,
  }) {
    final meta = <String, dynamic>{
      'id': sessionId,
      'channelType': 'gateway',
      'peerId': 'unknown',
      'nextSeq': nextSeq,
      'legacyCount': legacyCount,
      'messageCount': 0,
      'inputTokens': 0,
      'outputTokens': 0,
    };
    for (int i = 0; i < messages.length; i++) {
      _applyMessageToMeta(meta, messages[i], isFirst: i == 0);
    }
    return meta;
  }

  static void _applyMessageToMeta(
    Map<String, dynamic> meta,
    Message m, {
    required bool isFirst,
  }) {
    if (isFirst) {
      meta['createdAt'] = m.timestamp.toIso8601String();
      if (m.metadata.containsKey('channelType')) {
        meta['channelType'] = m.metadata['channelType'];
      }
      if (m.metadata.containsKey('senderId')) {
        meta['peerId'] = m.metadata['senderId'];
      }
      if (m.metadata.containsKey('groupId')) {
        meta['groupId'] = m.metadata['groupId'];
      }
    }
    meta.putIfAbsent('createdAt', () => m.timestamp.toIso8601String());
    meta['lastActiveAt'] = m.timestamp.toIso8601String();

    if (m.isVisible) {
      meta['messageCount'] = ((meta['messageCount'] as num?)?.toInt() ?? 0) + 1;
    }

    final usage = m.metadata['usage'];
    if (usage is Map) {
      meta['inputTokens'] = ((meta['inputTokens'] as num?)?.toInt() ?? 0) +
          ((usage['input'] as num?)?.toInt() ?? 0);
      meta['outputTokens'] = ((meta['outputTokens'] as num?)?.toInt() ?? 0) +
          ((usage['output'] as num?)?.toInt() ?? 0);
    }

    if (m.metadata.containsKey('agentId')) {
      meta['agentId'] = m.metadata['agentId'];
    }
    if (m.metadata.containsKey('agentName')) {
      meta['agentName'] = m.metadata['agentName'];
    }
    if (m.content == 'session_config_update') {
      final rawModel = m.metadata['model'] as String?;
      meta['model'] =
          (rawModel == null || rawModel == 'auto') ? null : rawModel;
      meta['provider'] = m.metadata['provider'];
      meta['modelExplicit'] = m.metadata['modelExplicit'] == true;
    }
    if (m.metadata.containsKey('workspaceId')) {
      meta['workspaceId'] = m.metadata['workspaceId'];
    }
    if (m.metadata.containsKey('workspaceName')) {
      meta['workspaceName'] = m.metadata['workspaceName'];
    }
    if (m.metadata.containsKey('title')) {
      meta['title'] = m.metadata['title'];
      if (m.metadata['manual'] == true) {
        meta['isTitleManual'] = true;
      } else if (m.metadata['auto'] == true) {
        meta['isTitleManual'] = false;
      }
    }
    if (m.metadata['manual'] == true &&
        m.content == 'session_rename' &&
        meta['title'] != null) {
      meta['isTitleManual'] = true;
    }

    if (m.role == 'system') {
      if (m.content == 'session_hitl_skill_approved') {
        final approval = SessionSkillApproval.fromJson(m.metadata);
        if (approval.skillSlug.isNotEmpty) {
          final existingList =
              (meta['approvedHitlSkills'] as List<dynamic>? ?? const [])
                  .whereType<Map>()
                  .map((e) => SessionSkillApproval.fromJson(
                      Map<String, dynamic>.from(e)))
                  .toList();
          final bySlug = <String, SessionSkillApproval>{
            for (final a in existingList) a.skillSlug: a,
          };
          final prev = bySlug[approval.skillSlug];
          if (prev == null) {
            bySlug[approval.skillSlug] = approval;
          } else {
            var merged = prev;
            for (final sig in approval.signatures) {
              merged = merged.mergeSignature(sig);
            }
            bySlug[approval.skillSlug] = merged;
          }
          meta['approvedHitlSkills'] =
              bySlug.values.map((a) => a.toJson()).toList();
        }
      } else if (m.content == 'session_hitl_skill_revoked') {
        final slug = m.metadata['skillSlug'] as String?;
        if (slug != null && slug.isNotEmpty) {
          final existingList =
              (meta['approvedHitlSkills'] as List<dynamic>? ?? const [])
                  .whereType<Map>()
                  .map((e) => SessionSkillApproval.fromJson(
                      Map<String, dynamic>.from(e)))
                  .where((a) => a.skillSlug != slug)
                  .map((a) => a.toJson())
                  .toList();
          if (existingList.isEmpty) {
            meta.remove('approvedHitlSkills');
          } else {
            meta['approvedHitlSkills'] = existingList;
          }
        }
      }
    }
  }
}
