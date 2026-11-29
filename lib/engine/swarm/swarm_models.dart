// Ghost — Swarm Engine Data Models (Pure Dart, no Flutter/dart:ui).

/// Lifecycle status of a Swarm run.
enum SwarmStatus {
  planning,
  running,
  verifying,
  completed,
  failed,
  cancelled,
}

/// Role of a member on the Swarm Board.
enum SwarmMemberRole {
  coordinator,
  worker,
  verifier,
}

/// Live execution state of a Swarm member.
enum SwarmMemberState {
  waiting,
  working,
  done,
  failed,
  cancelled,
}

/// Category of a message posted to the shared Swarm Board.
enum SwarmMessageKind {
  brief,
  update,
  finding,
  verdict,
  userSteering,
  system,
}

/// A single participant (coordinator, worker, or verifier) in a Swarm.
class SwarmMember {
  SwarmMember({
    required this.id,
    required this.name,
    required this.role,
    required this.agentId,
    required this.agentName,
    this.specialty = '',
    this.assignedSlice = '',
    this.state = SwarmMemberState.waiting,
    this.sessionId = '',
    this.outputSummary = '',
  });

  final String id;
  final String name;
  final SwarmMemberRole role;
  final String agentId;
  final String agentName;
  final String specialty;
  final String assignedSlice;
  SwarmMemberState state;
  String sessionId;
  String outputSummary;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'role': role.name,
        'agentId': agentId,
        'agentName': agentName,
        'specialty': specialty,
        'assignedSlice': assignedSlice,
        'state': state.name,
        'sessionId': sessionId,
        'outputSummary': outputSummary,
      };

  factory SwarmMember.fromJson(Map<String, dynamic> json) {
    return SwarmMember(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      role: SwarmMemberRole.values.firstWhere(
        (r) => r.name == json['role'],
        orElse: () => SwarmMemberRole.worker,
      ),
      agentId: json['agentId'] as String? ?? 'default-agent',
      agentName: json['agentName'] as String? ?? 'Ghost',
      specialty: json['specialty'] as String? ?? '',
      assignedSlice: json['assignedSlice'] as String? ?? '',
      state: SwarmMemberState.values.firstWhere(
        (s) => s.name == json['state'],
        orElse: () => SwarmMemberState.waiting,
      ),
      sessionId: json['sessionId'] as String? ?? '',
      outputSummary: json['outputSummary'] as String? ?? '',
    );
  }
}

/// A message posted on the shared Swarm Board.
class SwarmBoardMessage {
  const SwarmBoardMessage({
    required this.id,
    required this.senderName,
    required this.senderRole,
    required this.content,
    required this.kind,
    required this.timestamp,
    this.mentions = const [],
  });

  final String id;
  final String senderName;
  final SwarmMemberRole senderRole;
  final String content;
  final SwarmMessageKind kind;
  final DateTime timestamp;
  final List<String> mentions;

  Map<String, dynamic> toJson() => {
        'id': id,
        'senderName': senderName,
        'senderRole': senderRole.name,
        'content': content,
        'kind': kind.name,
        'timestamp': timestamp.toIso8601String(),
        'mentions': mentions,
      };

  factory SwarmBoardMessage.fromJson(Map<String, dynamic> json) {
    return SwarmBoardMessage(
      id: json['id'] as String? ?? '',
      senderName: json['senderName'] as String? ?? 'system',
      senderRole: SwarmMemberRole.values.firstWhere(
        (r) => r.name == json['senderRole'],
        orElse: () => SwarmMemberRole.coordinator,
      ),
      content: json['content'] as String? ?? '',
      kind: SwarmMessageKind.values.firstWhere(
        (k) => k.name == json['kind'],
        orElse: () => SwarmMessageKind.update,
      ),
      timestamp: DateTime.tryParse(json['timestamp'] as String? ?? '') ??
          DateTime.now(),
      mentions: (json['mentions'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
    );
  }
}

/// Full state of a Swarm execution and its shared Board.
class SwarmRun {
  SwarmRun({
    required this.id,
    required this.title,
    required this.goal,
    required this.coordinatorSessionId,
    required this.createdAt,
    required this.updatedAt,
    this.status = SwarmStatus.planning,
    List<SwarmMember>? members,
    List<SwarmBoardMessage>? messages,
    this.finalSummary = '',
  })  : members = members ?? [],
        messages = messages ?? [];

  final String id;
  String title;
  final String goal;
  final String coordinatorSessionId;
  final DateTime createdAt;
  DateTime updatedAt;
  SwarmStatus status;
  final List<SwarmMember> members;
  final List<SwarmBoardMessage> messages;
  String finalSummary;

  bool get isActive =>
      status == SwarmStatus.planning ||
      status == SwarmStatus.running ||
      status == SwarmStatus.verifying;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'goal': goal,
        'coordinatorSessionId': coordinatorSessionId,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'status': status.name,
        'members': members.map((m) => m.toJson()).toList(),
        'messages': messages.map((m) => m.toJson()).toList(),
        'finalSummary': finalSummary,
      };

  factory SwarmRun.fromJson(Map<String, dynamic> json) {
    return SwarmRun(
      id: json['id'] as String? ?? '',
      title: json['title'] as String? ?? '',
      goal: json['goal'] as String? ?? '',
      coordinatorSessionId: json['coordinatorSessionId'] as String? ?? '',
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
          DateTime.now(),
      status: SwarmStatus.values.firstWhere(
        (s) => s.name == json['status'],
        orElse: () => SwarmStatus.completed,
      ),
      members: (json['members'] as List<dynamic>?)
              ?.map((m) => SwarmMember.fromJson(m as Map<String, dynamic>))
              .toList() ??
          [],
      messages: (json['messages'] as List<dynamic>?)
              ?.map(
                  (m) => SwarmBoardMessage.fromJson(m as Map<String, dynamic>))
              .toList() ??
          [],
      finalSummary: json['finalSummary'] as String? ?? '',
    );
  }
}
