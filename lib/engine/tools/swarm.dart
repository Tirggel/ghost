// Ghost — Swarm Tools for Live Board Coordination (Pure Dart).

import 'dart:convert';

import '../swarm/swarm_manager.dart';
import '../swarm/swarm_models.dart';
import 'registry.dart';

class SwarmTools {
  static void registerAll(ToolRegistry registry, SwarmManager swarmManager) {
    registry.register(SwarmPostTool(swarmManager));
    registry.register(SwarmReadTool(swarmManager));
    registry.register(SwarmSetTitleTool(swarmManager));
    registry.register(SwarmAddWorkerTool(swarmManager));
  }
}

String? _resolveSwarmId(Map<String, dynamic> input, ToolContext context) {
  final explicit = (input['swarmId'] as String?)?.trim() ?? '';
  if (explicit.isNotEmpty) return explicit;
  // Session ID format: `swarm_<swarmId>_<memberName>`
  if (context.sessionId.startsWith('swarm_')) {
    final rest = context.sessionId.substring('swarm_'.length);
    final match = RegExp(r'^(sw_\d+)_').firstMatch(rest);
    if (match != null) return match.group(1);
  }
  return null;
}

class SwarmPostTool extends Tool {
  SwarmPostTool(this.swarmManager);
  final SwarmManager swarmManager;

  @override
  String get name => 'swarm_post';

  @override
  String get description =>
      'Post a structured update, brief, or finding to the shared Swarm Board '
      '(supports @mentions and topic channels like general, design, verification, ops).';

  @override
  Map<String, dynamic> get inputSchema => {
        'type': 'object',
        'properties': {
          'swarmId': {'type': 'string', 'description': 'Swarm ID (optional inside swarm sessions).'},
          'content': {'type': 'string', 'description': 'Message body (may include @member mentions).'},
          'channel': {
            'type': 'string',
            'description': 'Board channel (default: "general").',
          },
          'kind': {
            'type': 'string',
            'enum': ['brief', 'update', 'finding', 'verdict'],
          },
          'senderName': {'type': 'string'},
        },
        'required': ['content'],
      };

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> input,
    ToolContext context,
  ) async {
    final swarmId = _resolveSwarmId(input, context);
    if (swarmId == null) {
      return const ToolResult.error('Parameter "swarmId" is required outside swarm sessions.');
    }
    final content = (input['content'] as String? ?? '').trim();
    if (content.isEmpty) {
      return const ToolResult.error('Parameter "content" is required.');
    }
    final channel = (input['channel'] as String? ?? 'general').trim();
    final rawKind = (input['kind'] as String? ?? 'update').trim();
    final kind = SwarmMessageKind.values.firstWhere(
      (k) => k.name == rawKind,
      orElse: () => SwarmMessageKind.update,
    );
    final sender = (input['senderName'] as String?)?.trim().isNotEmpty == true
        ? (input['senderName'] as String).trim()
        : (context.sessionId.contains('_')
            ? context.sessionId.split('_').last
            : 'coordinator');

    final msg = await swarmManager.postMemberMessage(
      swarmId,
      senderName: sender,
      content: content,
      channel: channel.isEmpty ? 'general' : channel,
      kind: kind,
    );
    if (msg == null) {
      return ToolResult.error('Swarm "$swarmId" not found.');
    }
    return ToolResult(output: jsonEncode(msg.toJson()));
  }
}

class SwarmReadTool extends Tool {
  SwarmReadTool(this.swarmManager);
  final SwarmManager swarmManager;

  @override
  String get name => 'swarm_read';

  @override
  String get description =>
      'Read messages and roster status from a Swarm Board (filterable by channel and sinceSeq).';

  @override
  Map<String, dynamic> get inputSchema => {
        'type': 'object',
        'properties': {
          'swarmId': {'type': 'string'},
          'channel': {'type': 'string'},
          'sinceSeq': {'type': 'integer'},
        },
      };

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> input,
    ToolContext context,
  ) async {
    final swarmId = _resolveSwarmId(input, context);
    if (swarmId == null) {
      return const ToolResult.error('Parameter "swarmId" is required outside swarm sessions.');
    }
    final sinceSeq = (input['sinceSeq'] as num?)?.toInt() ?? 0;
    final channel = (input['channel'] as String?)?.trim();
    final snapshot = swarmManager.readBoardSnapshot(
      swarmId,
      sinceSeq: sinceSeq,
      channel: channel?.isNotEmpty == true ? channel : null,
    );
    if (snapshot == null) {
      return ToolResult.error('Swarm "$swarmId" not found.');
    }
    return ToolResult(output: jsonEncode(snapshot));
  }
}

class SwarmSetTitleTool extends Tool {
  SwarmSetTitleTool(this.swarmManager);
  final SwarmManager swarmManager;

  @override
  String get name => 'swarm_set_title';

  @override
  String get description => 'Rename an active Swarm Board run.';

  @override
  Map<String, dynamic> get inputSchema => {
        'type': 'object',
        'properties': {
          'swarmId': {'type': 'string'},
          'title': {'type': 'string'},
        },
        'required': ['title'],
      };

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> input,
    ToolContext context,
  ) async {
    final swarmId = _resolveSwarmId(input, context);
    if (swarmId == null) {
      return const ToolResult.error('Parameter "swarmId" is required.');
    }
    final title = (input['title'] as String? ?? '').trim();
    if (title.isEmpty) {
      return const ToolResult.error('Parameter "title" is required.');
    }
    final ok = await swarmManager.setSwarmTitle(swarmId, title);
    if (!ok) return ToolResult.error('Swarm "$swarmId" not found.');
    return ToolResult(output: jsonEncode({'status': 'ok', 'title': title}));
  }
}

class SwarmAddWorkerTool extends Tool {
  SwarmAddWorkerTool(this.swarmManager);
  final SwarmManager swarmManager;

  @override
  String get name => 'swarm_add_worker';

  @override
  String get description =>
      'Add a dynamically scoped worker slice to an active Swarm Board run.';

  @override
  Map<String, dynamic> get inputSchema => {
        'type': 'object',
        'properties': {
          'swarmId': {'type': 'string'},
          'specialty': {'type': 'string'},
          'slice': {'type': 'string'},
          'domain': {'type': 'string'},
        },
        'required': ['specialty', 'slice'],
      };

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> input,
    ToolContext context,
  ) async {
    final swarmId = _resolveSwarmId(input, context);
    if (swarmId == null) {
      return const ToolResult.error('Parameter "swarmId" is required.');
    }
    final specialty = (input['specialty'] as String? ?? '').trim();
    final slice = (input['slice'] as String? ?? '').trim();
    final domain = (input['domain'] as String? ?? 'coding').trim();
    if (specialty.isEmpty || slice.isEmpty) {
      return const ToolResult.error('Parameters "specialty" and "slice" are required.');
    }
    final member = await swarmManager.addDynamicWorker(
      swarmId,
      specialty: specialty,
      slice: slice,
      domain: domain,
    );
    if (member == null) {
      return ToolResult.error('Could not add worker to swarm "$swarmId".');
    }
    return ToolResult(output: jsonEncode(member.toJson()));
  }
}
