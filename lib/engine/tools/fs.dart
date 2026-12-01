// Ghost — File System Tools.

import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import '../coding/search_replace_patch.dart';
import '../tools/registry.dart';

/// Path aliases models commonly emit instead of `path`.
const List<String> _pathKeys = [
  'path',
  'file_path',
  'filepath',
  'file',
  'filename',
  'target_file',
];

const List<String> _patchKeys = ['patch', 'diff', 'patch_text', 'replacement'];
const List<String> _targetKeys = [
  'target_content',
  'target',
  'old_string',
  'old_text',
  'search',
  'find',
];

/// Reads a required string argument tolerantly (aliases, null-safe).
///
/// Returns `null` when the value is missing, null or blank so tools can answer
/// with a clear message instead of throwing a `TypeError`.
String? _stringArg(Map<String, dynamic> args, List<String> keys) {
  for (final key in keys) {
    final value = args[key];
    if (value == null) continue;
    if (value is Map || value is List) continue;
    final text = value.toString().trim();
    if (text.isNotEmpty) return text;
  }
  return null;
}

/// Reads a boolean-ish argument (`true`, `"true"`, `1`, `"yes"`).
bool _boolArg(Map<String, dynamic> args, String key, {bool fallback = false}) {
  final value = args[key];
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) {
    final normalized = value.trim().toLowerCase();
    if (normalized == 'true' || normalized == '1' || normalized == 'yes') {
      return true;
    }
    if (normalized == 'false' || normalized == '0' || normalized == 'no') {
      return false;
    }
  }
  return fallback;
}

/// Tool descriptions for the file system tools.
class FileSystemTools {
  FileSystemTools._();

  /// Resolve and validate that a path is strictly inside the workspace directory.
  /// Prevents directory traversal attacks (e.g. "../", absolute system paths,
  /// and symlink escapes pointing outside the workspace).
  static String? resolveSafePath(String workspaceDir, String inputPath) {
    if (inputPath.trim().isEmpty || inputPath.contains('\x00')) return null;

    final realWorkspace = _resolveRealPath(workspaceDir);
    if (realWorkspace == null) return null;

    final candidate = p.isAbsolute(inputPath)
        ? p.canonicalize(inputPath)
        : p.canonicalize(p.join(realWorkspace, inputPath));

    final realTarget = _resolveRealPath(candidate);
    if (realTarget == null) return null;

    if (realTarget != realWorkspace && !p.isWithin(realWorkspace, realTarget)) {
      return null;
    }
    return realTarget;
  }

  /// Resolves [targetPath] following any symlinks on existing segments.
  ///
  /// For non-existent target paths (e.g. creating a new file), resolves the
  /// deepest existing ancestor directory and appends the remaining segments.
  /// Returns `null` on broken symlinks or unresolvable paths (fail closed).
  static String? _resolveRealPath(String targetPath) {
    final canonical = p.canonicalize(targetPath);
    final entityType = FileSystemEntity.typeSync(canonical, followLinks: false);

    if (entityType != FileSystemEntityType.notFound) {
      try {
        if (entityType == FileSystemEntityType.directory) {
          return p.canonicalize(Directory(canonical).resolveSymbolicLinksSync());
        }
        return p.canonicalize(File(canonical).resolveSymbolicLinksSync());
      } catch (_) {
        // Broken symlink or inaccessible target -> fail closed.
        return null;
      }
    }

    // Target does not exist yet: walk upwards to the deepest existing ancestor.
    var probe = canonical;
    final trailingSegments = <String>[];
    while (true) {
      final parent = p.dirname(probe);
      if (parent == probe) {
        // Reached filesystem root without finding an existing directory.
        return canonical;
      }
      trailingSegments.add(p.basename(probe));
      probe = parent;

      final parentType = FileSystemEntity.typeSync(probe, followLinks: false);
      if (parentType == FileSystemEntityType.notFound) {
        continue;
      }
      if (parentType == FileSystemEntityType.file) {
        // Cannot traverse through a regular file.
        return null;
      }
      try {
        final resolvedParent =
            p.canonicalize(Directory(probe).resolveSymbolicLinksSync());
        return p.canonicalize(
          p.joinAll([resolvedParent, ...trailingSegments.reversed]),
        );
      } catch (_) {
        return null;
      }
    }
  }

