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
  monitor,
  narrator,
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

/// Structured urgency kinds for the Overview attention strip.
enum SwarmAttentionKind {
  decision,
  failure,
  review,
  stuck,
  quota,
  error,
  fyi,
}

/// Structured attention entry rendered in the Swarm Board Overview tab.
class SwarmAttentionItem {
  const SwarmAttentionItem({
    required this.id,
    required this.kind,
    required this.severity,
    required this.title,
    this.why = '',
    this.memberName = '',
    this.seq,
  });

  final String id;
  final SwarmAttentionKind kind;

  /// `'high'`, `'med'`, or `'low'`.
  final String severity;
  final String title;
  final String why;
  final String memberName;
  final int? seq;

  int get priorityRank => switch (kind) {
        SwarmAttentionKind.decision => 0,
        SwarmAttentionKind.failure => 1,
        SwarmAttentionKind.review => 2,
        SwarmAttentionKind.stuck => 3,
        SwarmAttentionKind.quota => 4,
        SwarmAttentionKind.error => 5,
        SwarmAttentionKind.fyi => 6,
      };

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind.name,
        'severity': severity,
        'title': title,
        'why': why,
        'memberName': memberName,
        if (seq != null) 'seq': seq,
      };

  factory SwarmAttentionItem.fromJson(Map<String, dynamic> json) {
    final rawSev = (json['severity'] as String? ?? 'med').toLowerCase();
    final sev =
        (rawSev == 'high' || rawSev == 'med' || rawSev == 'low') ? rawSev : 'med';
    return SwarmAttentionItem(
      id: (json['id'] as String? ?? '').trim(),
      kind: SwarmAttentionKind.values.firstWhere(
        (k) => k.name == json['kind'],
        orElse: () => SwarmAttentionKind.fyi,
      ),
      severity: sev,
      title: (json['title'] as String? ?? '').trim(),
      why: (json['why'] as String? ?? '').trim(),
      memberName: (json['memberName'] as String? ?? '').trim(),
      seq: (json['seq'] as num?)?.toInt(),
    );
  }
}

/// Workstream progress row in the Overview tab.
class SwarmWorkstream {
  const SwarmWorkstream({
    required this.id,
    required this.title,
    required this.owners,
    required this.state,
    this.note = '',
  });

  final String id;
  final String title;
  final List<String> owners;

