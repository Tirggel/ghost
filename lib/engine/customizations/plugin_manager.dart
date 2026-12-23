// Ghost — Pure-Dart Plugin Bundle Manager (`~/.ghost/plugins/<name>/`).
//
// A plugin bundles skills, lifecycle hooks, MCP server definitions, and
// optional rule docs into a single toggleable, reversible unit.
// Note: Automatic injection of `rules/` into prompts is intentionally held
// back behind explicit user opt-in in a later step.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

final _log = Logger('Ghost.PluginManager');

/// Metadata describing an installed Ghost plugin bundle.
class PluginBundle {
  const PluginBundle({
    required this.name,
    required this.displayName,
    this.description = '',
    this.version = '1.0.0',
    this.author = '',
    required this.path,
    this.enabled = true,
    this.skillSlugs = const [],
    this.hasHooks = false,
    this.mcpServerCount = 0,
    this.ruleFiles = const [],
  });

  final String name;
  final String displayName;
  final String description;
  final String version;
  final String author;
  final String path;
  final bool enabled;
  final List<String> skillSlugs;
  final bool hasHooks;
  final int mcpServerCount;
  final List<String> ruleFiles;

  String get skillsDir => p.join(path, 'skills');
  String get hooksFile => p.join(path, 'hooks.json');
  String get mcpConfigFile => p.join(path, 'mcp_config.json');
  String get rulesDir => p.join(path, 'rules');

  Map<String, dynamic> toJson() => {
        'name': name,
        'displayName': displayName,
        'description': description,
        'version': version,
        'author': author,
        'path': path,
        'enabled': enabled,
        'skillSlugs': skillSlugs,
        'hasHooks': hasHooks,
        'mcpServerCount': mcpServerCount,
        'ruleFiles': ruleFiles,
      };
}

class PluginManager {
  PluginManager({
    required this.stateDir,
    List<String> disabledPlugins = const [],
  }) : _disabled = Set<String>.from(disabledPlugins);

  final String stateDir;
  final Set<String> _disabled;
  List<PluginBundle> _cached = const [];

  String get pluginsDir => p.join(stateDir, 'plugins');

  final _changedController = StreamController<void>.broadcast();
  Stream<void> get onPluginsChanged => _changedController.stream;

  Set<String> get disabledPlugins => Set<String>.unmodifiable(_disabled);

  void updateDisabledPlugins(Iterable<String> disabled) {
    _disabled
      ..clear()
      ..addAll(disabled.map((e) => e.trim()).where((e) => e.isNotEmpty));
  }

  Future<void> initialize() async {
    final dir = Directory(pluginsDir);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    await listPlugins();
  }

  /// Discovers all installed plugins under `~/.ghost/plugins/`.
  Future<List<PluginBundle>> listPlugins() async {
    final root = Directory(pluginsDir);
    if (!await root.exists()) {
      _cached = const [];
      return _cached;
    }

    final result = <PluginBundle>[];
    final entities = await root.list().toList();
    for (final entity in entities) {
      if (entity is! Directory) continue;
      final folderName = p.basename(entity.path);
      if (!_isValidPluginName(folderName)) continue;

      final manifestFile = File(p.join(entity.path, 'plugin.json'));
      if (!await manifestFile.exists()) continue;

      Map<String, dynamic> manifest = const {};
      try {
        final decoded = jsonDecode(await manifestFile.readAsString());
        if (decoded is Map) {
          manifest = Map<String, dynamic>.from(decoded);
        }
      } catch (e) {
        _log.warning('Failed to parse plugin.json for "$folderName": $e');
        continue;
      }

      final displayName = (manifest['displayName'] as String?)?.trim().isNotEmpty == true
          ? (manifest['displayName'] as String).trim()
          : ((manifest['name'] as String?)?.trim().isNotEmpty == true
              ? (manifest['name'] as String).trim()
              : folderName);

      final skills = await _discoverSkillSlugs(p.join(entity.path, 'skills'));
      final hasHooks = await File(p.join(entity.path, 'hooks.json')).exists();
      final mcpCount = await _countMcpServers(
        p.join(entity.path, 'mcp_config.json'),
      );
      final rules = await _listRuleFiles(p.join(entity.path, 'rules'));

      result.add(
        PluginBundle(
          name: folderName,
          displayName: displayName,
          description: (manifest['description'] as String? ?? '').trim(),
          version: (manifest['version'] as String? ?? '1.0.0').trim(),
          author: (manifest['author'] as String? ?? '').trim(),
          path: entity.path,
          enabled: !_disabled.contains(folderName),
          skillSlugs: skills,
          hasHooks: hasHooks,
          mcpServerCount: mcpCount,
          ruleFiles: rules,
        ),
      );
    }

    result.sort((a, b) => a.name.compareTo(b.name));
    _cached = result;
    return result;
  }

