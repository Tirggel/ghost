// Ghost — Session data model.

import '../agent/skill_hitl_approval.dart';
import '../models/message.dart';

/// Session type.
enum SessionType { main, group, channel }

/// A conversation session between a user and the agent.
class Session {
  Session({
    required this.id,
    required this.agentId,
    this.agentName,
    required this.channelType,
    required this.peerId,
    this.groupId,
    this.type = SessionType.main,
    this.model,
    this.provider,
    this.thinkingEffort,
    this.modelExplicit = false,
    this.workspaceId,
    this.workspaceName,
    this.title,
    this.isTitleManual = false,
    Map<String, SessionSkillApproval>? approvedHitlSkills,
    List<Message>? history,
    bool historyLoaded = true,
    int? cachedMessageCount,
    int? cachedInputTokens,
    int? cachedOutputTokens,
    DateTime? createdAt,
    DateTime? lastActiveAt,
  })  : approvedHitlSkills = approvedHitlSkills ?? {},
        history = history ?? [],
        _historyLoaded = historyLoaded,
        _cachedMessageCount = cachedMessageCount,
        _cachedInputTokens = cachedInputTokens,
        _cachedOutputTokens = cachedOutputTokens,
        createdAt = createdAt ?? DateTime.now(),
        lastActiveAt = lastActiveAt ?? DateTime.now();

  factory Session.fromJson(Map<String, dynamic> json) {
    return Session(
      id: json['id'] as String,
      agentId: json['agentId'] as String,
      agentName: json['agentName'] as String?,
      channelType: json['channelType'] as String,
      peerId: json['peerId'] as String,
      groupId: json['groupId'] as String?,
      model: json['model'] as String?,
      provider: json['provider'] as String?,
      thinkingEffort: json['thinkingEffort'] as String?,
      modelExplicit: json['modelExplicit'] as bool? ?? false,
      workspaceId: json['workspaceId'] as String?,
      workspaceName: json['workspaceName'] as String?,
      title: json['title'] as String?,
      isTitleManual: json['isTitleManual'] as bool? ?? false,
      approvedHitlSkills: _parseApprovedSkills(json['approvedHitlSkills']),
      type: SessionType.values.firstWhere(
        (t) => t.name == (json['type'] as String?),
        orElse: () => SessionType.main,
      ),
      history: (json['history'] as List<dynamic>?)
              ?.map((m) => Message.fromJson(m as Map<String, dynamic>))
              .toList() ??
          [],
      createdAt: json['createdAt'] != null
          ? DateTime.parse(json['createdAt'] as String)
          : null,
      lastActiveAt: json['lastActiveAt'] != null
          ? DateTime.parse(json['lastActiveAt'] as String)
          : null,
    );
  }

  final String id;
  String agentId;
  String? agentName;
  final String channelType;
  final String peerId;
  final String? groupId;
  String? model;
  String? provider;
  String? thinkingEffort;

  /// True only when the user explicitly picked a model for this session
  /// (`agent.setSessionModel`). Provider/model values that are merely echoed by
  /// `agent.chat` must NOT count as an override: they would otherwise disable
  /// coding routing for the whole session.
  bool modelExplicit;
  String? workspaceId;
  String? workspaceName;
  String? title;
  bool isTitleManual;
  final Map<String, SessionSkillApproval> approvedHitlSkills;
  final SessionType type;
  final List<Message> history;
  bool _historyLoaded;
  int? _cachedMessageCount;
  int? _cachedInputTokens;
  int? _cachedOutputTokens;
  final DateTime createdAt;
  DateTime lastActiveAt;

  bool get historyLoaded => _historyLoaded;

  /// Unique key for identifying this session.
  String get sessionKey =>
      groupId != null ? '$channelType:$groupId' : '$channelType:$peerId';

  /// Hydrates full history on demand for a lazy-loaded session.
  void setLoadedHistory(List<Message> messages) {
    history
      ..clear()
      ..addAll(messages);
    _historyLoaded = true;
    _cachedMessageCount = null;
    _cachedInputTokens = null;
    _cachedOutputTokens = null;
  }

  /// Releases in-memory history after capturing summary counts.
  void dehydrateHistory() {
    _cachedMessageCount = visibleMessageCount;
    _cachedInputTokens = inputTokens;
    _cachedOutputTokens = outputTokens;
    history.clear();
    _historyLoaded = false;
  }

  int get visibleMessageCount => _historyLoaded
      ? history.where((m) => m.isVisible).length
      : (_cachedMessageCount ?? 0);

