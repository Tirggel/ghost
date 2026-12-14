// Ghost — Multi-Workspace / Project Manager (Pure Dart, no Flutter/dart:ui).

import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../config/config.dart';
import '../infra/env.dart';

/// Exception thrown for invalid or disallowed workspace operations.
class WorkspaceException implements Exception {
  const WorkspaceException(this.message, {this.code = 'WORKSPACE_ERROR'});

  final String message;
  final String code;

  @override
  String toString() => message;
}

/// Result of a workspace mutation (`add`, `create`, `select`, `remove`).
class WorkspaceMutationResult {
  const WorkspaceMutationResult({
    required this.config,
    required this.activeProject,
    required this.activePath,
    this.project,
    this.alreadyExisted = false,
    this.gitInitialized = false,
    this.gitWarning,
  });

  final GhostConfig config;
  final WorkspaceProject activeProject;
  final String activePath;
  final WorkspaceProject? project;
  final bool alreadyExisted;
  final bool gitInitialized;
  final String? gitWarning;
}

/// Manages registered local code/project workspaces, validation, Git branch
/// detection, and default workspace fallback.
class WorkspaceManager {
  WorkspaceManager({
    String? defaultWorkspaceDir,
    String? stateDir,
    String? homeDir,
  })  : defaultWorkspaceDir =
            p.canonicalize(defaultWorkspaceDir ?? Env.defaultWorkspaceDir),
        stateDir = p.canonicalize(stateDir ?? Env.defaultStateDir),
        homeDir = p.canonicalize(homeDir ?? Env.homeDir);

  final String defaultWorkspaceDir;
  final String stateDir;
  final String homeDir;

  static const Uuid _uuid = Uuid();

  /// Returns the virtual default workspace entry (user's Documents folder).
  WorkspaceProject buildDefaultProject() {
    final exists = Directory(defaultWorkspaceDir).existsSync();
    final git = exists
        ? inspectGitRepo(defaultWorkspaceDir)
        : (isGitRepo: false, branch: null);
    return WorkspaceProject(
      id: WorkspacesConfig.defaultWorkspaceId,
      name: 'Default Workspace',
      rootPath: defaultWorkspaceDir,
      lastOpenedAt: DateTime.fromMillisecondsSinceEpoch(0),
      isDefault: true,
      isGitRepo: git.isGitRepo,
      gitBranch: git.branch,
      exists: exists,
    );
  }

  /// Resolves the canonical active workspace path, always falling back safely
  /// to [defaultWorkspaceDir] if the active project is missing or deleted.
  String resolveActiveWorkspacePath(
    GhostConfig config, {
    bool ensureDefaultExists = true,
  }) {
    final activeId = config.workspaces.activeWorkspaceId;
    if (activeId != WorkspacesConfig.defaultWorkspaceId) {
      final match = config.workspaces.projects
          .where((proj) => proj.id == activeId)
          .firstOrNull;
      if (match != null) {
        final canonical = _resolveRealDirPath(match.rootPath);
        if (canonical != null && Directory(canonical).existsSync()) {
          return canonical;
        }
      }
    } else if (config.agent.workspace != null &&
        config.agent.workspace!.trim().isNotEmpty &&
        config.agent.workspace!.trim() != '.' &&
        config.workspaces.projects.isEmpty) {
      // Legacy fallback: honor an un-migrated custom `agent.workspace` if it exists.
      final legacy = _resolveRealDirPath(config.agent.workspace!.trim());
      if (legacy != null && Directory(legacy).existsSync()) {
        return legacy;
      }
    }

    if (ensureDefaultExists) {
      final defDir = Directory(defaultWorkspaceDir);
      if (!defDir.existsSync()) {
        defDir.createSync(recursive: true);
      }
    }
    return _resolveRealDirPath(defaultWorkspaceDir) ?? defaultWorkspaceDir;
  }

  /// Resolves the currently active [WorkspaceProject] (default or registered).
  WorkspaceProject resolveActiveProject(GhostConfig config) {
    final all = listWorkspaces(config);
    final activeId = config.workspaces.activeWorkspaceId;
    final match = all.where((proj) => proj.id == activeId).firstOrNull;
    if (match != null && match.exists) {
      return match;
    }
    return all.first; // Default workspace
  }