  /// Register all file system tools to the registry.
  static void registerAll(ToolRegistry registry) {
    registry.register(ReadFileTool());
    registry.register(WriteFileTool());
    registry.register(ListDirTool());
    registry.register(DownloadTool());
    registry.register(ApplyPatchTool());
    registry.register(EditFileTool());
  }
}

/// Tool to download a file from a URL.
class DownloadTool extends Tool {
  @override
  String get name => 'download_file';

  @override
  String get description => 'Download a file from a URL to the workspace.';

  @override
  Map<String, dynamic> get inputSchema => {
        'type': 'object',
        'properties': {
          'url': {
            'type': 'string',
            'description': 'The URL to download from.',
          },
          'path': {
            'type': 'string',
            'description':
                'The relative path in the workspace to save the file.',
          },
        },
        'required': ['url', 'path'],
      };

  @override
  String getLogSummary(Map<String, dynamic> input) =>
      '${input['url'] ?? ''} -> ${_stringArg(input, _pathKeys) ?? ''}';

  @override
  Future<ToolResult> execute(
      Map<String, dynamic> input, ToolContext context) async {
    final urlStr = _stringArg(input, const ['url', 'uri', 'link']);
    if (urlStr == null) {
      return ToolResult.error("Error: missing required 'url' argument");
    }
    final relPath = _stringArg(input, _pathKeys);
    if (relPath == null) {
      return ToolResult.error("Error: missing required 'path' argument");
    }
    final safePath = FileSystemTools.resolveSafePath(context.workspaceDir, relPath);
    if (safePath == null) {
      return ToolResult.error('Access denied: Path "$relPath" is outside the workspace directory.');
    }
    final file = File(safePath);

    try {
      final response = await http.get(Uri.parse(urlStr));

      if (response.statusCode != 200) {
        return ToolResult.error(
            'Download failed (${response.statusCode}): ${response.reasonPhrase}');
      }

      await file.parent.create(recursive: true);
      await file.writeAsBytes(response.bodyBytes);

      return ToolResult(
        output: 'Successfully downloaded to $relPath',
        metadata: {'bytes': response.bodyBytes.length},
      );
    } catch (e) {
      return ToolResult.error('Download failed: $e');
    }
  }
}

/// Tool to read a file's content.
class ReadFileTool extends Tool {
  @override
  String get name => 'read_file';

  @override
  String get description => 'Read the contents of a file.';

  @override
  Map<String, dynamic> get inputSchema => {
        'type': 'object',
        'properties': {
          'path': {
            'type': 'string',
            'description':
                'The relative path to the file from the workspace root.',
          },
        },
        'required': ['path'],
      };

  @override
  String getLogSummary(Map<String, dynamic> input) =>
      _stringArg(input, _pathKeys) ?? '';

  @override
  Future<ToolResult> execute(
      Map<String, dynamic> input, ToolContext context) async {
    final path = _stringArg(input, _pathKeys);
    if (path == null) {
      return ToolResult.error("Error: missing required 'path' argument");
    }
    final safePath = FileSystemTools.resolveSafePath(context.workspaceDir, path);
    if (safePath == null) {
      return ToolResult.error('Access denied: Path "$path" is outside the workspace directory.');
    }
    final file = File(safePath);

    if (!await file.exists()) {
      return ToolResult.error('File not found: $path');
    }

    try {
      final content = await file.readAsString();
      return ToolResult(output: content);
    } catch (e) {
      return ToolResult.error('Failed to read file: $e');
    }
  }
}

/// Tool to write content to a file.
class WriteFileTool extends Tool {
  @override
  String get name => 'write_file';

  @override
  String get description => 'Write content to a file (overwrites if exists).';

  @override
  Map<String, dynamic> get inputSchema => {
        'type': 'object',
        'properties': {
          'path': {
            'type': 'string',
            'description': 'The relative path to the file.',
          },
          'content': {
            'type': 'string',
            'description': 'The content to write.',
          },
        },
        'required': ['path', 'content'],
      };

