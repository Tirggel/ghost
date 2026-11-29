// Ghost — Workspace / Project RPC Router.

import 'dart:convert';
import 'package:logging/logging.dart';

import '../agent/manager.dart';
import '../config/config.dart';
import '../config/io.dart';
import '../config/secure_storage.dart';
import '../gateway/server.dart';
import '../infra/errors.dart';
import '../workspace/workspace_manager.dart';

final _log = Logger('Ghost.WorkspaceRouter');

/// Routes multi-workspace RPC calls (`workspace.list`, `workspace.add`,
/// `workspace.create`, `workspace.select`, `workspace.remove`).
class WorkspaceRouter {
  WorkspaceRouter({
    required this.gateway,
    required this.configPath,
    required this.agentManager,
    required this.storage,
    WorkspaceManager? workspaceManager,
  }) : workspaceManager = workspaceManager ?? agentManager.workspaceManager;

  final GatewayServer gateway;
  final String configPath;
  final AgentManager agentManager;
  final SecureStorage storage;
  final WorkspaceManager workspaceManager;

  static const String _agentVaultKey = 'agent_config';

  /// Registers all `workspace.*` RPC handlers on [gateway].
  void register() {
    gateway.rpcRegistry.register('workspace.list', (params, context) async {
      final config = await _loadConsolidatedConfig();
      return _buildPayload(config);
    });

    gateway.rpcRegistry.register('workspace.add', (params, context) async {
      final path = params?['path'] as String?;
      if (path == null || path.trim().isEmpty) {
        throw ProtocolError('Missing required parameter: path');
      }
      final name = params?['name'] as String?;
      final icon = params?['icon'] as String?;
      final select = params?['select'] as bool? ?? true;

      try {
        final current = await _loadConsolidatedConfig();
        final result = await workspaceManager.addProject(
          config: current,
          path: path,
          name: name,
          icon: icon,
          select: select,
        );
        await _persistAndSync(result);
        final payload = _buildPayload(result.config);
        _broadcastChange(
          action: 'add',
          activeWorkspaceId: result.config.workspaces.activeWorkspaceId,
          projectId: result.project?.id,
        );
        return {
          'status': 'ok',
          'alreadyExisted': result.alreadyExisted,
          if (result.project != null)
            'project': result.project!.toJson(includeRuntime: true),
          ...payload,
        };
      } on WorkspaceException catch (e) {
        throw ProtocolError(e.message);
      }
    });

    gateway.rpcRegistry.register('workspace.create', (params, context) async {
      final parentDir = params?['parentDir'] as String?;
      final name = params?['name'] as String?;
      if (parentDir == null ||
          parentDir.trim().isEmpty ||
          name == null ||
          name.trim().isEmpty) {
        throw ProtocolError('Missing required parameters: parentDir, name');
      }
      final gitInit = params?['gitInit'] as bool? ?? false;
      final icon = params?['icon'] as String?;
      final select = params?['select'] as bool? ?? true;

      try {
        final current = await _loadConsolidatedConfig();
        final result = await workspaceManager.createProject(
          config: current,
          parentDir: parentDir,
          name: name,
          gitInit: gitInit,
          icon: icon,
          select: select,
        );
        await _persistAndSync(result);
        final payload = _buildPayload(result.config);
        _broadcastChange(
          action: 'create',
          activeWorkspaceId: result.config.workspaces.activeWorkspaceId,
          projectId: result.project?.id,
        );
        return {
          'status': 'ok',
          'gitInitialized': result.gitInitialized,
          if (result.gitWarning != null) 'gitWarning': result.gitWarning,
          if (result.project != null)
            'project': result.project!.toJson(includeRuntime: true),
          ...payload,
        };
      } on WorkspaceException catch (e) {
        throw ProtocolError(e.message);
      }
    });

    gateway.rpcRegistry.register('workspace.select', (params, context) async {
      final id = params?['id'] as String?;
      if (id == null || id.trim().isEmpty) {
        throw ProtocolError('Missing required parameter: id');
      }

      try {
        final current = await _loadConsolidatedConfig();
        final result = workspaceManager.selectProject(
          config: current,
          id: id,
        );
        await _persistAndSync(result);
        final payload = _buildPayload(result.config);
        _broadcastChange(
          action: 'select',
          activeWorkspaceId: result.config.workspaces.activeWorkspaceId,
          projectId: id.trim(),
        );
        return {
          'status': 'ok',
          if (result.project != null)
            'project': result.project!.toJson(includeRuntime: true),
          ...payload,
        };
      } on WorkspaceException catch (e) {
        throw ProtocolError(e.message);
      }
    });

    gateway.rpcRegistry.register('workspace.remove', (params, context) async {
      final id = params?['id'] as String?;
      if (id == null || id.trim().isEmpty) {
        throw ProtocolError('Missing required parameter: id');
      }

      try {
        final current = await _loadConsolidatedConfig();
        final result = workspaceManager.removeProject(
          config: current,
          id: id,
        );
        await _persistAndSync(result);
        final payload = _buildPayload(result.config);
        _broadcastChange(
          action: 'remove',
          activeWorkspaceId: result.config.workspaces.activeWorkspaceId,
          projectId: id.trim(),
        );
        return {
          'status': 'ok',
          'removedId': id.trim(),
          ...payload,
        };
      } on WorkspaceException catch (e) {
        throw ProtocolError(e.message);
      }
    });
  }