  /// Lists `[defaultProject, ...registeredProjects]` enriched with live
  /// `exists`, `isGitRepo`, and `gitBranch` metadata.
  List<WorkspaceProject> listWorkspaces(GhostConfig config) {
    final defaultProj = buildDefaultProject();
    final registered = config.workspaces.projects.map(_enrichProject).toList()
      ..sort((a, b) => b.lastOpenedAt.compareTo(a.lastOpenedAt));
    return [defaultProj, ...registered];
  }

  /// Migrates an existing legacy `agent.workspace` path (when non-default and
  /// existing) into `workspaces.projects` if not already registered.
  GhostConfig migrateLegacyWorkspaceIfNeeded(GhostConfig config) {
    final legacyRaw = config.agent.workspace?.trim();
    if (legacyRaw == null || legacyRaw.isEmpty || legacyRaw == '.') {
      return config;
    }

    final resolvedLegacy = _resolveRealDirPath(legacyRaw);
    if (resolvedLegacy == null || !Directory(resolvedLegacy).existsSync()) {
      return config;
    }

    final resolvedDefault =
        _resolveRealDirPath(defaultWorkspaceDir) ?? defaultWorkspaceDir;
    if (resolvedLegacy == resolvedDefault) {
      return config;
    }

    final existing = config.workspaces.projects
        .where((proj) =>
            (_resolveRealDirPath(proj.rootPath) ??
                p.canonicalize(proj.rootPath)) ==
            resolvedLegacy)
        .firstOrNull;
    if (existing != null) {
      if (config.workspaces.activeWorkspaceId ==
              WorkspacesConfig.defaultWorkspaceId &&
          config.workspaces.projects.length == 1) {
        return config.copyWith(
          workspaces: config.workspaces.copyWith(activeWorkspaceId: existing.id),
        );
      }
      return config;
    }

    final now = DateTime.now().toUtc();
    final id = _uuid.v4();
    final name = p.basename(resolvedLegacy).isNotEmpty
        ? p.basename(resolvedLegacy)
        : 'Workspace';
    final migrated = WorkspaceProject(
      id: id,
      name: name,
      rootPath: resolvedLegacy,
      lastOpenedAt: now,
      createdAt: now,
    );

    return config.copyWith(
      workspaces: config.workspaces.copyWith(
        activeWorkspaceId: id,
        projects: [...config.workspaces.projects, migrated],
      ),
    );
  }

  /// Checks whether [candidatePath] is the default workspace or one of the
  /// registered project roots (used to validate RPC workspace overrides).
  bool isTrustedWorkspacePath(GhostConfig config, String candidatePath) {
    final resolved = _resolveRealDirPath(candidatePath);
    if (resolved == null || !Directory(resolved).existsSync()) {
      return false;
    }
    final resolvedDefault =
        _resolveRealDirPath(defaultWorkspaceDir) ?? defaultWorkspaceDir;
    if (resolved == resolvedDefault) return true;

    for (final proj in config.workspaces.projects) {
      final projResolved =
          _resolveRealDirPath(proj.rootPath) ?? p.canonicalize(proj.rootPath);
      if (projResolved == resolved) return true;
    }
    return false;
  }

  /// Validates that [rawPath] is an allowed project root directory (blocking
  /// filesystem roots, OS system directories, credential stores, and Ghost's
  /// internal vault/state directory).
  String validateWorkspaceRoot(String rawPath) {
    final trimmed = rawPath.trim();
    if (trimmed.isEmpty || trimmed.contains('\x00')) {
      throw const WorkspaceException(
        'Workspace path must not be empty.',
        code: 'INVALID_PATH',
      );
    }

    final expanded = _expandTilde(trimmed);
    if (!p.isAbsolute(expanded)) {
      throw const WorkspaceException(
        'Workspace path must be an absolute directory path.',
        code: 'INVALID_PATH',
      );
    }

    final resolved = _resolveRealDirPath(expanded);
    if (resolved == null) {
      throw WorkspaceException(
        'Workspace path is invalid or contains a broken symlink: $trimmed',
        code: 'INVALID_PATH',
      );
    }

    if (!Directory(resolved).existsSync()) {
      throw WorkspaceException(
        'Directory does not exist: $resolved',
        code: 'NOT_FOUND',
      );
    }

    _assertNotBlockedSystemPath(resolved);
    return resolved;
  }