  /// Add a message to the history (or update cached summary counts if lazy).
  void addMessage(Message message) {
    if (_historyLoaded) {
      history.add(message);
    } else {
      recordLazyMessageMetadata(message);
    }
    lastActiveAt = DateTime.now();
  }

  /// Updates cached summary counts and metadata when appending to a lazy
  /// session whose full history has not been loaded yet.
  void recordLazyMessageMetadata(Message message) {
    if (message.isVisible) {
      _cachedMessageCount = (_cachedMessageCount ?? 0) + 1;
    }
    final usage = message.metadata['usage'];
    if (usage is Map) {
      _cachedInputTokens =
          (_cachedInputTokens ?? 0) + ((usage['input'] as num?)?.toInt() ?? 0);
      _cachedOutputTokens =
          (_cachedOutputTokens ?? 0) + ((usage['output'] as num?)?.toInt() ?? 0);
    }
    if (message.metadata.containsKey('agentId')) {
      final a = message.metadata['agentId'] as String?;
      if (a != null) agentId = a;
    }
    if (message.metadata.containsKey('agentName')) {
      agentName = message.metadata['agentName'] as String?;
    }
    if (message.content == 'session_config_update') {
      final rawModel = message.metadata['model'] as String?;
      model = (rawModel == null || rawModel == 'auto') ? null : rawModel;
      provider = message.metadata['provider'] as String?;
      final rawEffort = message.metadata['thinkingEffort'] as String?;
      thinkingEffort = (rawModel == null ||
              rawModel == 'auto' ||
              rawEffort == null ||
              rawEffort.trim().isEmpty ||
              rawEffort.trim() == 'auto')
          ? null
          : rawEffort.trim();
      modelExplicit = message.metadata['modelExplicit'] == true;
    }
    if (message.metadata.containsKey('workspaceId')) {
      workspaceId = message.metadata['workspaceId'] as String?;
    }
    if (message.metadata.containsKey('workspaceName')) {
      workspaceName = message.metadata['workspaceName'] as String?;
    }
    if (message.metadata.containsKey('title')) {
      title = message.metadata['title'] as String?;
      if (message.metadata['manual'] == true) {
        isTitleManual = true;
      } else if (message.metadata['auto'] == true) {
        isTitleManual = false;
      }
    }
    if (message.metadata['manual'] == true &&
        message.content == 'session_rename' &&
        title != null) {
      isTitleManual = true;
    }
  }

  /// Get the last N messages.
  List<Message> lastMessages(int count) {
    if (count >= history.length) return List.unmodifiable(history);
    return List.unmodifiable(history.sublist(history.length - count));
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'agentId': agentId,
        if (agentName != null) 'agentName': agentName,
        'channelType': channelType,
        'peerId': peerId,
        if (groupId != null) 'groupId': groupId,
        if (model != null) 'model': model,
        if (provider != null) 'provider': provider,
        if (thinkingEffort != null) 'thinkingEffort': thinkingEffort,
        if (modelExplicit) 'modelExplicit': true,
        if (workspaceId != null) 'workspaceId': workspaceId,
        if (workspaceName != null) 'workspaceName': workspaceName,
        if (title != null) 'title': title,
        if (isTitleManual) 'isTitleManual': true,
        if (approvedHitlSkills.isNotEmpty)
          'approvedHitlSkills': approvedHitlSkills.values
              .map((a) => a.toJson())
              .toList(),
        'type': type.name,
        'history': history.map((m) => m.toJson()).toList(),
        'createdAt': createdAt.toIso8601String(),
        'lastActiveAt': lastActiveAt.toIso8601String(),
        'inputTokens': inputTokens,
        'outputTokens': outputTokens,
      };

  /// Convert to summary (without full history) for listing.
  Map<String, dynamic> toSummary() => {
        'id': id,
        'agentId': agentId,
        if (agentName != null) 'agentName': agentName,
        'channelType': channelType,
        'peerId': peerId,
        if (model != null) 'model': model,
        if (provider != null) 'provider': provider,
        if (thinkingEffort != null) 'thinkingEffort': thinkingEffort,
        if (modelExplicit) 'modelExplicit': true,
        if (workspaceId != null) 'workspaceId': workspaceId,
        if (workspaceName != null) 'workspaceName': workspaceName,
        if (title != null) 'title': title,
        if (isTitleManual) 'isTitleManual': true,
        if (approvedHitlSkills.isNotEmpty)
          'approvedHitlSkills': approvedHitlSkills.values
              .map((a) => a.toUiSummaryJson())
              .toList(),
        'type': type.name,
        'messageCount': visibleMessageCount,
        'lastActiveAt': lastActiveAt.toIso8601String(),
        'inputTokens': inputTokens,
        'outputTokens': outputTokens,
      };

