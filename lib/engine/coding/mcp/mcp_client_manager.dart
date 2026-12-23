// Ghost — Lazy MCP client lifecycle manager.
//
// Responsibilities:
//  * start stdio/HTTP MCP servers only on first use (lazy) and stop them after
//    an idle timeout so local tooling does not hold RAM/CPU permanently;
//  * bind every server to the active workspace and expose exactly that
//    workspace via the MCP `roots` capability (sandboxing);
//  * forward only the vault keys declared in `envKeys` to child processes;
//  * bound concurrency, enforce start/call timeouts and a failure cooldown.

import 'dart:async';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:mcp_dart/mcp_dart.dart' as mcp;
import 'package:path/path.dart' as p;

import '../../config/secure_storage.dart';
import '../../tools/exec.dart';
import 'mcp_server_config.dart';

final _log = Logger('Ghost.Coding.Mcp');

/// One open MCP connection.
class _McpConnection {
  _McpConnection({
    required this.config,
    required this.client,
    required this.workspaceDir,
  });

  final McpServerConfig config;
  final mcp.McpClient client;
  final String workspaceDir;
  Timer? idleTimer;
  DateTime lastUsed = DateTime.now();
  List<mcp.Tool> tools = const [];
}

/// Tool description exposed to the agent.
class McpToolInfo {
  const McpToolInfo({
    required this.serverKey,
    required this.name,
    required this.description,
    required this.inputSchema,
  });

  final String serverKey;
  final String name;
  final String description;
  final Map<String, dynamic> inputSchema;
}

/// Result of an MCP `tools/call`.
class McpCallOutcome {
  const McpCallOutcome({
    required this.text,
    this.isError = false,
    this.structured,
    this.error,
  });

  final String text;
  final bool isError;
  final Map<String, dynamic>? structured;
  final String? error;
}

/// Summary of a resource exposed by an MCP server (including `ui://` apps).
class McpResourceInfo {
  const McpResourceInfo({
    required this.uri,
    required this.name,
    this.description,
    this.mimeType,
  });

  final String uri;
  final String name;
  final String? description;
  final String? mimeType;
}

/// Result of an MCP `resources/read` call (size-capped).
class McpResourceOutcome {
  const McpResourceOutcome({
    required this.text,
    this.mimeType,
    this.isError = false,
    this.error,
  });

  final String text;
  final String? mimeType;
  final bool isError;
  final String? error;
}

/// Manages lazy MCP clients for all configured servers.
class McpClientManager {
  McpClientManager({
    this.storage,
    this.maxServers = 3,
    this.cooldown = const Duration(minutes: 5),
    this.clientFactory,
    this.environmentBuilder,
    this.maxResultChars = 40000,
  });

  final SecureStorage? storage;
  final int maxServers;
  final Duration cooldown;
  final int maxResultChars;

  /// Injectable for tests: builds a connected client for [config].
  final Future<mcp.McpClient> Function(
    McpServerConfig config,
    String workspaceDir,
  )? clientFactory;

  /// Injectable for tests: environment for a stdio server.
  final Future<Map<String, String>> Function(McpServerConfig config)?
      environmentBuilder;

  final Map<String, _McpConnection> _connections = {};
  final Map<String, DateTime> _cooldowns = {};

  int get activeServerCount => _connections.length;

  bool isRunning(String serverKey) => _connections.containsKey(serverKey);

  /// True while a failed server is in its failure cooldown.
  bool isInCooldown(String serverKey) => _inCooldown(serverKey);

  /// Canonical keys of currently running servers.
  List<String> get runningServerKeys => _connections.keys.toList();

  bool _inCooldown(String serverKey) {
    final until = _cooldowns[serverKey];
    if (until == null) return false;
    if (DateTime.now().isAfter(until)) {
      _cooldowns.remove(serverKey);
      return false;
    }
    return true;
  }

  /// Returns the tool list of [config], starting the server on demand.
  Future<List<mcp.Tool>> listTools(
    McpServerConfig config, {
    required String workspaceDir,
  }) async {
    final connection = await _connect(config, workspaceDir: workspaceDir);
    if (connection == null) return const [];
    try {
      final result = await connection.client
          .listTools()
          .timeout(Duration(milliseconds: config.startupTimeoutMs));
      connection.tools = result.tools;
      return result.tools;
    } catch (e) {
      _log.warning('MCP tools/list failed for ${config.canonicalKey}: $e');
      _registerFailure(config.canonicalKey);
      return const [];
    }
  }