  /// Registers an existing local directory as a project workspace.
  Future<WorkspaceMutationResult> addProject({
    required GhostConfig config,
    required String path,
    String? name,
    String? icon,
    bool select = true,
  }) async {
    final resolvedPath = validateWorkspaceRoot(path);
    final resolvedDefault =
        _resolveRealDirPath(defaultWorkspaceDir) ?? defaultWorkspaceDir;
    if (resolvedPath == resolvedDefault) {
      // Selecting the default workspace directly instead of adding a duplicate.
      return selectProject(
        config: config,
        id: WorkspacesConfig.defaultWorkspaceId,
      );
    }

    final now = DateTime.now().toUtc();
    final existingIdx = config.workspaces.projects.indexWhere((proj) {
      final projPath =
          _resolveRealDirPath(proj.rootPath) ?? p.canonicalize(proj.rootPath);
      return projPath == resolvedPath;
    });

    final List<WorkspaceProject> updatedProjects =
        List<WorkspaceProject>.from(config.workspaces.projects);
    late WorkspaceProject target;
    bool alreadyExisted = false;

    if (existingIdx != -1) {
      alreadyExisted = true;
      final existing = updatedProjects[existingIdx];
      target = existing.copyWith(
        name: (name != null && name.trim().isNotEmpty) ? name.trim() : null,
        icon: (icon != null && icon.trim().isNotEmpty) ? icon.trim() : null,
        lastOpenedAt: select ? now : existing.lastOpenedAt,
      );
      updatedProjects[existingIdx] = target;
    } else {
      final derivedName = (name != null && name.trim().isNotEmpty)
          ? name.trim()
          : (p.basename(resolvedPath).isNotEmpty
              ? p.basename(resolvedPath)
              : 'Project');
      target = WorkspaceProject(
        id: _uuid.v4(),
        name: derivedName,
        rootPath: resolvedPath,
        lastOpenedAt: now,
        createdAt: now,
        icon: (icon != null && icon.trim().isNotEmpty) ? icon.trim() : null,
      );
      updatedProjects.add(target);
    }

    final nextActiveId =
        select ? target.id : config.workspaces.activeWorkspaceId;
    var nextConfig = config.copyWith(
      workspaces: config.workspaces.copyWith(
        activeWorkspaceId: nextActiveId,
        projects: updatedProjects,
      ),
    );
    if (select) {
      nextConfig = nextConfig.copyWith(
        agent: nextConfig.agent.copyWith(workspace: resolvedPath),
      );
    }

    final activePath = resolveActiveWorkspacePath(nextConfig);
    return WorkspaceMutationResult(
      config: nextConfig,
      project: _enrichProject(target),
      activeProject: resolveActiveProject(nextConfig),
      activePath: activePath,
      alreadyExisted: alreadyExisted,
    );
  }

