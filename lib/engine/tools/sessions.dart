// Ghost — Session / Conversation Management Tools (Pure Dart).

import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../agent/slash_commands.dart';
import '../sessions/manager.dart';
import '../sessions/store.dart';
import 'registry.dart';

const _uuid = Uuid();

class SessionTools {
  static void registerAll(
    ToolRegistry registry,
    SessionStore store, {
    SessionManager? sessionManager,
  }) {
    registry.register(SessionsListTool(store, sessionManager: sessionManager));
    registry.register(SessionsHistoryTool(store));
    registry.register(SessionSearchTool(store, sessionManager: sessionManager));
    if (sessionManager != null) {
      registry.register(SessionCreateTool(sessionManager));
      registry.register(SessionRenameTool(sessionManager));
      registry.register(SessionDeleteTool(sessionManager));
    }
  }
}

class SessionsListTool extends Tool {
  SessionsListTool(this.store, {this.sessionManager});

  final SessionStore store;
  final SessionManager? sessionManager;

  @override
  String get name => 'sessions_list';

  @override
  String get description =>
      'List previous user conversation sessions with IDs, titles, timestamps, and snippets.';

  @override
  Map<String, dynamic> get inputSchema => {
        'type': 'object',
        'properties': {
          'includeInternal': {
            'type': 'boolean',
            'description':
                'If true, also include internal background sessions (auto_, cron_, swarm_, etc.).',
          },
          'limit': {
            'type': 'integer',
            'description': 'Maximum number of sessions to return (default 50).',
          },
        },
      };

  @override
  String getLogSummary(Map<String, dynamic> input) => 'Listing sessions...';

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> input,
    ToolContext context,
  ) async {
    final includeInternal = input['includeInternal'] as bool? ?? false;
    final limit = ((input['limit'] as num?)?.toInt() ?? 50).clamp(1, 200);
    final ids = await store.listSessionIds();
    final List<Map<String, dynamic>> sessions = [];

    for (final id in ids) {
      if (id == context.sessionId) continue;
      if (!includeInternal && SlashCommandParser.isInternalSessionId(id)) {
        continue;
      }

      final transcript = await store.loadTranscript(id);
      if (transcript.isNotEmpty) {
        final firstMsg = transcript.firstWhere(
          (m) => m.role == 'user',
          orElse: () => transcript.first,
        );
        String snippet = firstMsg.content;
        if (snippet.length > 80) snippet = '${snippet.substring(0, 80)}...';
        final memSession = sessionManager?.getSession(id);

        sessions.add({
          'id': id,
          if (memSession?.title != null && memSession!.title!.isNotEmpty)
            'title': memSession.title,
          'startedAt': transcript.first.timestamp.toIso8601String(),
          'messageCount': transcript.length,
          'first_user_message': snippet,
        });
        if (sessions.length >= limit) break;
      }
    }
    return ToolResult(output: jsonEncode(sessions));
  }
}

class SessionsHistoryTool extends Tool {
  SessionsHistoryTool(this.store);

  final SessionStore store;

  @override
  String get name => 'sessions_history';

  @override
  String get description =>
      'Get the chat history of a specific session by its ID.';

  @override
  Map<String, dynamic> get inputSchema => {
        'type': 'object',
        'properties': {
          'sessionId': {
            'type': 'string',
            'description': 'The ID of the session to fetch history for.',
          },
          'maxMessages': {
            'type': 'integer',
            'description': 'Optional. Number of recent messages to fetch.',
          },
        },
        'required': ['sessionId'],
      };

  @override
  String getLogSummary(Map<String, dynamic> input) =>
      input['sessionId']?.toString() ?? '';

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> input,
    ToolContext context,
  ) async {
    final sessionId = (input['sessionId'] as String?)?.trim();
    if (sessionId == null || sessionId.isEmpty) {
      return const ToolResult.error('sessionId is required');
    }
    final maxMessages = (input['maxMessages'] as num?)?.toInt();

    final transcript = maxMessages != null
        ? await store.loadLastMessages(sessionId, maxMessages)
        : await store.loadTranscript(sessionId);

    if (transcript.isEmpty) {
      return const ToolResult.error('Session not found or is empty.');
    }

    final history =
        transcript.map((m) => {'role': m.role, 'content': m.content}).toList();
    return ToolResult(output: jsonEncode(history));
  }
}

class SessionSearchTool extends Tool {
  SessionSearchTool(this.store, {this.sessionManager});

  final SessionStore store;
  final SessionManager? sessionManager;

  @override
  String get name => 'session_search';

  @override
  String get description =>
      'Search user conversation sessions by title or message content.';