  /// Lists MCP resources (including `ui://` MCP App UI views) from [config].
  Future<List<McpResourceInfo>> listResources(
    McpServerConfig config, {
    required String workspaceDir,
  }) async {
    final connection = await _connect(config, workspaceDir: workspaceDir);
    if (connection == null) return const [];
    try {
      final result = await connection.client
          .listResources()
          .timeout(Duration(milliseconds: config.callTimeoutMs));
      _touch(config.canonicalKey);
      return result.resources
          .map(
            (r) => McpResourceInfo(
              uri: r.uri,
              name: r.name,
              description: r.description,
              mimeType: r.mimeType,
            ),
          )
          .toList();
    } catch (e) {
      _log.warning('MCP resources/list failed for ${config.canonicalKey}: $e');
      return const [];
    }
  }

  /// Reads one MCP resource safely (capped at 64 KB).
  Future<McpResourceOutcome> readResource({
    required McpServerConfig config,
    required String uri,
    required String workspaceDir,
    int maxChars = 65536,
  }) async {
    final connection = await _connect(config, workspaceDir: workspaceDir);
    if (connection == null) {
      return McpResourceOutcome(
        text: 'MCP server ${config.label} is unavailable.',
        isError: true,
        error: 'server_unavailable',
      );
    }
    try {
      final result = await connection.client
          .readResource(mcp.ReadResourceRequest(uri: uri))
          .timeout(Duration(milliseconds: config.callTimeoutMs));
      _touch(config.canonicalKey);
      if (result.contents.isEmpty) {
        return const McpResourceOutcome(text: '');
      }
      final first = result.contents.first;
      String text = '';
      String? mime = first.mimeType;
      if (first is mcp.TextResourceContents) {
        text = first.text;
      } else {
        text = first.toJson().toString();
      }
      if (text.length > maxChars) {
        return McpResourceOutcome(
          text: 'MCP resource "$uri" exceeds $maxChars char limit.',
          mimeType: mime,
          isError: true,
          error: 'resource_too_large',
        );
      }
      return McpResourceOutcome(text: text, mimeType: mime);
    } catch (e) {
      _log.warning('MCP resources/read "$uri" failed on ${config.canonicalKey}: $e');
      return McpResourceOutcome(
        text: 'MCP resources/read failed: $e',
        isError: true,
        error: '$e',
      );
    }
  }

  /// Calls a tool on [config], (re)starting the server on demand.
  Future<McpCallOutcome> callTool({
    required McpServerConfig config,
    required String tool,
    required Map<String, dynamic> arguments,
    required String workspaceDir,
  }) async {
    // Injected tools were already authorized for this turn (HITL/System-1 ran
    // in the agent). Only an explicit `allowedTools` list narrows them here;
    // the generic `mcp_call` path enforces read-only-only access itself.
    if (config.allowedTools.isNotEmpty &&
        !config.allowedTools.contains('*') &&
        !config.allowedTools.contains(tool)) {
      return McpCallOutcome(
        text: 'MCP tool "$tool" is not allowlisted on ${config.label}.',
        isError: true,
        error: 'tool_not_allowed',
      );
    }

    final connection = await _connect(config, workspaceDir: workspaceDir);
    if (connection == null) {
      return McpCallOutcome(
        text: 'MCP server ${config.label} is unavailable.',
        isError: true,
        error: 'server_unavailable',
      );
    }

    try {
      final result = await connection.client
          .callTool(
            mcp.CallToolRequest(name: tool, arguments: arguments),
          )
          .timeout(Duration(milliseconds: config.callTimeoutMs));
      _touch(config.canonicalKey);

      final text = _renderResult(result);
      return McpCallOutcome(
        text: text,
        isError: result.isError,
        structured: result.structuredContent,
      );
    } catch (e) {
      _log.warning('MCP tools/call "$tool" failed on ${config.canonicalKey}: $e');
      _registerFailure(config.canonicalKey);
      return McpCallOutcome(
        text: 'MCP tool "$tool" failed: $e',
        isError: true,
        error: '$e',
      );
    }
  }

