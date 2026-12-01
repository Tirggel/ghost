// Ghost — Policy for HITL-exempt workspace edits during coding routes.
//
// A local coding route that runs inside an explicit project workspace may edit
// files of that project without a HITL stop: the user already chose the project
// and enabled the coding engine. `bash`/`terminal` and writes outside the
// project workspace keep their HITL protection.

import 'dart:io';

import '../tools/fs.dart';

/// Decides whether a tool call is a HITL-exempt workspace patch.
class CodingWorkspaceEditPolicy {
  CodingWorkspaceEditPolicy._();

  /// Tools that only touch files (never shell/network).
  static const Set<String> patchTools = {'apply_patch', 'edit_file'};

  /// Common path argument aliases (models are inconsistent here).
  static const List<String> pathKeys = [
    'path',
    'file_path',
    'filepath',
    'file',
    'filename',
    'target_file',
  ];

  /// True when [toolName] with [arguments] edits a file inside [workspaceDir],
  /// the coding route is active and the workspace is a real project (not the
  /// global `~/.ghost/workspace` default).
  static bool isExempt({
    required String toolName,
    required Map<String, dynamic> arguments,
    required String workspaceDir,
    required String defaultWorkspaceDir,
    required bool codingRouteActive,
  }) {
    if (!codingRouteActive) return false;
    if (!patchTools.contains(toolName)) return false;
    if (!_isProjectWorkspace(workspaceDir, defaultWorkspaceDir)) return false;

    final target = firstPathArgument(arguments);
    if (target == null) return false;
    // `resolveSafePath` fails closed for paths outside the workspace and for
    // symlink escapes, so only real project files are exempt.
    return FileSystemTools.resolveSafePath(workspaceDir, target) != null;
  }

  /// First non-empty path-like argument value.
  static String? firstPathArgument(Map<String, dynamic> arguments) {
    for (final key in pathKeys) {
      final value = arguments[key];
      if (value == null) continue;
      final text = value.toString().trim();
      if (text.isNotEmpty) return text;
    }
    return null;
  }

  static bool _isProjectWorkspace(
    String workspaceDir,
    String defaultWorkspaceDir,
  ) {
    return _canonical(workspaceDir) != _canonical(defaultWorkspaceDir);
  }

  static String _canonical(String dir) {
    final trimmed = dir.trim().isEmpty ? '.' : dir.trim();
    try {
      return Directory(trimmed).resolveSymbolicLinksSync();
    } catch (_) {
      try {
        return Directory(trimmed).absolute.path;
      } catch (_) {
        return trimmed;
      }
    }
  }
}