  /// Compact persistent summary stored under `__meta__:<sessionId>`.
  Map<String, dynamic> toMetaSummaryJson({
    int? nextSeq,
    int? legacyCount,
  }) =>
      {
        'id': id,
        'agentId': agentId,
        if (agentName != null) 'agentName': agentName,
        'channelType': channelType,
        'peerId': peerId,
        if (groupId != null) 'groupId': groupId,
        if (model != null) 'model': model,
        if (provider != null) 'provider': provider,
        if (thinkingEffort != null) 'thinkingEffort': thinkingEffort,
        if (modelExplicit) 'modelExplicit': true,
        if (workspaceId != null) 'workspaceId': workspaceId,
        if (workspaceName != null) 'workspaceName': workspaceName,
        if (title != null) 'title': title,
        if (isTitleManual) 'isTitleManual': true,
        if (approvedHitlSkills.isNotEmpty)
          'approvedHitlSkills': approvedHitlSkills.values
              .map((a) => a.toJson())
              .toList(),
        'type': type.name,
        'messageCount': visibleMessageCount,
        'inputTokens': inputTokens,
        'outputTokens': outputTokens,
        'createdAt': createdAt.toIso8601String(),
        'lastActiveAt': lastActiveAt.toIso8601String(),
        if (nextSeq != null) 'nextSeq': nextSeq,
        if (legacyCount != null) 'legacyCount': legacyCount,
      };

  /// Reconstructs a lazy-loaded [Session] from its `__meta__:<id>` summary
  /// without decrypting or reading its transcript messages.
  factory Session.fromMetaSummaryJson(String id, Map<String, dynamic> json) {
    return Session(
      id: id,
      agentId: (json['agentId'] as String?) ?? 'default',
      agentName: json['agentName'] as String?,
      channelType: (json['channelType'] as String?) ?? 'gateway',
      peerId: (json['peerId'] as String?) ?? 'unknown',
      groupId: json['groupId'] as String?,
      model: json['model'] as String?,
      provider: json['provider'] as String?,
      thinkingEffort: json['thinkingEffort'] as String?,
      modelExplicit: json['modelExplicit'] == true,
      workspaceId: json['workspaceId'] as String?,
      workspaceName: json['workspaceName'] as String?,
      title: json['title'] as String?,
      isTitleManual: json['isTitleManual'] == true,
      approvedHitlSkills: _parseApprovedSkills(json['approvedHitlSkills']),
      type: SessionType.values.firstWhere(
        (t) => t.name == (json['type'] as String?),
        orElse: () => SessionType.main,
      ),
      historyLoaded: false,
      cachedMessageCount: (json['messageCount'] as num?)?.toInt() ?? 0,
      cachedInputTokens: (json['inputTokens'] as num?)?.toInt() ?? 0,
      cachedOutputTokens: (json['outputTokens'] as num?)?.toInt() ?? 0,
      createdAt: json['createdAt'] != null
          ? DateTime.tryParse(json['createdAt'] as String)
          : null,
      lastActiveAt: json['lastActiveAt'] != null
          ? DateTime.tryParse(json['lastActiveAt'] as String)
          : null,
    );
  }

  int get inputTokens {
    if (!_historyLoaded) return _cachedInputTokens ?? 0;
    int total = 0;
    for (final m in history) {
      if (m.metadata.containsKey('usage')) {
        final usage = m.metadata['usage'];
        if (usage is Map) {
          total += (usage['input'] as num?)?.toInt() ?? 0;
        }
      }
    }
    return total;
  }

  int get outputTokens {
    if (!_historyLoaded) return _cachedOutputTokens ?? 0;
    int total = 0;
    for (final m in history) {
      if (m.metadata.containsKey('usage')) {
        final usage = m.metadata['usage'];
        if (usage is Map) {
          total += (usage['output'] as num?)?.toInt() ?? 0;
        }
      }
    }
    return total;
  }

  static Map<String, SessionSkillApproval> _parseApprovedSkills(dynamic raw) {
    final result = <String, SessionSkillApproval>{};
    if (raw is List) {
      for (final item in raw) {
        if (item is Map) {
          final approval =
              SessionSkillApproval.fromJson(item.cast<String, dynamic>());
          if (approval.skillSlug.isNotEmpty) {
            result[approval.skillSlug] = approval;
          }
        }
      }
    }
    return result;
  }
}