  /// Creates a new project directory inside [parentDir], optionally runs
  /// `git init`, registers it, and sets it active.
  Future<WorkspaceMutationResult> createProject({
    required GhostConfig config,
    required String parentDir,
    required String name,
    bool gitInit = false,
    String? icon,
    bool select = true,
  }) async {
    final cleanName = validateProjectName(name);
    final resolvedParent = validateWorkspaceRoot(parentDir);

    final candidatePath = p.canonicalize(p.join(resolvedParent, cleanName));
    if (!p.isWithin(resolvedParent, candidatePath)) {
      throw const WorkspaceException(
        'Project path escapes target parent directory.',
        code: 'PATH_TRAVERSAL',
      );
    }

    final entityType =
        FileSystemEntity.typeSync(candidatePath, followLinks: false);
    if (entityType == FileSystemEntityType.file ||
        entityType == FileSystemEntityType.link) {
      throw WorkspaceException(
        'A file or link already exists at "$candidatePath".',
        code: 'ALREADY_EXISTS',
      );
    }

    final targetDir = Directory(candidatePath);
    if (targetDir.existsSync()) {
      final contents = targetDir.listSync(followLinks: false);
      if (contents.isNotEmpty) {
        throw WorkspaceException(
          'Directory "$candidatePath" already exists and is not empty. Use "Add Project" instead.',
          code: 'ALREADY_EXISTS',
        );
      }
    } else {
      await targetDir.create(recursive: true);
    }

    bool gitInitialized = false;
    String? gitWarning;
    if (gitInit) {
      try {
        final result = await Process.run(
          'git',
          ['init'],
          workingDirectory: candidatePath,
          runInShell: false,
        ).timeout(const Duration(seconds: 5));
        if (result.exitCode == 0) {
          gitInitialized = true;
        } else {
          final stderrText = result.stderr.toString().trim();
          gitWarning = stderrText.isNotEmpty
              ? 'git init failed: $stderrText'
              : 'git init exited with code ${result.exitCode}';
        }
      } catch (e) {
        gitWarning = 'git init skipped ($e)';
      }
    }

    final addResult = await addProject(
      config: config,
      path: candidatePath,
      name: cleanName,
      icon: icon,
      select: select,
    );

    return WorkspaceMutationResult(
      config: addResult.config,
      project: addResult.project,
      activeProject: addResult.activeProject,
      activePath: addResult.activePath,
      alreadyExisted: addResult.alreadyExisted,
      gitInitialized: gitInitialized,
      gitWarning: gitWarning,
    );
  }

  /// Selects a workspace (`'default'` or a registered project ID) as active.
  WorkspaceMutationResult selectProject({
    required GhostConfig config,
    required String id,
  }) {
    final targetId = id.trim();
    if (targetId.isEmpty) {
      throw const WorkspaceException(
        'Workspace ID must not be empty.',
        code: 'INVALID_ID',
      );
    }

    if (targetId == WorkspacesConfig.defaultWorkspaceId) {
      final nextConfig = config.copyWith(
        workspaces: config.workspaces.copyWith(
          activeWorkspaceId: WorkspacesConfig.defaultWorkspaceId,
        ),
        agent: AgentConfig(
          model: config.agent.model,
          provider: config.agent.provider,
          workspace: null,
          maxTokens: config.agent.maxTokens,
          thinkingMode: config.agent.thinkingMode,
          skills: config.agent.skills,
          disabledSkills: config.agent.disabledSkills,
          competencies: config.agent.competencies,
          designSystem: config.agent.designSystem,
        ),
      );
      final activePath = resolveActiveWorkspacePath(nextConfig);
      return WorkspaceMutationResult(
        config: nextConfig,
        project: buildDefaultProject(),
        activeProject: buildDefaultProject(),
        activePath: activePath,
      );
    }

    final idx = config.workspaces.projects.indexWhere((proj) => proj.id == targetId);
    if (idx == -1) {
      throw WorkspaceException(
        'Workspace project not found: $targetId',
        code: 'NOT_FOUND',
      );
    }

    final now = DateTime.now().toUtc();
    final updatedProjects =
        List<WorkspaceProject>.from(config.workspaces.projects);
    final updated = updatedProjects[idx].copyWith(lastOpenedAt: now);
    updatedProjects[idx] = updated;

    final nextConfig = config.copyWith(
      workspaces: config.workspaces.copyWith(
        activeWorkspaceId: updated.id,
        projects: updatedProjects,
      ),
      agent: config.agent.copyWith(workspace: updated.rootPath),
    );
    final activePath = resolveActiveWorkspacePath(nextConfig);

    return WorkspaceMutationResult(
      config: nextConfig,
      project: _enrichProject(updated),
      activeProject: resolveActiveProject(nextConfig),
      activePath: activePath,
    );
  }