  @override
  String getLogSummary(Map<String, dynamic> input) =>
      _stringArg(input, _pathKeys) ?? '';

  @override
  Future<ToolResult> execute(
      Map<String, dynamic> input, ToolContext context) async {
    final path = _stringArg(input, _pathKeys);
    if (path == null) {
      return ToolResult.error("Error: missing required 'path' argument");
    }
    final safePath = FileSystemTools.resolveSafePath(context.workspaceDir, path);
    if (safePath == null) {
      return ToolResult.error('Access denied: Path "$path" is outside the workspace directory.');
    }
    final contentValue = input['content'] ?? input['text'] ?? input['data'];
    if (contentValue == null) {
      return ToolResult.error("Error: missing required 'content' argument");
    }
    final content = contentValue is String
        ? contentValue
        : contentValue.toString();
    final file = File(safePath);

    try {
      await file.parent.create(recursive: true);
      await file.writeAsString(content);
      return ToolResult(output: 'Successfully wrote to $path');
    } catch (e) {
      return ToolResult.error('Failed to write file: $e');
    }
  }
}

/// Tool to list directory contents.
class ListDirTool extends Tool {
  @override
  String get name => 'list_dir';

  @override
  String get description => 'List files and directories in a path.';

  @override
  Map<String, dynamic> get inputSchema => {
        'type': 'object',
        'properties': {
          'path': {
            'type': 'string',
            'description': 'The relative path to list (defaults to ".").',
          },
        },
      };

  @override
  String getLogSummary(Map<String, dynamic> input) =>
      _stringArg(input, _pathKeys) ?? '.';

  @override
  Future<ToolResult> execute(
      Map<String, dynamic> input, ToolContext context) async {
    final relPath = _stringArg(input, _pathKeys) ?? '.';
    final safePath = FileSystemTools.resolveSafePath(context.workspaceDir, relPath);
    if (safePath == null) {
      return ToolResult.error('Access denied: Path "$relPath" is outside the workspace directory.');
    }
    final dir = Directory(safePath);

    if (!await dir.exists()) {
      return ToolResult.error('Directory not found: $relPath');
    }

    try {
      final entities = await dir.list().toList();
      final items = entities.map((e) {
        final type = e is Directory ? 'dir' : 'file';
        final name = p.basename(e.path);
        return '$type: $name';
      }).join('\n');

      return ToolResult(output: items.isEmpty ? '(empty)' : items);
    } catch (e) {
      return ToolResult.error('Failed to list directory: $e');
    }
  }
}

/// Applies a patch and (optionally) verifies it with the language analyzer.
///
/// Returns the verification summary text and metadata. When [patchBudget] is
/// true the per-file correction budget is checked before and updated after the
/// edit (max. `coding.maxVerifyAttempts` automatic corrections).
Future<(String, Map<String, dynamic>)> _verifyEditedFile(
  ToolContext context,
  String relativePath, {
  required bool patchBudget,
}) async {
  final hooks = context.coding;
  if (hooks == null || !hooks.verifyAfterEdit) {
    return ('', const <String, dynamic>{});
  }
  try {
    final report = await hooks.verifyEdit(
      sessionId: context.sessionId,
      workspaceDir: context.workspaceDir,
      relativePath: relativePath,
    );
    if (report == null) return ('', const <String, dynamic>{});
    if (patchBudget) {
      hooks.recordPatchVerification(
        context.sessionId,
        relativePath,
        ok: report.ok,
      );
    }
    return (
      report.toCompactText(workspaceDir: context.workspaceDir),
      {
        'verification': report.toJson(),
        'verified': report.ok,
      },
    );
  } catch (e) {
    return ('', {'verification_error': '$e'});
  }
}

/// Tool to apply a compact SEARCH/REPLACE patch (or unified diff) to a file.
class ApplyPatchTool extends Tool {
  @override
  String get name => 'apply_patch';

  @override
  String get label => 'Apply Patch';

  @override
  String get description =>
      'Apply compact SEARCH/REPLACE blocks to a file. Emit only the minimal '
      'changed lines instead of the whole file:\n'
      '<<<<<<< SEARCH\nold lines\n=======\nnew lines\n>>>>>>> REPLACE\n'
      'Multiple blocks are applied atomically. A unified diff is accepted as a '
      'fallback. After writing, the language analyzer verifies the edit '
      '(unless verify=false); failing diagnostics are returned for correction.';