  /// `'queued'`, `'active'`, `'blocked'`, `'review'`, `'done'`, or `'failed'`.
  final String state;
  final String note;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'owners': owners,
        'state': state,
        'note': note,
      };

  factory SwarmWorkstream.fromJson(Map<String, dynamic> json) {
    const allowedStates = {
      'queued',
      'active',
      'blocked',
      'review',
      'done',
      'failed',
    };
    final rawState = (json['state'] as String? ?? 'queued').toLowerCase();
    return SwarmWorkstream(
      id: json['id'] as String? ?? '',
      title: json['title'] as String? ?? '',
      owners: (json['owners'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      state: allowedStates.contains(rawState) ? rawState : 'queued',
      note: json['note'] as String? ?? '',
    );
  }
}

/// Structured Swarm Board Overview snapshot (sanitized pure-Dart alternative
/// to untrusted free-form HTML).
class SwarmOverview {
  const SwarmOverview({
    this.headline = '',
    this.phaseLabel = '',
    this.phaseIndex = 0,
    this.phaseTotal = 3,
    this.asOfSeq = 0,
    this.updatedAt,
    this.attention = const [],
    this.workstreams = const [],
    this.milestones = const [],
    this.risks = const [],
    this.feedbackAckText = '',
    this.feedbackAckSeq = 0,
  });

  final String headline;
  final String phaseLabel;
  final int phaseIndex;
  final int phaseTotal;
  final int asOfSeq;
  final DateTime? updatedAt;
  final List<SwarmAttentionItem> attention;
  final List<SwarmWorkstream> workstreams;
  final List<String> milestones;
  final List<String> risks;
  final String feedbackAckText;
  final int feedbackAckSeq;

  List<SwarmAttentionItem> get sortedAttention {
    final copy = List<SwarmAttentionItem>.from(attention)
      ..sort((a, b) => a.priorityRank.compareTo(b.priorityRank));
    return copy;
  }

  SwarmOverview copyWith({
    String? headline,
    String? phaseLabel,
    int? phaseIndex,
    int? phaseTotal,
    int? asOfSeq,
    DateTime? updatedAt,
    List<SwarmAttentionItem>? attention,
    List<SwarmWorkstream>? workstreams,
    List<String>? milestones,
    List<String>? risks,
    String? feedbackAckText,
    int? feedbackAckSeq,
  }) {
    return SwarmOverview(
      headline: headline ?? this.headline,
      phaseLabel: phaseLabel ?? this.phaseLabel,
      phaseIndex: phaseIndex ?? this.phaseIndex,
      phaseTotal: phaseTotal ?? this.phaseTotal,
      asOfSeq: asOfSeq ?? this.asOfSeq,
      updatedAt: updatedAt ?? this.updatedAt,
      attention: attention ?? this.attention,
      workstreams: workstreams ?? this.workstreams,
      milestones: milestones ?? this.milestones,
      risks: risks ?? this.risks,
      feedbackAckText: feedbackAckText ?? this.feedbackAckText,
      feedbackAckSeq: feedbackAckSeq ?? this.feedbackAckSeq,
    );
  }

  Map<String, dynamic> toJson() => {
        'headline': headline,
        'phaseLabel': phaseLabel,
        'phaseIndex': phaseIndex,
        'phaseTotal': phaseTotal,
        'asOfSeq': asOfSeq,
        if (updatedAt != null) 'updatedAt': updatedAt!.toIso8601String(),
        'attention': attention.map((a) => a.toJson()).toList(),
        'workstreams': workstreams.map((w) => w.toJson()).toList(),
        'milestones': milestones,
        'risks': risks,
        'feedbackAckText': feedbackAckText,
        'feedbackAckSeq': feedbackAckSeq,
      };

  factory SwarmOverview.fromJson(Map<String, dynamic> json) {
    return SwarmOverview(
      headline: (json['headline'] as String? ?? '').trim(),
      phaseLabel: (json['phaseLabel'] as String? ?? '').trim(),
      phaseIndex: (json['phaseIndex'] as num?)?.toInt() ?? 0,
      phaseTotal: ((json['phaseTotal'] as num?)?.toInt() ?? 3).clamp(1, 10),
      asOfSeq: (json['asOfSeq'] as num?)?.toInt() ?? 0,
      updatedAt: json['updatedAt'] != null
          ? DateTime.tryParse(json['updatedAt'].toString())
          : null,
      attention: (json['attention'] as List<dynamic>?)
              ?.whereType<Map>()
              .map((a) => SwarmAttentionItem.fromJson(Map<String, dynamic>.from(a)))
              .take(20)
              .toList() ??
          const [],
      workstreams: (json['workstreams'] as List<dynamic>?)
              ?.whereType<Map>()
              .map((w) => SwarmWorkstream.fromJson(Map<String, dynamic>.from(w)))
              .take(20)
              .toList() ??
          const [],
      milestones: (json['milestones'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .take(20)
              .toList() ??
          const [],
      risks: (json['risks'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .take(20)
              .toList() ??
          const [],
      feedbackAckText: (json['feedbackAckText'] as String? ?? '').trim(),
      feedbackAckSeq: (json['feedbackAckSeq'] as num?)?.toInt() ?? 0,
    );
  }
}

/// A single participant (coordinator, worker, verifier, monitor, or narrator)
/// in a Swarm.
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
    this.lastActivity = '',
    this.lastReadSeq = 0,
    this.lastHeartbeatAt,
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
  String lastActivity;
  int lastReadSeq;
  DateTime? lastHeartbeatAt;

  /// Auxiliary role members excluded from task-worker counts and hive graph.
  bool get isAuxiliaryRole =>
      role == SwarmMemberRole.monitor || role == SwarmMemberRole.narrator;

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
        'lastActivity': lastActivity,
        'lastReadSeq': lastReadSeq,
        if (lastHeartbeatAt != null)
          'lastHeartbeatAt': lastHeartbeatAt!.toIso8601String(),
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
      lastActivity: json['lastActivity'] as String? ?? '',
      lastReadSeq: (json['lastReadSeq'] as num?)?.toInt() ?? 0,
      lastHeartbeatAt: json['lastHeartbeatAt'] != null
          ? DateTime.tryParse(json['lastHeartbeatAt'].toString())
          : null,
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
    this.channel = 'general',
    this.seq = 0,
  });

  final String id;
  final String senderName;
  final SwarmMemberRole senderRole;
  final String content;
  final SwarmMessageKind kind;
  final DateTime timestamp;
  final List<String> mentions;
  final String channel;
  final int seq;

  Map<String, dynamic> toJson() => {
        'id': id,
        'senderName': senderName,
        'senderRole': senderRole.name,
        'content': content,
        'kind': kind.name,
        'timestamp': timestamp.toIso8601String(),
        'mentions': mentions,
        'channel': channel,
        'seq': seq,
      };

  factory SwarmBoardMessage.fromJson(Map<String, dynamic> json) {
    final rawChannel = (json['channel'] as String? ?? '').trim();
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
      channel: rawChannel.isEmpty ? 'general' : rawChannel,
      seq: (json['seq'] as num?)?.toInt() ?? 0,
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
    this.overview = const SwarmOverview(),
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
  SwarmOverview overview;

  bool get isActive =>
      status == SwarmStatus.planning ||
      status == SwarmStatus.running ||
      status == SwarmStatus.verifying;

  int get headSeq => messages.isEmpty ? 0 : messages.last.seq;

  /// Distinct channels present on this board (always includes `'general'`).
  List<String> get channels {
    final set = <String>{'general'};
    for (final m in messages) {
      if (m.channel.isNotEmpty) set.add(m.channel);
    }
    return set.toList()..sort();
  }

  /// Task workers (excludes auxiliary `monitor` and `narrator` roles).
  List<SwarmMember> get taskWorkers =>
      members.where((m) => m.role == SwarmMemberRole.worker).toList();

  /// Computes unread post count for [member].
  int unreadCountFor(SwarmMember member) {
    final head = headSeq;
    if (head <= member.lastReadSeq) return 0;
    return head - member.lastReadSeq;
  }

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
        'overview': overview.toJson(),
      };

  factory SwarmRun.fromJson(Map<String, dynamic> json) {
    final rawMessages = (json['messages'] as List<dynamic>?)
            ?.map((m) => SwarmBoardMessage.fromJson(m as Map<String, dynamic>))
            .toList() ??
        <SwarmBoardMessage>[];
    // Backfill sequential `seq` for legacy persisted boards.
    final normalizedMessages = <SwarmBoardMessage>[];
    for (var i = 0; i < rawMessages.length; i++) {
      final m = rawMessages[i];
      normalizedMessages.add(
        m.seq > 0
            ? m
            : SwarmBoardMessage(
                id: m.id,
                senderName: m.senderName,
                senderRole: m.senderRole,
                content: m.content,
                kind: m.kind,
                timestamp: m.timestamp,
                mentions: m.mentions,
                channel: m.channel,
                seq: i + 1,
              ),
      );
    }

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
      messages: normalizedMessages,
      finalSummary: json['finalSummary'] as String? ?? '',
      overview: json['overview'] is Map
          ? SwarmOverview.fromJson(
              Map<String, dynamic>.from(json['overview'] as Map),
            )
          : const SwarmOverview(),
    );
  }
}
