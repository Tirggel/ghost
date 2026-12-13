class SessionSkillApprovalInfo {
  const SessionSkillApprovalInfo({
    required this.slug,
    required this.name,
    this.approvedAt,
  });

  factory SessionSkillApprovalInfo.fromJson(Map<String, dynamic> json) {
    final slug = (json['slug'] ?? json['skillSlug'] ?? '').toString();
    final name = (json['name'] ?? json['skillName'] ?? slug).toString();
    return SessionSkillApprovalInfo(
      slug: slug,
      name: name.isNotEmpty ? name : slug,
      approvedAt: json['approvedAt'] != null
          ? DateTime.tryParse(json['approvedAt'].toString())
          : null,
    );
  }

  final String slug;
  final String name;
  final DateTime? approvedAt;

  Map<String, dynamic> toJson() => {
        'slug': slug,
        'name': name,
        if (approvedAt != null) 'approvedAt': approvedAt!.toIso8601String(),
      };
}

class ChatSession {
  ChatSession({
    required this.id,
    this.title,
    this.isTitleManual = false,
    this.model,
    this.provider,
    this.thinkingEffort,
    this.workspaceId,
    this.workspaceName,
    required this.messageCount,
    this.agentName,
    this.agentId,
    this.channelType,
    this.createdAt,
    this.lastActiveAt,
    this.inputTokens = 0,
    this.outputTokens = 0,
    this.approvedHitlSkills = const [],
  });

  factory ChatSession.fromJson(Map<String, dynamic> json) {
    return ChatSession(
      id: json['id'] as String,
      title: json['title'] as String?,
      isTitleManual: json['isTitleManual'] as bool? ?? false,
      model: json['model'] as String?,
      provider: json['provider'] as String?,
      thinkingEffort: json['thinkingEffort'] as String?,
      workspaceId: json['workspaceId'] as String?,
      workspaceName: json['workspaceName'] as String?,
      messageCount: json['messageCount'] as int? ?? 0,
      agentName: json['agentName'] as String?,
      agentId: json['agentId'] as String?,
      channelType: json['channelType'] as String?,
      createdAt: json['createdAt'] != null
          ? DateTime.tryParse(json['createdAt'] as String)
          : null,
      lastActiveAt: json['lastActiveAt'] != null
          ? DateTime.tryParse(json['lastActiveAt'] as String)
          : null,
      inputTokens: json['inputTokens'] as int? ?? 0,
      outputTokens: json['outputTokens'] as int? ?? 0,
      approvedHitlSkills: parseApprovedSkills(json['approvedHitlSkills']),
    );
  }

  static List<SessionSkillApprovalInfo> parseApprovedSkills(dynamic raw) {
    if (raw is! List) return const [];
    final out = <SessionSkillApprovalInfo>[];
    for (final item in raw) {
      if (item is Map) {
        final parsed =
            SessionSkillApprovalInfo.fromJson(item.cast<String, dynamic>());
        if (parsed.slug.isNotEmpty) {
          out.add(parsed);
        }
      }
    }
    return out;
  }

  final String id;
  final String? title;
  final bool isTitleManual;
  final String? model;
  final String? provider;
  final String? thinkingEffort;
  final String? workspaceId;
  final String? workspaceName;
  final int messageCount;
  final String? agentName;
  final String? agentId;
  final String? channelType;
  final DateTime? createdAt;
  final DateTime? lastActiveAt;
  final int inputTokens;
  final int outputTokens;
  final List<SessionSkillApprovalInfo> approvedHitlSkills;

  ChatSession copyWith({
    String? id,
    String? title,
    bool? isTitleManual,
    String? model,
    String? provider,
    String? thinkingEffort,
    bool clearThinkingEffort = false,
    String? workspaceId,
    String? workspaceName,
    int? messageCount,
    String? agentName,
    String? agentId,
    String? channelType,
    DateTime? createdAt,
    DateTime? lastActiveAt,
    int? inputTokens,
    int? outputTokens,
    List<SessionSkillApprovalInfo>? approvedHitlSkills,
  }) {
    return ChatSession(
      id: id ?? this.id,
      title: title ?? this.title,
      isTitleManual: isTitleManual ?? this.isTitleManual,
      model: model ?? this.model,
      provider: provider ?? this.provider,
      thinkingEffort: clearThinkingEffort
          ? null
          : (thinkingEffort ?? this.thinkingEffort),
      workspaceId: workspaceId ?? this.workspaceId,
      workspaceName: workspaceName ?? this.workspaceName,
      messageCount: messageCount ?? this.messageCount,
      agentName: agentName ?? this.agentName,
      agentId: agentId ?? this.agentId,
      channelType: channelType ?? this.channelType,
      createdAt: createdAt ?? this.createdAt,
      lastActiveAt: lastActiveAt ?? this.lastActiveAt,
      inputTokens: inputTokens ?? this.inputTokens,
      outputTokens: outputTokens ?? this.outputTokens,
      approvedHitlSkills: approvedHitlSkills ?? this.approvedHitlSkills,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'isTitleManual': isTitleManual,
      'model': model,
      'provider': provider,
      if (thinkingEffort != null) 'thinkingEffort': thinkingEffort,
      if (workspaceId != null) 'workspaceId': workspaceId,
      if (workspaceName != null) 'workspaceName': workspaceName,
      'messageCount': messageCount,
      'agentName': agentName,
      'agentId': agentId,
      'channelType': channelType,
      'createdAt': createdAt?.toIso8601String(),
      'lastActiveAt': lastActiveAt?.toIso8601String(),
      'inputTokens': inputTokens,
      'outputTokens': outputTokens,
      if (approvedHitlSkills.isNotEmpty)
        'approvedHitlSkills':
            approvedHitlSkills.map((s) => s.toJson()).toList(),
    };
  }

  dynamic operator [](String key) {
    switch (key) {
      case 'id':
        return id;
      case 'title':
        return title;
      case 'isTitleManual':
        return isTitleManual;
      case 'model':
        return model;
      case 'provider':
        return provider;
      case 'thinkingEffort':
        return thinkingEffort;
      case 'workspaceId':
        return workspaceId;
      case 'workspaceName':
        return workspaceName;
      case 'messageCount':
        return messageCount;
      case 'agentName':
        return agentName;
      case 'agentId':
        return agentId;
      case 'channelType':
        return channelType;
      case 'createdAt':
        return createdAt;
      case 'lastActiveAt':
        return lastActiveAt;
      case 'inputTokens':
        return inputTokens;
      case 'outputTokens':
        return outputTokens;
      case 'approvedHitlSkills':
        return approvedHitlSkills;
      default:
        return null;
    }
  }
}