  /// Removes a project from Ghost's registered list WITHOUT deleting any local
  /// files on disk. Falls back to `'default'` if the active project is removed.
  WorkspaceMutationResult removeProject({
    required GhostConfig config,
    required String id,
  }) {
    final targetId = id.trim();
    if (targetId == WorkspacesConfig.defaultWorkspaceId) {
      throw const WorkspaceException(
        'The default workspace cannot be removed.',
        code: 'CANNOT_REMOVE_DEFAULT',
      );
    }

    final idx = config.workspaces.projects.indexWhere((proj) => proj.id == targetId);
    if (idx == -1) {
      throw WorkspaceException(
        'Workspace project not found: $targetId',
        code: 'NOT_FOUND',
      );
    }

    final removed = config.workspaces.projects[idx];
    final updatedProjects =
        List<WorkspaceProject>.from(config.workspaces.projects)..removeAt(idx);

    final wasActive = config.workspaces.activeWorkspaceId == targetId;
    final nextActiveId = wasActive
        ? WorkspacesConfig.defaultWorkspaceId
        : config.workspaces.activeWorkspaceId;

    var nextConfig = config.copyWith(
      workspaces: config.workspaces.copyWith(
        activeWorkspaceId: nextActiveId,
        projects: updatedProjects,
      ),
    );

    if (wasActive) {
      nextConfig = nextConfig.copyWith(
        agent: AgentConfig(
          model: config.agent.model,
          provider: config.agent.provider,
          workspace: null,
          maxTokens: config.agent.maxTokens,
          thinkingMode: config.agent.thinkingMode,
          skills: config.agent.skills,
          disabledSkills: config.agent.disabledSkills,
          competencies: config.agent.competencies,
          designSystem: config.agent.designSystem,
        ),
      );
    }

    final activePath = resolveActiveWorkspacePath(nextConfig);
    return WorkspaceMutationResult(
      config: nextConfig,
      project: removed,
      activeProject: resolveActiveProject(nextConfig),
      activePath: activePath,
    );
  }

  /// Validates a user-provided folder name for `workspace.create`.
  static String validateProjectName(String rawName) {
    final trimmed = rawName.trim();
    if (trimmed.isEmpty) {
      throw const WorkspaceException(
        'Project name must not be empty.',
        code: 'INVALID_NAME',
      );
    }
    if (trimmed == '.' ||
        trimmed == '..' ||
        trimmed.startsWith('.') ||
        trimmed.contains('/') ||
        trimmed.contains('\\') ||
        trimmed.contains('..') ||
        trimmed.contains('\x00') ||
        RegExp(r'[\x00-\x1f<>:"|?*]').hasMatch(trimmed)) {
      throw const WorkspaceException(
        'Project name contains invalid path or control characters.',
        code: 'INVALID_NAME',
      );
    }
    return trimmed;
  }

  /// Fast (<5ms) Git branch detection by reading `.git/HEAD` directly without
  /// spawning subprocesses. Supports normal repos and `.git` pointer files
  /// (worktrees/submodules).
  static ({bool isGitRepo, String? branch}) inspectGitRepo(String rootPath) {
    try {
      final dotGitPath = p.join(rootPath, '.git');
      final dotGitType =
          FileSystemEntity.typeSync(dotGitPath, followLinks: true);
      if (dotGitType == FileSystemEntityType.notFound) {
        return (isGitRepo: false, branch: null);
      }

      String? gitDir;
      if (dotGitType == FileSystemEntityType.directory) {
        gitDir = dotGitPath;
      } else if (dotGitType == FileSystemEntityType.file) {
        final pointer = File(dotGitPath).readAsStringSync().trim();
        if (pointer.startsWith('gitdir:')) {
          final rawTarget = pointer.substring('gitdir:'.length).trim();
          gitDir = p.isAbsolute(rawTarget)
              ? p.canonicalize(rawTarget)
              : p.canonicalize(p.join(rootPath, rawTarget));
        }
      }

      if (gitDir == null) {
        return (isGitRepo: false, branch: null);
      }

      final headFile = File(p.join(gitDir, 'HEAD'));
      if (!headFile.existsSync()) {
        return (isGitRepo: true, branch: null);
      }

      final head = headFile.readAsStringSync().trim();
      if (head.isEmpty) {
        return (isGitRepo: true, branch: null);
      }

      const refPrefix = 'ref:';
      if (head.startsWith(refPrefix)) {
        final ref = head.substring(refPrefix.length).trim();
        const headsPrefix = 'refs/heads/';
        if (ref.startsWith(headsPrefix)) {
          return (isGitRepo: true, branch: ref.substring(headsPrefix.length));
        }
        const tagsPrefix = 'refs/tags/';
        if (ref.startsWith(tagsPrefix)) {
          return (isGitRepo: true, branch: ref.substring(tagsPrefix.length));
        }
        return (isGitRepo: true, branch: p.basename(ref));
      }

      // Detached HEAD (commit SHA)
      final shortHash = head.length >= 7 ? head.substring(0, 7) : head;
      return (isGitRepo: true, branch: shortHash);
    } catch (_) {
      return (isGitRepo: false, branch: null);
    }
  }