  /// Active plugin skill roots for `SkillManager.pluginSkillsResolver`.
  List<({String pluginName, String skillsDir})> getActivePluginSkillRoots() {
    return _cached
        .where((p) => p.enabled && p.skillSlugs.isNotEmpty)
        .map((p) => (pluginName: p.name, skillsDir: p.skillsDir))
        .toList();
  }

  /// Active plugin hook files for `HookRunner.pluginHookFilesResolver`.
  List<({String pluginName, String filePath})> getActivePluginHookFiles() {
    return _cached
        .where((p) => p.enabled && p.hasHooks)
        .map((p) => (pluginName: p.name, filePath: p.hooksFile))
        .toList();
  }

  /// Active plugin MCP configs for `CodingRuntime.pluginMcpFilesResolver`.
  List<({String pluginName, String filePath})> getActivePluginMcpFiles() {
    return _cached
        .where((pl) => pl.enabled && pl.mcpServerCount > 0)
        .map((pl) => (pluginName: pl.name, filePath: pl.mcpConfigFile))
        .toList();
  }

  /// Active plugin rule markdown files for `RulesLoader.pluginRuleFilesResolver`.
  List<({String pluginName, String filePath})> getActivePluginRuleFiles() {
    final files = <({String pluginName, String filePath})>[];
    for (final pl in _cached) {
      if (!pl.enabled || pl.ruleFiles.isEmpty) continue;
      for (final ruleName in pl.ruleFiles) {
        files.add((
          pluginName: pl.name,
          filePath: p.join(pl.rulesDir, ruleName),
        ));
      }
    }
    return files;
  }

  /// Toggles whether [name] is enabled (opt-out list).
  Future<PluginBundle?> setEnabled(String name, bool enabled) async {
    if (!_isValidPluginName(name)) {
      throw ArgumentError('Invalid plugin name: "$name"');
    }
    if (enabled) {
      _disabled.remove(name);
    } else {
      _disabled.add(name);
    }
    final list = await listPlugins();
    _emitChanged();
    return list.where((pl) => pl.name == name).firstOrNull;
  }

  /// Removes a plugin bundle from `~/.ghost/plugins/<name>/`.
  Future<bool> removePlugin(String name) async {
    if (!_isValidPluginName(name)) {
      throw ArgumentError('Invalid plugin name: "$name"');
    }
    final target = Directory(p.join(pluginsDir, name));
    if (!await target.exists()) return false;
    final canonicalRoot = Directory(pluginsDir).resolveSymbolicLinksSync();
    final canonicalTarget = target.resolveSymbolicLinksSync();
    if (!p.isWithin(canonicalRoot, canonicalTarget)) {
      throw StateError('Refusing to remove plugin outside plugins directory.');
    }
    await target.delete(recursive: true);
    _disabled.remove(name);
    await listPlugins();
    _emitChanged();
    return true;
  }