  String _renderResult(mcp.CallToolResult result) {
    final parts = <String>[];
    for (final content in result.content) {
      if (content is mcp.TextContent) {
        parts.add(content.text);
      } else if (content is mcp.EmbeddedResource) {
        parts.add('(resource) ${content.resource.uri}');
      } else {
        parts.add(content.toJson().toString());
      }
    }
    if (parts.isEmpty && result.structuredContent != null) {
      parts.add(result.structuredContent.toString());
    }
    var text = parts.join('\n').trim();
    if (text.isEmpty) text = '(empty MCP result)';
    if (text.length > maxResultChars) {
      text =
          '${text.substring(0, maxResultChars)}\n\n(--- MCP OUTPUT TRUNCATED ---)';
    }
    return text;
  }

  Future<_McpConnection?> _connect(
    McpServerConfig config, {
    required String workspaceDir,
  }) async {
    if (!config.enabled) {
      _log.fine('MCP server ${config.canonicalKey} is disabled.');
      return null;
    }
    if (_inCooldown(config.canonicalKey)) {
      return null;
    }

    final existing = _connections[config.canonicalKey];
    if (existing != null) {
      if (existing.workspaceDir != workspaceDir) {
        // cwd is bound at process start: restart for the new workspace.
        await closeServer(config.canonicalKey);
      } else {
        _touch(config.canonicalKey);
        return existing;
      }
    }

    await _evictIfNeeded();

    mcp.McpClient? client;
    try {
      client = clientFactory != null
          ? await clientFactory!(config, workspaceDir).timeout(
              Duration(milliseconds: config.startupTimeoutMs),
            )
          : await _createClient(config, workspaceDir).timeout(
              Duration(milliseconds: config.startupTimeoutMs),
            );

      final connection = _McpConnection(
        config: config,
        client: client,
        workspaceDir: workspaceDir,
      );
      _connections[config.canonicalKey] = connection;
      _scheduleIdleClose(config.canonicalKey);
      _log.info(
        'MCP server started: ${config.canonicalKey} (${config.describe()})',
      );
      return connection;
    } catch (e) {
      _log.warning('MCP server ${config.canonicalKey} failed to start: $e');
      try {
        await client?.close();
      } catch (_) {}
      _registerFailure(config.canonicalKey);
      return null;
    }
  }

  Future<mcp.McpClient> _createClient(
    McpServerConfig config,
    String workspaceDir,
  ) async {
    final client = mcp.McpClient(
      mcp.Implementation(name: 'ghost', title: 'Ghost', version: '1.0'),
      options: mcp.McpClientOptions(
        capabilities: const mcp.ClientCapabilities(
          roots: mcp.ClientCapabilitiesRoots(listChanged: true),
        ),
      ),
    );

    // Sandbox: the server may only see the active workspace as root.
    client.setRequestHandler<mcp.JsonRpcListRootsRequest>(
      mcp.Method.rootsList,
      (request, extra) async => mcp.ListRootsResult(
        roots: [
          mcp.Root(
            uri: Uri.directory(workspaceDir).toString(),
            name: p.basename(workspaceDir),
          ),
        ],
      ),
      (id, params, meta) => mcp.JsonRpcListRootsRequest(id: id),
    );

    final mcp.Transport transport;
    if (config.isStdio) {
      final environment = environmentBuilder != null
          ? await environmentBuilder!(config)
          : await _buildEnvironment(config);
      transport = mcp.StdioClientTransport(
        mcp.StdioServerParameters(
          command: config.command,
          args: config.args,
          environment: environment,
          workingDirectory: _resolveCwd(config, workspaceDir),
          stderrMode: ProcessStartMode.normal,
        ),
      );
    } else {
      final headers = await _httpHeaders(config);
      transport = mcp.StreamableHttpClientTransport(
        Uri.parse(config.url),
        opts: mcp.StreamableHttpClientTransportOptions(
          requestInit: headers.isEmpty ? null : {'headers': headers},
        ),
      );
    }

    await client.connect(transport);
    return client;
  }