  WorkspaceProject _enrichProject(WorkspaceProject project) {
    final resolved = _resolveRealDirPath(project.rootPath);
    final exists = resolved != null && Directory(resolved).existsSync();
    final git = exists
        ? inspectGitRepo(resolved)
        : (isGitRepo: false, branch: null);
    return project.copyWith(
      rootPath: resolved ?? p.canonicalize(project.rootPath),
      exists: exists,
      isGitRepo: git.isGitRepo,
      gitBranch: git.branch,
      clearGitBranch: git.branch == null,
    );
  }

  String _expandTilde(String input) {
    if (input == '~') return homeDir;
    if (input.startsWith('~/') || input.startsWith('~\\')) {
      return p.join(homeDir, input.substring(2));
    }
    return input;
  }

  String? _resolveRealDirPath(String dirPath) {
    final canonical = p.canonicalize(dirPath);
    final type = FileSystemEntity.typeSync(canonical, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      return canonical;
    }
    try {
      return p.canonicalize(Directory(canonical).resolveSymbolicLinksSync());
    } catch (_) {
      return null;
    }
  }

  void _assertNotBlockedSystemPath(String resolved) {
    final normalized = p.canonicalize(resolved);
    final rootPrefix = p.rootPrefix(normalized);

    // Block filesystem root ('/' or 'C:\')
    if (normalized == rootPrefix || normalized == p.dirname(normalized)) {
      throw const WorkspaceException(
        'Filesystem root cannot be registered as a Ghost workspace.',
        code: 'BLOCKED_SYSTEM_PATH',
      );
    }

    // Block Ghost's own internal state/vault directory (allow only defaultWorkspaceDir)
    final realStateDir = _resolveRealDirPath(stateDir) ?? stateDir;
    final realDefaultWs =
        _resolveRealDirPath(defaultWorkspaceDir) ?? defaultWorkspaceDir;
    if (normalized == realStateDir ||
        (p.isWithin(realStateDir, normalized) &&
            normalized != realDefaultWs &&
            !p.isWithin(realDefaultWs, normalized))) {
      throw const WorkspaceException(
        'Ghost internal state/vault directory cannot be registered as a project.',
        code: 'BLOCKED_SYSTEM_PATH',
      );
    }

    // Block OS system & sensitive credential directories
    final blockedExactOrChild = <String>{
      '/etc',
      '/usr',
      '/bin',
      '/sbin',
      '/lib',
      '/lib64',
      '/var',
      '/proc',
      '/sys',
      '/dev',
      '/boot',
      '/root',
      '/System',
      '/Library',
      '/Applications',
      p.join(homeDir, '.ssh'),
      p.join(homeDir, '.gnupg'),
      p.join(homeDir, '.aws'),
      p.join(homeDir, '.kube'),
    };

    for (final blocked in blockedExactOrChild) {
      final canonicalBlocked =
          _resolveRealDirPath(blocked) ?? p.canonicalize(blocked);
      if (normalized == canonicalBlocked ||
          p.isWithin(canonicalBlocked, normalized)) {
        throw WorkspaceException(
          'System or credential directory cannot be used as a workspace: $resolved',
          code: 'BLOCKED_SYSTEM_PATH',
        );
      }
    }

    // Windows system folders check (case-insensitive)
    if (Platform.isWindows) {
      final lower = normalized.toLowerCase();
      final winBlocked = [
        r'c:\windows',
        r'c:\program files',
        r'c:\program files (x86)',
      ];
      for (final wb in winBlocked) {
        if (lower == wb || lower.startsWith('$wb\\')) {
          throw WorkspaceException(
            'System directory cannot be used as a workspace: $resolved',
            code: 'BLOCKED_SYSTEM_PATH',
          );
        }
      }
    }
  }
}