  /// Installs a plugin bundle from a `.zip` archive (rejects path traversal).
  Future<PluginBundle> importPluginFromZip(
    List<int> zipBytes, {
    bool overwrite = true,
  }) async {
    final archive = ZipDecoder().decodeBytes(zipBytes);
    final files = archive.where((f) {
      if (!f.isFile) return false;
      final norm = p.posix.normalize(f.name.replaceAll('\\', '/'));
      return norm.isNotEmpty &&
          !p.posix.isAbsolute(norm) &&
          norm != '..' &&
          !norm.startsWith('../') &&
          !norm.contains('/../');
    }).toList();
    if (files.isEmpty) {
      throw FormatException('Plugin ZIP archive is empty.');
    }

    // Detect optional single top-level folder wrapper
    String commonPrefix = '';
    final firstParts = p.posix.split(p.posix.normalize(files.first.name));
    if (firstParts.length > 1) {
      final root = firstParts.first;
      final allSame = files.every((f) {
        final parts = p.posix.split(p.posix.normalize(f.name));
        return parts.isNotEmpty && parts.first == root;
      });
      if (allSame) commonPrefix = '$root/';
    }

    Map<String, dynamic>? manifest;
    for (final f in files) {
      var rel = p.posix.normalize(f.name.replaceAll('\\', '/'));
      if (commonPrefix.isNotEmpty && rel.startsWith(commonPrefix)) {
        rel = rel.substring(commonPrefix.length);
      }
      if (rel == 'plugin.json') {
        manifest = Map<String, dynamic>.from(
          jsonDecode(utf8.decode(f.content as List<int>)) as Map,
        );
        break;
      }
    }
    if (manifest == null) {
      throw FormatException('Plugin ZIP archive is missing plugin.json.');
    }

    final rawName = (manifest['name'] as String? ?? '').trim();
    final pluginName = sanitizePluginName(
      rawName.isNotEmpty ? rawName : commonPrefix.replaceAll('/', ''),
    );
    if (pluginName.isEmpty) {
      throw FormatException('Could not determine a valid plugin name.');
    }

    await Directory(pluginsDir).create(recursive: true);
    final targetDir = Directory(p.join(pluginsDir, pluginName));
    if (await targetDir.exists()) {
      if (!overwrite) {
        throw StateError('Plugin "$pluginName" is already installed.');
      }
      await targetDir.delete(recursive: true);
    }
    await targetDir.create(recursive: true);

    for (final f in files) {
      var rel = p.posix.normalize(f.name.replaceAll('\\', '/'));
      if (commonPrefix.isNotEmpty && rel.startsWith(commonPrefix)) {
        rel = rel.substring(commonPrefix.length);
      }
      if (rel.isEmpty ||
          rel.startsWith('/') ||
          rel == '..' ||
          rel.startsWith('../') ||
          rel.contains('/../')) {
        continue;
      }
      final outFile = File(p.joinAll([targetDir.path, ...rel.split('/')]));
      await outFile.parent.create(recursive: true);
      await outFile.writeAsBytes(f.content as List<int>);
    }

    final list = await listPlugins();
    _emitChanged();
    return list.firstWhere((pl) => pl.name == pluginName);
  }

  /// Writes a generated plugin bundle (e.g. from [McpCatalog]) into
  /// `~/.ghost/plugins/<pluginName>/` while guarding against path traversal.
  Future<PluginBundle> installGeneratedPlugin({
    required String pluginName,
    required Map<String, String> files,
    bool overwrite = false,
  }) async {
    final cleanName = sanitizePluginName(pluginName);
    if (cleanName.isEmpty || !_isValidPluginName(cleanName)) {
      throw ArgumentError('Invalid plugin name: "$pluginName"');
    }
    if (!files.containsKey('plugin.json')) {
      throw FormatException('Generated plugin is missing plugin.json.');
    }

    await Directory(pluginsDir).create(recursive: true);
    final canonicalRoot = Directory(pluginsDir).resolveSymbolicLinksSync();
    final targetDir = Directory(p.join(pluginsDir, cleanName));
    if (await targetDir.exists()) {
      if (!overwrite) {
        throw StateError('Plugin "$cleanName" is already installed.');
      }
      final canonicalTarget = targetDir.resolveSymbolicLinksSync();
      if (!p.isWithin(canonicalRoot, canonicalTarget)) {
        throw StateError('Refusing to overwrite plugin outside plugins directory.');
      }
      await targetDir.delete(recursive: true);
    }
    await targetDir.create(recursive: true);

    for (final entry in files.entries) {
      final rel = p.posix.normalize(entry.key.replaceAll('\\', '/'));
      if (rel.isEmpty ||
          rel.startsWith('/') ||
          rel == '..' ||
          rel.startsWith('../') ||
          rel.contains('/../')) {
        continue;
      }
      final outFile = File(p.joinAll([targetDir.path, ...rel.split('/')]));
      await outFile.parent.create(recursive: true);
      await outFile.writeAsString(entry.value);
    }

    final list = await listPlugins();
    _emitChanged();
    return list.firstWhere((pl) => pl.name == cleanName);
  }