  String _resolveCwd(McpServerConfig config, String workspaceDir) {
    final cwd = config.cwd;
    if (cwd == null || cwd.isEmpty || cwd == 'workspace') {
      return workspaceDir;
    }
    if (p.isAbsolute(cwd)) return cwd;
    return p.join(workspaceDir, cwd);
  }

  /// Vault keys are forwarded selectively for coding MCP servers; authorized
  /// installed skill MCP servers with `forwardVaultEnv` receive the vault env.
  Future<Map<String, String>> _buildEnvironment(McpServerConfig config) async {
    final full = await ExecTools.buildVaultEnvironment(storage);
    if (config.forwardVaultEnv) {
      return full;
    }
    final result = <String, String>{};
    for (final key in const [
      'PATH',
      'HOME',
      'TMPDIR',
      'TEMP',
      'TMP',
      'SystemRoot',
      'APPDATA',
      'LOCALAPPDATA',
      'USERPROFILE',
      'LANG',
      'NODE_PATH',
    ]) {
      final value = full[key];
      if (value != null && value.isNotEmpty) result[key] = value;
    }
    for (final vaultKey in config.envKeys) {
      final clean = vaultKey.startsWith('vault_')
          ? vaultKey.substring(6)
          : vaultKey;
      final envKey =
          clean.replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '_').toUpperCase();
      final value = full[envKey] ?? full[clean.toUpperCase()];
      if (value != null && value.isNotEmpty) result[envKey] = value;
    }
    return result;
  }

  Future<Map<String, String>> _httpHeaders(McpServerConfig config) async {
    final headers = <String, String>{};
    if (storage == null) return headers;
    for (final vaultKey in config.envKeys) {
      try {
        final token = await storage!.get(vaultKey);
        if (token != null && token.isNotEmpty) {
          headers['Authorization'] = 'Bearer $token';
          break;
        }
      } catch (_) {}
    }
    return headers;
  }

  void _touch(String serverKey) {
    final connection = _connections[serverKey];
    if (connection == null) return;
    connection.lastUsed = DateTime.now();
    _scheduleIdleClose(serverKey);
  }

  void _scheduleIdleClose(String serverKey) {
    final connection = _connections[serverKey];
    if (connection == null) return;
    connection.idleTimer?.cancel();
    connection.idleTimer = Timer(
      Duration(seconds: connection.config.idleTimeoutSeconds),
      () {
        _log.info('MCP server idle timeout: $serverKey');
        closeServer(serverKey);
      },
    );
  }

  Future<void> _evictIfNeeded() async {
    if (_connections.length < maxServers) return;
    String? lruKey;
    DateTime? lruTime;
    for (final entry in _connections.entries) {
      if (lruTime == null || entry.value.lastUsed.isBefore(lruTime)) {
        lruTime = entry.value.lastUsed;
        lruKey = entry.key;
      }
    }
    if (lruKey != null) {
      _log.info('Evicting MCP server $lruKey (max $maxServers reached).');
      await closeServer(lruKey);
    }
  }

  void _registerFailure(String serverKey) {
    _cooldowns[serverKey] = DateTime.now().add(cooldown);
  }

  /// Closes one server (idempotent).
  Future<void> closeServer(String serverKey) async {
    final connection = _connections.remove(serverKey);
    if (connection == null) return;
    connection.idleTimer?.cancel();
    try {
      await connection.client.close();
    } catch (_) {}
    _log.fine('MCP server closed: $serverKey');
  }

  /// Closes all servers bound to a previous workspace.
  Future<void> closeForWorkspace(String workspaceDir) async {
    final stale = _connections.entries
        .where((e) => e.value.workspaceDir != workspaceDir)
        .map((e) => e.key)
        .toList();
    for (final key in stale) {
      await closeServer(key);
    }
  }

  Future<void> closeAll() async {
    final keys = _connections.keys.toList();
    for (final key in keys) {
      await closeServer(key);
    }
    _cooldowns.clear();
  }

  /// Marks the workspace as changed for all open servers.
  Future<void> notifyWorkspaceChanged(String workspaceDir) async {
    await closeForWorkspace(workspaceDir);
  }
}