  @override
  Map<String, dynamic> get inputSchema => {
        'type': 'object',
        'properties': {
          'path': {
            'type': 'string',
            'description': 'The relative path to the file to patch.',
          },
          'patch': {
            'type': 'string',
            'description':
                'One or more <<<<<<< SEARCH / ======= / >>>>>>> REPLACE blocks '
                '(or a unified diff).',
          },
          'create_if_missing': {
            'type': 'boolean',
            'description':
                'Create the file when it does not exist (used with an empty '
                'SEARCH block). Default: false.',
            'default': false,
          },
          'verify': {
            'type': 'boolean',
            'description':
                'Run the language analyzer/linter after the edit. Default: true.',
            'default': true,
          },
        },
        'required': ['path', 'patch'],
      };

  @override
  String getLogSummary(Map<String, dynamic> input) =>
      _stringArg(input, _pathKeys) ?? '';

  @override
  Future<ToolResult> execute(
      Map<String, dynamic> input, ToolContext context) async {
    final relPath = _stringArg(input, _pathKeys);
    if (relPath == null) {
      return ToolResult.error("Error: missing required 'path' argument");
    }
    final patch = _stringArg(input, _patchKeys);
    if (patch == null) {
      return ToolResult.error("Error: missing required 'patch' argument");
    }
    final createIfMissing = _boolArg(input, 'create_if_missing');
    final shouldVerify = _boolArg(input, 'verify', fallback: true);

    final safePath =
        FileSystemTools.resolveSafePath(context.workspaceDir, relPath);
    if (safePath == null) {
      return ToolResult.error(
          'Access denied: Path "$relPath" is outside workspace directory.');
    }

    final file = File(safePath);
    final exists = await file.exists();
    if (!exists && !createIfMissing) {
      return ToolResult.error('File not found: $relPath');
    }

    final hooks = context.coding;
    if (shouldVerify && hooks != null && !hooks.canApplyPatch(
      context.sessionId,
      relPath,
    )) {
      return ToolResult.error(
        'VERIFY LOOP LIMIT: ${hooks.maxVerifyAttempts} automatic correction '
        'attempts for "$relPath" were already used. Stop patching this file, '
        'summarise the remaining diagnostics for the user and ask how to '
        'proceed.',
      );
    }

    try {
      final originalContent = exists ? await file.readAsString() : '';

      var parsed = SearchReplacePatch.parse(patch);
      if (parsed.isEmpty || parsed.format != PatchFormat.searchReplace) {
        final unified = SearchReplacePatch.parseUnifiedDiff(patch);
        if (!unified.isEmpty) parsed = unified;
      }
      if (parsed.isEmpty) {
        return ToolResult.error(
          'Could not parse the patch. Use <<<<<<< SEARCH / ======= / '
          '>>>>>>> REPLACE blocks with exact existing lines.',
        );
      }

      final applied = SearchReplacePatch.apply(originalContent, parsed);
      if (!applied.success) {
        return ToolResult.error(
          'Patch failed: ${applied.error ?? 'SEARCH block not found.'}',
        );
      }

      await file.parent.create(recursive: true);
      await file.writeAsString(applied.content!);

      final warnings = parsed.warnings.isEmpty
          ? ''
          : '\nWarnings: ${parsed.warnings.join(' ')}';
      final fuzzy = applied.fuzzyMatches > 0
          ? ' (${applied.fuzzyMatches} whitespace-tolerant match(es))'
          : '';

      final verification = shouldVerify
          ? await _verifyEditedFile(context, relPath, patchBudget: true)
          : ('', const <String, dynamic>{});

      final output = StringBuffer()
        ..write(
          'Successfully applied ${applied.appliedBlocks} patch block(s) to '
          '$relPath$fuzzy.$warnings',
        );
      if (verification.$1.isNotEmpty) {
        output.write('\n${verification.$1}');
      }

      return ToolResult(
        output: output.toString(),
        isError: verification.$2['verified'] == false,
        metadata: {
          'path': relPath,
          'blocksApplied': applied.appliedBlocks,
          if (applied.fuzzyMatches > 0) 'fuzzyMatches': applied.fuzzyMatches,
          if (parsed.warnings.isNotEmpty) 'warnings': parsed.warnings,
          ...verification.$2,
        },
      );
    } catch (e) {
      return ToolResult.error('Failed to apply patch: $e');
    }
  }
}

