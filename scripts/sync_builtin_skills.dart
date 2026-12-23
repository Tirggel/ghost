// Regenerates lib/engine/agent/builtin_skills_data.dart from builtin_skills/**.
// Usage: dart scripts/sync_builtin_skills.dart

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

Future<void> main() async {
  final root = Directory('builtin_skills');
  if (!await root.exists()) {
    stderr.writeln('ERROR: builtin_skills/ directory not found.');
    exit(1);
  }

  final skills = <String, Map<String, String>>{};
  final dirs = (await root.list().toList())
      .whereType<Directory>()
      .toList()
    ..sort((a, b) => p.basename(a.path).compareTo(p.basename(b.path)));

  for (final dir in dirs) {
    final slug = p.basename(dir.path);
    final skillMd = File(p.join(dir.path, 'SKILL.md'));
    if (!await skillMd.exists()) continue;

    final files = <String, String>{};
    final subFiles = (await dir.list(recursive: true).toList())
        .whereType<File>()
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));

    for (final file in subFiles) {
      final rel = p.relative(file.path, from: dir.path).replaceAll('\\', '/');
      if (rel.startsWith('.') || rel.contains('/.')) continue;
      files[rel] = await file.readAsString();
    }
    skills[slug] = files;
  }

  final buf = StringBuffer()
    ..writeln('// Ghost — Generated embedded builtin skills registry.')
    ..writeln('// Regenerate via: dart scripts/sync_builtin_skills.dart')
    ..writeln('// DO NOT EDIT BY HAND.')
    ..writeln()
    ..writeln(
      'const Map<String, Map<String, String>> kEmbeddedBuiltinSkills = {',
    );

  for (final entry in skills.entries) {
    buf.writeln('  ${jsonEncode(entry.key)}: {');
    for (final fileEntry in entry.value.entries) {
      final encodedKey = jsonEncode(fileEntry.key);
      final encodedVal = _dartRawString(fileEntry.value);
      buf.writeln('    $encodedKey: $encodedVal,');
    }
    buf.writeln('  },');
  }
  buf.writeln('};');

  final out = File('lib/engine/agent/builtin_skills_data.dart');
  await out.writeAsString(buf.toString());
  stdout.writeln(
    'Synced ${skills.length} builtin skill(s) into ${out.path}.',
  );
}

String _dartRawString(String value) {
  if (!value.contains("'''") &&
      !value.endsWith("'") &&
      !value.contains('\r')) {
    return "r'''$value'''";
  }
  return jsonEncode(value);
}
