class ChatSession {


  ChatSession({
    required this.id,
    this.title,
    this.isTitleManual = false,
    this.model,
    this.provider,
    required this.messageCount,
    this.agentName,
    this.agentId,
    this.channelType,
    this.createdAt,
    this.lastActiveAt,
    this.inputTokens = 0,
    this.outputTokens = 0,
  });


  factory ChatSession.fromJson(Map<String, dynamic> json) {
    return ChatSession(
      id: json['id'] as String,
      title: json['title'] as String?,
      isTitleManual: json['isTitleManual'] as bool? ?? false,
      model: json['model'] as String?,
      provider: json['provider'] as String?,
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
    );

  }
  final String id;
  final String? title;
  final bool isTitleManual;
  final String? model;
  final String? provider;
  final int messageCount;
  final String? agentName;
  final String? agentId;
  final String? channelType;
  final DateTime? createdAt;
  final DateTime? lastActiveAt;


  final int inputTokens;
  final int outputTokens;

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'isTitleManual': isTitleManual,
      'model': model,
      'provider': provider,
      'messageCount': messageCount,
      'agentName': agentName,
      'agentId': agentId,
      'channelType': channelType,
      'createdAt': createdAt?.toIso8601String(),
      'lastActiveAt': lastActiveAt?.toIso8601String(),
      'inputTokens': inputTokens,
      'outputTokens': outputTokens,
    };

  }

  dynamic operator [](String key) {
    switch (key) {
      case 'id': return id;
      case 'title': return title;
      case 'isTitleManual': return isTitleManual;
      case 'model': return model;
      case 'provider': return provider;
      case 'messageCount': return messageCount;
      case 'agentName': return agentName;
      case 'agentId': return agentId;
      case 'channelType': return channelType;
      case 'createdAt': return createdAt;
      case 'lastActiveAt': return lastActiveAt;
      case 'inputTokens': return inputTokens;
      case 'outputTokens': return outputTokens;
      default: return null;

    }
  }
}