/// Tool to perform an exact contiguous string or block replacement in a file.
class EditFileTool extends Tool {
  @override
  String get name => 'edit_file';

  @override
  String get description =>
      'Edit a file by replacing a contiguous target string with replacement text. '
      'The edit is verified by the language analyzer afterwards (unless verify=false).';

  @override
  Map<String, dynamic> get inputSchema => {
        'type': 'object',
        'properties': {
          'path': {
            'type': 'string',
            'description': 'The relative path to the file to edit.',
          },
          'target_content': {
            'type': 'string',
            'description': 'The exact character sequence to be replaced.',
          },
          'replacement_content': {
            'type': 'string',
            'description': 'The replacement string.',
          },
          'allow_multiple': {
            'type': 'boolean',
            'description':
                'Whether to replace multiple occurrences (default: false).',
          },
          'verify': {
            'type': 'boolean',
            'description':
                'Run the language analyzer/linter after the edit. Default: true.',
            'default': true,
          },
        },
        'required': ['path', 'target_content', 'replacement_content'],
      };

  @override
  String getLogSummary(Map<String, dynamic> input) =>
      _stringArg(input, _pathKeys) ?? '';

  @override
  Future<ToolResult> execute(
      Map<String, dynamic> input, ToolContext context) async {
    final relPath = _stringArg(input, _pathKeys);
    if (relPath == null) {
      return ToolResult.error("Error: missing required 'path' argument");
    }
    final targetContent = _stringArg(input, _targetKeys);
    if (targetContent == null) {
      return ToolResult.error(
          "Error: missing required 'target_content' argument");
    }
    final replacementValue = input['replacement_content'] ??
        input['replacement'] ??
        input['new_string'] ??
        input['new_text'] ??
        input['replace'];
    if (replacementValue == null) {
      return ToolResult.error(
          "Error: missing required 'replacement_content' argument");
    }
    final replacementContent = replacementValue is String
        ? replacementValue
        : replacementValue.toString();
    final allowMultiple = _boolArg(input, 'allow_multiple');
    final shouldVerify = _boolArg(input, 'verify', fallback: true);

    final safePath =
        FileSystemTools.resolveSafePath(context.workspaceDir, relPath);
    if (safePath == null) {
      return ToolResult.error(
          'Access denied: Path "$relPath" is outside workspace directory.');
    }

    final file = File(safePath);
    if (!await file.exists()) {
      return ToolResult.error('File not found: $relPath');
    }

    try {
      final content = await file.readAsString();
      if (!content.contains(targetContent)) {
        return ToolResult.error(
            'Target content not found in $relPath. Please verify the exact lines.');
      }

      final occurrences = targetContent.allMatches(content).length;
      if (occurrences > 1 && !allowMultiple) {
        return ToolResult.error(
            'Found $occurrences occurrences of target content in $relPath, but allow_multiple was false.');
      }

      final updated = allowMultiple
          ? content.replaceAll(targetContent, replacementContent)
          : content.replaceFirst(targetContent, replacementContent);

      await file.writeAsString(updated);

      final verification = shouldVerify
          ? await _verifyEditedFile(context, relPath, patchBudget: false)
          : ('', const <String, dynamic>{});

      final output = StringBuffer()
        ..write(
          'Successfully edited $relPath (replaced $occurrences occurrence(s)).',
        );
      if (verification.$1.isNotEmpty) {
        output.write('\n${verification.$1}');
      }

      return ToolResult(
        output: output.toString(),
        isError: verification.$2['verified'] == false,
        metadata: {
          'path': relPath,
          'occurrences': occurrences,
          ...verification.$2,
        },
      );
    } catch (e) {
      return ToolResult.error('Failed to edit file: $e');
    }
  }
}