  /// Exports all installed plugin bundles as JSON for backup/restore.
  Future<String> backupPlugins() async {
    final list = await listPlugins();
    final bundles = <Map<String, dynamic>>[];
    for (final pl in list) {
      final dir = Directory(pl.path);
      if (!await dir.exists()) continue;
      final files = <String, String>{};
      await for (final entity in dir.list(recursive: true)) {
        if (entity is! File) continue;
        final rel = p.relative(entity.path, from: pl.path).replaceAll('\\', '/');
        if (rel.contains('..') ||
            rel.contains('.venv/') ||
            rel.contains('node_modules/')) {
          continue;
        }
        try {
          files[rel] = await entity.readAsString();
        } catch (_) {}
      }
      bundles.add({'name': pl.name, 'files': files});
    }
    return jsonEncode({
      'version': 1,
      'disabled': _disabled.toList(),
      'plugins': bundles,
    });
  }

  /// Restores plugin bundles from a JSON backup created by [backupPlugins].
  Future<void> restorePlugins(String data) async {
    final decoded = jsonDecode(data) as Map<String, dynamic>;
    if (decoded['version'] != 1) {
      throw FormatException('Unsupported plugins backup version.');
    }
    final disabled = (decoded['disabled'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList() ??
        const <String>[];
    updateDisabledPlugins(disabled);

    await Directory(pluginsDir).create(recursive: true);
    final rawPlugins = (decoded['plugins'] as List<dynamic>?) ?? const [];
    for (final raw in rawPlugins) {
      if (raw is! Map) continue;
      final name = sanitizePluginName(raw['name']?.toString() ?? '');
      if (name.isEmpty) continue;
      final files = (raw['files'] as Map?)?.cast<String, dynamic>() ?? const {};
      final targetDir = Directory(p.join(pluginsDir, name));
      if (await targetDir.exists()) await targetDir.delete(recursive: true);
      await targetDir.create(recursive: true);

      for (final entry in files.entries) {
        final rel = p.posix.normalize(entry.key.replaceAll('\\', '/'));
        if (rel.isEmpty ||
            rel.startsWith('/') ||
            rel == '..' ||
            rel.startsWith('../') ||
            rel.contains('/../')) {
          continue;
        }
        final outFile = File(p.joinAll([targetDir.path, ...rel.split('/')]));
        await outFile.parent.create(recursive: true);
        await outFile.writeAsString(entry.value.toString());
      }
    }
    await listPlugins();
    _emitChanged();
  }

  Future<List<String>> _discoverSkillSlugs(String skillsPath) async {
    final dir = Directory(skillsPath);
    if (!await dir.exists()) return const [];
    final slugs = <String>[];
    await for (final entity in dir.list()) {
      if (entity is! Directory) continue;
      if (await File(p.join(entity.path, 'SKILL.md')).exists()) {
        slugs.add(p.basename(entity.path));
      }
    }
    slugs.sort();
    return slugs;
  }

  Future<int> _countMcpServers(String mcpFilePath) async {
    final file = File(mcpFilePath);
    if (!await file.exists()) return 0;
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map) {
        final servers = decoded['mcpServers'];
        if (servers is Map) return servers.length;
      }
    } catch (_) {}
    return 0;
  }

  Future<List<String>> _listRuleFiles(String rulesPath) async {
    final dir = Directory(rulesPath);
    if (!await dir.exists()) return const [];
    final files = <String>[];
    await for (final entity in dir.list()) {
      if (entity is File && entity.path.endsWith('.md')) {
        files.add(p.basename(entity.path));
      }
    }
    files.sort();
    return files;
  }

  static String sanitizePluginName(String raw) => raw
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9_-]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');

  static bool _isValidPluginName(String name) =>
      name.isNotEmpty &&
      !name.contains('..') &&
      !name.contains('/') &&
      !name.contains('\\') &&
      RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_-]*$').hasMatch(name);

  void _emitChanged() {
    if (!_changedController.isClosed) {
      _changedController.add(null);
    }
  }

  void dispose() {
    _changedController.close();
  }
}