  Future<GhostConfig> _loadConsolidatedConfig() async {
    final diskConfig = await loadConfig(configPath);
    AgentConfig effectiveAgent = diskConfig.agent;
    final rawAgent = await storage.get(_agentVaultKey);
    if (rawAgent != null && rawAgent.isNotEmpty) {
      try {
        effectiveAgent = AgentConfig.fromJson(
          jsonDecode(rawAgent) as Map<String, dynamic>,
        );
      } catch (e) {
        _log.warning('Failed to parse agent_config from vault: $e');
      }
    }
    var consolidated = agentManager.config.copyWith(
      gateway: diskConfig.gateway,
      agent: effectiveAgent,
      workspaces: diskConfig.workspaces,
      security: diskConfig.security,
    );
    consolidated = workspaceManager.migrateLegacyWorkspaceIfNeeded(consolidated);
    return consolidated;
  }

  Future<void> _persistAndSync(WorkspaceMutationResult result) async {
    final diskConfig = await loadConfig(configPath);
    final updatedDisk = diskConfig.copyWith(
      workspaces: result.config.workspaces,
      agent: result.config.agent,
    );
    await saveConfig(updatedDisk, configPath);

    // Keep encrypted vault agent_config in sync if already stored there.
    final rawAgent = await storage.get(_agentVaultKey);
    if (rawAgent != null && rawAgent.isNotEmpty) {
      await storage.set(
        _agentVaultKey,
        jsonEncode(result.config.agent.toJson()),
      );
    }

    await agentManager.updateActiveWorkspace(
      result.config,
      resolvedWorkspacePath: result.activePath,
    );
  }

  Map<String, dynamic> _buildPayload(GhostConfig config) {
    final items = workspaceManager.listWorkspaces(config);
    final activeProject = workspaceManager.resolveActiveProject(config);
    final activePath = workspaceManager.resolveActiveWorkspacePath(config);
    return {
      'activeWorkspaceId': activeProject.id,
      'defaultWorkspacePath': workspaceManager.defaultWorkspaceDir,
      'activePath': activePath,
      'workspaces': items.map((w) => w.toJson(includeRuntime: true)).toList(),
    };
  }

  void _broadcastChange({
    required String action,
    required String activeWorkspaceId,
    String? projectId,
  }) {
    gateway.broadcast('workspaces.changed', {
      'action': action,
      'activeWorkspaceId': activeWorkspaceId,
      if (projectId != null) 'projectId': projectId,
    });
    gateway.broadcast('config.changed', {'section': 'workspaces'});
  }
}