  @override
  Map<String, dynamic> get inputSchema => {
        'type': 'object',
        'properties': {
          'query': {'type': 'string', 'description': 'Search query.'},
          'limit': {'type': 'integer', 'description': 'Max results (default 20).'},
        },
        'required': ['query'],
      };

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> input,
    ToolContext context,
  ) async {
    final query = (input['query'] as String? ?? '').trim();
    if (query.isEmpty) {
      return const ToolResult.error('Parameter "query" is required.');
    }
    final limit = ((input['limit'] as num?)?.toInt() ?? 20).clamp(1, 100);
    final qLower = query.toLowerCase();

    List<String> matchedIds;
    if (sessionManager != null) {
      matchedIds = await sessionManager!.searchSessions(query, limit: limit);
    } else {
      matchedIds = [];
      final ids = await store.listSessionIds();
      for (final id in ids) {
        if (SlashCommandParser.isInternalSessionId(id)) continue;
        final transcript = await store.loadTranscript(id);
        final hit = transcript.any(
          (m) => m.content.toLowerCase().contains(qLower),
        );
        if (hit) {
          matchedIds.add(id);
          if (matchedIds.length >= limit) break;
        }
      }
    }

    final filtered = matchedIds
        .where((id) => !SlashCommandParser.isInternalSessionId(id))
        .take(limit)
        .map((id) {
          final mem = sessionManager?.getSession(id);
          return {
            'id': id,
            if (mem?.title != null && mem!.title!.isNotEmpty)
              'title': mem.title,
          };
        })
        .toList();
    return ToolResult(output: jsonEncode(filtered));
  }
}

class SessionCreateTool extends Tool {
  SessionCreateTool(this.sessionManager);

  final SessionManager sessionManager;

  @override
  String get name => 'session_create';

  @override
  String get description =>
      'Create a new user chat session with an optional display title.';

  @override
  Map<String, dynamic> get inputSchema => {
        'type': 'object',
        'properties': {
          'title': {
            'type': 'string',
            'description': 'Optional display title for the new chat.',
          },
          'channelType': {
            'type': 'string',
            'description': 'Channel type (default: "gateway").',
          },
        },
      };

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> input,
    ToolContext context,
  ) async {
    final id = 'chat_${_uuid.v4()}';
    final channelType = (input['channelType'] as String?)?.trim();
    final session = sessionManager.createSession(
      id: id,
      channelType: (channelType != null && channelType.isNotEmpty)
          ? channelType
          : 'gateway',
      peerId: 'ui',
    );
    final title = (input['title'] as String?)?.trim() ?? '';
    if (title.isNotEmpty) {
      session.title = title;
      session.isTitleManual = true;
      await sessionManager.addMessage(
        sessionId: id,
        role: 'system',
        content: 'session_rename',
        metadata: {'title': title, 'manual': true},
      );
    }
    return ToolResult(
      output: jsonEncode({
        'status': 'created',
        'sessionId': session.id,
        if (title.isNotEmpty) 'title': title,
      }),
      metadata: {'sessionId': session.id},
    );
  }
}

class SessionRenameTool extends Tool {
  SessionRenameTool(this.sessionManager);

  final SessionManager sessionManager;

  @override
  String get name => 'session_rename';

  @override
  String get description => 'Rename an existing user chat session.';

  @override
  Map<String, dynamic> get inputSchema => {
        'type': 'object',
        'properties': {
          'sessionId': {'type': 'string'},
          'title': {'type': 'string'},
        },
        'required': ['sessionId', 'title'],
      };

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> input,
    ToolContext context,
  ) async {
    final sessionId = (input['sessionId'] as String? ?? '').trim();
    final title = (input['title'] as String? ?? '').trim();
    if (sessionId.isEmpty || title.isEmpty) {
      return const ToolResult.error(
        'Parameters "sessionId" and "title" are required.',
      );
    }
    if (SlashCommandParser.isInternalSessionId(sessionId)) {
      return ToolResult.error(
        'Refusing to rename internal background session "$sessionId".',
      );
    }
    final session = sessionManager.getSession(sessionId);
    if (session == null) {
      return ToolResult.error('Session "$sessionId" not found.');
    }
    session.title = title;
    session.isTitleManual = true;
    await sessionManager.addMessage(
      sessionId: sessionId,
      role: 'system',
      content: 'session_rename',
      metadata: {'title': title, 'manual': true},
    );
    return ToolResult(
      output: jsonEncode({
        'status': 'renamed',
        'sessionId': sessionId,
        'title': title,
      }),
    );
  }
}

class SessionDeleteTool extends Tool {
  SessionDeleteTool(this.sessionManager);

  final SessionManager sessionManager;

  @override
  String get name => 'session_delete';

  @override
  String get description =>
      'Permanently delete a user chat session by ID (HITL-protected; internal background sessions cannot be deleted).';

  @override
  Map<String, dynamic> get inputSchema => {
        'type': 'object',
        'properties': {
          'sessionId': {'type': 'string'},
        },
        'required': ['sessionId'],
      };

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> input,
    ToolContext context,
  ) async {
    final sessionId = (input['sessionId'] as String? ?? '').trim();
    if (sessionId.isEmpty) {
      return const ToolResult.error('Parameter "sessionId" is required.');
    }
    if (SlashCommandParser.isInternalSessionId(sessionId)) {
      return ToolResult.error(
        'Refusing to delete internal background session "$sessionId".',
      );
    }
    await sessionManager.deleteSession(sessionId);
    return ToolResult(
      output: jsonEncode({
        'status': 'deleted',
        'sessionId': sessionId,
      }),
    );
  }
}
