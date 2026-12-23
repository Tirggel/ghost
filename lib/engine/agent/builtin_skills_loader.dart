// Ghost — Pure-Dart loader for built-in skills (no Flutter / dart:ui).
//
// Resolution order:
//   1. On-disk `builtin_skills/` directory (when running from repo/bundle).
//   2. Embedded `kEmbeddedBuiltinSkills` map (works in compiled `ghost_acp`,
//      release desktop bundles, and Flutter Web without `rootBundle`).

import 'dart:io';

import 'package:path/path.dart' as p;

import 'builtin_skills_data.dart';

/// A single built-in skill bundle (SKILL.md plus optional reference/doc files).
class BuiltinSkillEntry {
  const BuiltinSkillEntry({
    required this.slug,
    required this.files,
    this.diskPath,
  });

  final String slug;

  /// Map of normalized POSIX relative paths (e.g. `SKILL.md`, `references/app.md`)
  /// to UTF-8 contents.
  final Map<String, String> files;

  /// Absolute directory on disk when loaded from `builtin_skills/<slug>/`.
  final String? diskPath;

  String get skillMarkdown => files['SKILL.md'] ?? '';

  List<String> get referencePaths => files.keys
      .where((k) => k != 'SKILL.md' && !k.startsWith('.'))
      .toList()
    ..sort();
}

class BuiltinSkillsLoader {
  BuiltinSkillsLoader._();

  /// Resolves the on-disk `builtin_skills/` directory if accessible.
  static String? findDiskDir({String? overrideDir}) {
    if (overrideDir != null && overrideDir.trim().isNotEmpty) {
      final d = Directory(overrideDir);
      return d.existsSync() ? d.path : null;
    }

    final candidates = <String>[
      p.join(Directory.current.path, 'builtin_skills'),
      p.join(p.dirname(Platform.resolvedExecutable), 'builtin_skills'),
      p.join(
        p.dirname(p.dirname(Platform.resolvedExecutable)),
        'builtin_skills',
      ),
      p.join(
        p.dirname(Platform.resolvedExecutable),
        'data',
        'flutter_assets',
        'builtin_skills',
      ),
    ];

    for (final candidate in candidates) {
      try {
        if (Directory(candidate).existsSync()) {
          return p.normalize(candidate);
        }
      } catch (_) {}
    }
    return null;
  }

  /// Loads all built-in skill entries, preferring disk files when present and
  /// falling back to [kEmbeddedBuiltinSkills].
  static Future<List<BuiltinSkillEntry>> loadAll({
    String? overrideDir,
    bool useEmbeddedFallback = true,
  }) async {
    final bySlug = <String, BuiltinSkillEntry>{};

    if (useEmbeddedFallback) {
      for (final entry in kEmbeddedBuiltinSkills.entries) {
        if (entry.value.containsKey('SKILL.md')) {
          bySlug[entry.key] = BuiltinSkillEntry(
            slug: entry.key,
            files: Map<String, String>.unmodifiable(entry.value),
          );
        }
      }
    }

    final diskDir = findDiskDir(overrideDir: overrideDir);
    if (diskDir != null) {
      final root = Directory(diskDir);
      final children = await root.list().toList();
      for (final entity in children) {
        if (entity is! Directory) continue;
        final slug = p.basename(entity.path);
        final skillMd = File(p.join(entity.path, 'SKILL.md'));
        if (!await skillMd.exists()) continue;

        final files = <String, String>{};
        await for (final sub in entity.list(recursive: true)) {
          if (sub is! File) continue;
          final rel = p
              .relative(sub.path, from: entity.path)
              .replaceAll('\\', '/');
          if (rel.startsWith('.') || rel.contains('/.')) continue;
          try {
            files[rel] = await sub.readAsString();
          } catch (_) {
            // Skip unreadable or binary assets
          }
        }
        if (files.containsKey('SKILL.md')) {
          bySlug[slug] = BuiltinSkillEntry(
            slug: slug,
            files: Map<String, String>.unmodifiable(files),
            diskPath: entity.path,
          );
        }
      }
    }

    final list = bySlug.values.toList()
      ..sort((a, b) => a.slug.compareTo(b.slug));
    return list;
  }

  /// Safely reads a reference file inside [entry], blocking path traversal.
  static String? readReference(BuiltinSkillEntry entry, String relativePath) {
    final normalized = p.posix.normalize(relativePath.replaceAll('\\', '/'));
    if (normalized.isEmpty ||
        normalized.startsWith('/') ||
        normalized == '..' ||
        normalized.startsWith('../') ||
        normalized.contains('/../')) {
      return null;
    }
    return entry.files[normalized];
  }
}
