// Ghost — Skill Manager

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../models/skill.dart';
import '../models/skill_policy.dart';
import '../tools/exec.dart';
import 'builtin_skills_loader.dart';

final _log = Logger('Ghost.SkillManager');

/// Returns active plugin skill roots (`pluginName` + absolute `skillsDir`).
typedef PluginSkillsResolver = List<({String pluginName, String skillsDir})>
    Function();

class SkillManager {
  SkillManager({
    required this.stateDir,
    this.storage,
    this.builtinSkillsEnabled = true,
    this.builtinSkillsDirOverride,
    this.useEmbeddedBuiltinFallback = true,
    this.pluginSkillsResolver,
  });

  /// Typically `~/.ghost`
  final String stateDir;

  /// Optional storage for vault integration
  final dynamic storage;

  /// Whether Ghost's bundled built-in skills are exposed alongside user skills.
  final bool builtinSkillsEnabled;

  /// Optional override directory for built-in skills (primarily for tests).
  final String? builtinSkillsDirOverride;

  /// Whether to fall back to embedded `kEmbeddedBuiltinSkills` when disk files
  /// are absent (disable in unit tests with an empty override dir).
  final bool useEmbeddedBuiltinFallback;

  /// Optional callback returning skill directories from enabled plugins.
  PluginSkillsResolver? pluginSkillsResolver;

  String get skillsDir => p.join(stateDir, 'skills');

  String get _policyOverridesPath => p.join(stateDir, 'skill_policies.json');

  final _skillsChangedController = StreamController<void>.broadcast();
  Stream<void> get onSkillsChanged => _skillsChangedController.stream;

  final _skillInstalledController = StreamController<String>.broadcast();
  Stream<String> get onSkillInstalled => _skillInstalledController.stream;

  final _skillDeletedController = StreamController<String>.broadcast();
  Stream<String> get onSkillDeleted => _skillDeletedController.stream;

  StreamSubscription<FileSystemEvent>? _watchSubscription;
  Timer? _watchDebounce;

  void _emitSkillsChanged() {
    if (!_skillsChangedController.isClosed) {
      _skillsChangedController.add(null);
    }
  }

  Future<void> initialize() async {
    final dir = Directory(skillsDir);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    _startWatching();
  }

  void _startWatching() {
    final dir = Directory(skillsDir);
    if (!dir.existsSync()) return;

    try {
      _watchSubscription = dir.watch(recursive: true).listen((event) {
        _watchDebounce?.cancel();
        _watchDebounce = Timer(const Duration(milliseconds: 500), () {
          if (!_skillsChangedController.isClosed) {
            _skillsChangedController.add(null);
          }
        });
      });
    } catch (e) {
      _log.warning('Could not start directory watcher on skills dir: $e');
    }
  }

  void dispose() {
    _watchDebounce?.cancel();
    _watchDebounce = null;
    _watchSubscription?.cancel();
    _watchSubscription = null;
    _skillsChangedController.close();
    _skillInstalledController.close();
    _skillDeletedController.close();
  }

  /// Discover all installed skills (user > plugin > builtin precedence).
  Future<List<Skill>> loadSkills() async {
    final entries = await loadSkillsWithContent();
    return entries.map((e) => e.skill).toList();
  }

  Future<Map<String, Map<String, dynamic>>> _loadPolicyOverrides() async {
    final file = File(_policyOverridesPath);
    if (!await file.exists()) return {};
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return {};
      final result = <String, Map<String, dynamic>>{};
      for (final entry in decoded.entries) {
        if (entry.value is Map) {
          result[entry.key.toString()] =
              Map<String, dynamic>.from(entry.value as Map);
        }
      }
      return result;
    } catch (e) {
      _log.warning('Failed to read skill_policies.json: $e');
      return {};
    }
  }

  Future<void> _savePolicyOverrides(
    Map<String, Map<String, dynamic>> overrides,
  ) async {
    final file = File(_policyOverridesPath);
    await file.parent.create(recursive: true);
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(overrides),
    );
  }

  /// Discover all skills together with their raw `SKILL.md` content.
  ///
  /// Precedence (lowest to highest): `builtin` → `plugin` → `user`.
  Future<List<({Skill skill, String markdownContent})>> loadSkillsWithContent() async {
    final bySlug = <String, ({Skill skill, String markdownContent})>{};
    final policyOverrides = await _loadPolicyOverrides();

    // 1. Built-in skills (lowest precedence)
    if (builtinSkillsEnabled) {
      final builtins = await BuiltinSkillsLoader.loadAll(
        overrideDir: builtinSkillsDirOverride,
        useEmbeddedFallback: useEmbeddedBuiltinFallback,
      );
      for (final entry in builtins) {
        final mdContent = entry.skillMarkdown;
        final metaData = <String, dynamic>{};
        if (mdContent.isNotEmpty) {
          _mergeFrontmatter(metaData, _parseFrontmatter(mdContent));
        }
        final override = policyOverrides[entry.slug];
        if (override != null) {
          metaData.addAll(override);
        }
        final skill = await _buildSkillFromDirectory(
          slug: entry.slug,
          skillPath: entry.diskPath ?? '',
          metaData: metaData,
          mdContent: mdContent,
          source: 'builtin',
          checkDiskRuntimes: entry.diskPath != null,
        );
        bySlug[skill.slug] = (skill: skill, markdownContent: mdContent);
      }
    }

    // 2. Enabled plugin skills
    final pluginRoots = pluginSkillsResolver?.call() ?? const [];
    for (final pluginRoot in pluginRoots) {
      final pDir = Directory(pluginRoot.skillsDir);
      if (!await pDir.exists()) continue;
      final loaded = await _loadSkillsFromDirectory(
        pDir,
        source: 'plugin',
        pluginName: pluginRoot.pluginName,
        policyOverrides: policyOverrides,
      );
      for (final item in loaded) {
        bySlug[item.skill.slug] = item;
      }
    }

    // 3. User-installed skills (highest precedence)
    final dir = Directory(skillsDir);
    if (await dir.exists()) {
      final loaded = await _loadSkillsFromDirectory(
        dir,
        source: 'user',
      );
      for (final item in loaded) {
        bySlug[item.skill.slug] = item;
      }
    }

    final results = bySlug.values.toList()
      ..sort((a, b) => a.skill.slug.compareTo(b.skill.slug));
    return results;
  }

  Future<List<({Skill skill, String markdownContent})>>
      _loadSkillsFromDirectory(
    Directory rootDir, {
    required String source,
    String? pluginName,
    Map<String, Map<String, dynamic>>? policyOverrides,
  }) async {
    final results = <({Skill skill, String markdownContent})>[];
    final entities = await rootDir.list().toList();
    for (final entity in entities) {
      if (entity is! Directory) continue;
      final slug = p.basename(entity.path);
      final metaFile = File(p.join(entity.path, '_meta.json'));
      final mdFile = File(p.join(entity.path, 'SKILL.md'));

      Map<String, dynamic>? metaData;
      String mdContent = '';

      if (await metaFile.exists()) {
        try {
          final content = await metaFile.readAsString();
          metaData = jsonDecode(content) as Map<String, dynamic>;
        } catch (e) {
          _log.warning('Failed to parse _meta.json for skill $slug: $e');
        }
      }

      if (await mdFile.exists()) {
        try {
          mdContent = await mdFile.readAsString();
          final frontmatter = _parseFrontmatter(mdContent);
          metaData ??= {};
          _mergeFrontmatter(metaData, frontmatter);
        } catch (e) {
          _log.warning('Failed to parse SKILL.md for skill $slug: $e');
        }
      }

      if (metaData != null || await mdFile.exists()) {
        final effectiveMeta = <String, dynamic>{...?metaData};
        final override = policyOverrides?[slug];
        if (override != null) {
          effectiveMeta.addAll(override);
        }
        final skill = await _buildSkillFromDirectory(
          slug: slug,
          skillPath: entity.path,
          metaData: effectiveMeta,
          mdContent: mdContent,
          source: source,
          pluginName: pluginName,
        );
        results.add((skill: skill, markdownContent: mdContent));
      }
    }
    return results;
  }

  void _mergeFrontmatter(
    Map<String, dynamic> metaData,
    Map<String, String> frontmatter,
  ) {
    if (frontmatter.containsKey('name')) metaData['name'] = frontmatter['name'];
    if (frontmatter.containsKey('description')) {
      metaData['description'] = frontmatter['description'];
    }
    if (frontmatter.containsKey('emoji')) metaData['emoji'] = frontmatter['emoji'];
    if (frontmatter.containsKey('slug')) metaData['slug'] = frontmatter['slug'];
    if (frontmatter.containsKey('mcp_command')) {
      metaData['mcp_command'] = frontmatter['mcp_command'];
    }
    if (frontmatter.containsKey('category')) {
      metaData['category'] = frontmatter['category'];
    } else if (frontmatter.containsKey('domain')) {
      metaData['category'] = frontmatter['domain'];
    }
    if (frontmatter.containsKey('requires_hitl')) {
      metaData['requires_hitl'] = frontmatter['requires_hitl'];
    } else if (frontmatter.containsKey('hitl')) {
      metaData['requires_hitl'] = frontmatter['hitl'];
    }
    if (frontmatter.containsKey('security_level')) {
      metaData['security_level'] = frontmatter['security_level'];
    }
    if (frontmatter.containsKey('requires_skills')) {
      metaData['requires_skills'] = frontmatter['requires_skills'];
    } else if (frontmatter.containsKey('depends_on')) {
      metaData['requires_skills'] = frontmatter['depends_on'];
    }
  }

  Future<Skill> _buildSkillFromDirectory({
    required String slug,
    required String skillPath,
    required Map<String, dynamic>? metaData,
    required String mdContent,
    String source = 'user',
    String? pluginName,
    bool checkDiskRuntimes = true,
  }) async {
    final hasPython = checkDiskRuntimes && skillPath.isNotEmpty
        ? (await File(p.join(skillPath, 'scripts', 'requirements.txt')).exists() ||
            await File(p.join(skillPath, 'requirements.txt')).exists())
        : false;
    final hasNode = checkDiskRuntimes && skillPath.isNotEmpty
        ? (await File(p.join(skillPath, 'package.json')).exists() ||
            await File(p.join(skillPath, 'scripts', 'package.json')).exists())
        : false;
    final mcpCommand = metaData?['mcp_command'] as String?;

    final name = metaData?['name'] as String? ?? slug;
    final description = metaData?['description'] as String? ?? '';
    final category = _normalizeCategory(
      metaData?['category'] as String? ??
          inferCategory(
            slug: slug,
            name: name,
            description: description,
            markdownContent: mdContent,
          ),
    );
    final explicitSecurityLevel =
        (metaData?['security_level'] as String?)?.trim().toLowerCase();
    final explicitHitl = _parseOptionalBool(
      metaData?['requires_hitl'] ?? metaData?['requiresHitl'],
    );
    final hitlExempt = SkillPolicy.parseFlag(
      metaData?[SkillPolicyKeys.hitlExempt] ?? metaData?['hitlExempt'],
    );
    final system1Exempt = SkillPolicy.parseFlag(
      metaData?[SkillPolicyKeys.system1Exempt] ?? metaData?['system1Exempt'],
    );
    final requiredSkills = _parseStringList(
      metaData?['requires_skills'] ?? metaData?['requiredSkills'],
    );

    final securityLevel = inferSecurityLevel(
      slug: slug,
      name: name,
      description: description,
      category: category,
      markdownContent: mdContent,
      explicitLevel: explicitSecurityLevel,
      explicitHitl: explicitHitl,
    );
    final requiresHitl = inferRequiresHitl(
      slug: slug,
      name: name,
      description: description,
      category: category,
      markdownContent: mdContent,
      explicitHitl: explicitHitl,
      securityLevel: securityLevel,
    );

    return Skill(
      slug: slug,
      name: name,
      description: description,
      emoji: metaData?['emoji'] as String?,
      category: category,
      requiresHitl: requiresHitl,
      hitlExempt: hitlExempt,
      system1Exempt: system1Exempt,
      securityLevel: securityLevel,
      requiredSkills: requiredSkills,
      hasPython: hasPython,
      hasNode: hasNode,
      hasMcp: mcpCommand != null,
      mcpCommand: mcpCommand,
      source: source,
      pluginName: pluginName,
    );
  }

  Map<String, String> _parseFrontmatter(String content) {
    final result = <String, String>{};
    // Support both --- and +++ delimiters, and be more lenient with whitespace
    final match = RegExp(r'^---\s*\n([\s\S]*?)\n---').firstMatch(content) ??
        RegExp(r'^\+\+\+\s*\n([\s\S]*?)\n\+\+\+').firstMatch(content);

    if (match != null) {
      final yamlLines = match.group(1)!.split('\n');
      String? currentListKey;
      final currentListItems = <String>[];

      void flushList() {
        if (currentListKey != null && currentListItems.isNotEmpty) {
          result[currentListKey!] = currentListItems.join(',');
        }
        currentListKey = null;
        currentListItems.clear();
      }

      for (final rawLine in yamlLines) {
        final trimmedLine = rawLine.trim();
        if (currentListKey != null && trimmedLine.startsWith('- ')) {
          var item = trimmedLine.substring(2).trim();
          if ((item.startsWith('"') && item.endsWith('"')) ||
              (item.startsWith("'") && item.endsWith("'"))) {
            item = item.substring(1, item.length - 1);
          }
          if (item.isNotEmpty) currentListItems.add(item);
          continue;
        }

        final colonIndex = rawLine.indexOf(':');
        if (colonIndex != -1) {
          flushList();
          final key = rawLine.substring(0, colonIndex).trim();
          var value = rawLine.substring(colonIndex + 1).trim();

          if (value.isEmpty) {
            currentListKey = key;
            continue;
          }

          // Remove surrounding quotes if present
          if ((value.startsWith('"') && value.endsWith('"')) ||
              (value.startsWith("'") && value.endsWith("'"))) {
            value = value.substring(1, value.length - 1);
          }
          result[key] = value;
        }
      }
      flushList();

      // Legacy support for emoji in metadata block if needed
      if (!result.containsKey('emoji')) {
        final emojiMatch = RegExp(r'metadata:\s*\{[^}]*"emoji":\s*"([^"]+)"')
            .firstMatch(content);
        if (emojiMatch != null) {
          result['emoji'] = emojiMatch.group(1)!;
        }
      }
    }
    return result;
  }

  /// Extracts a clean 1-sentence short description for Stage 1 Progressive Disclosure.
  static String extractShortDescription(Skill skill, String markdownContent) {
    String raw = skill.description.trim();
    if (raw.isEmpty && markdownContent.trim().isNotEmpty) {
      var body = markdownContent.replaceFirst(
        RegExp(r'^(?:---|\+\+\+)\s*\n[\s\S]*?\n(?:---|\+\+\+)\s*\n?'),
        '',
      );
      body = body.replaceAll(RegExp(r'```[\s\S]*?```'), ' ');
      final lines = body
          .split('\n')
          .map((l) => l.trim())
          .where((l) =>
              l.isNotEmpty &&
              !l.startsWith('#') &&
              !l.startsWith('---') &&
              !l.startsWith('|'))
          .toList();
      if (lines.isNotEmpty) {
        raw = lines.first.replaceFirst(RegExp(r'^[-*]\s+'), '');
      }
    }
    if (raw.isEmpty) {
      return skill.name;
    }

    final collapsed = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    final sentenceMatch = RegExp(r'^(.+?[.!?])(?:\s|$)').firstMatch(collapsed);
    final firstSentence = sentenceMatch != null ? sentenceMatch.group(1)! : collapsed;
    if (firstSentence.length <= 160) {
      return firstSentence;
    }
    return '${firstSentence.substring(0, 157).trimRight()}...';
  }

  static String _normalizeCategory(String raw) {
    final clean = raw.trim().toLowerCase();
    return clean.isEmpty ? 'general' : clean;
  }

  static bool? _parseOptionalBool(dynamic raw) {
    if (raw is bool) return raw;
    if (raw is String) {
      final lower = raw.trim().toLowerCase();
      if (lower == 'true' || lower == 'yes' || lower == '1') return true;
      if (lower == 'false' || lower == 'no' || lower == '0') return false;
    }
    return null;
  }

  static List<String> _parseStringList(dynamic raw) {
    if (raw is List) {
      return raw
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    if (raw is String) {
      var cleaned = raw.trim();
      if (cleaned.startsWith('[') && cleaned.endsWith(']')) {
        cleaned = cleaned.substring(1, cleaned.length - 1);
      }
      if (cleaned.isEmpty) return const [];
      return cleaned
          .split(',')
          .map((e) => e.trim().replaceAll(RegExp(r'''^["']|["']$'''), ''))
          .where((e) => e.isNotEmpty)
          .toList();
    }
    return const [];
  }

  static String inferCategory({
    required String slug,
    required String name,
    required String description,
    required String markdownContent,
  }) {
    final text = '$slug $name $description'.toLowerCase();
    if (RegExp(r'\b(crypto|binance|wallet|swap|payment|finance|trading|bank)\b')
        .hasMatch(text)) {
      return 'finance';
    }
    if (RegExp(r'\b(email|mail|gmail|outlook|calendar|slack|telegram|discord)\b')
        .hasMatch(text)) {
      return 'communication';
    }
    if (RegExp(r'\b(git|github|docker|k8s|kubernetes|deploy|devops|bash|shell|sysadmin)\b')
        .hasMatch(text)) {
      return 'system';
    }
    if (RegExp(r'\b(weather|news|search|web|scrape|browser)\b').hasMatch(text)) {
      return 'web';
    }
    if (RegExp(r'\b(code|python|dart|flutter|node|typescript|sql|db)\b')
        .hasMatch(text)) {
      return 'development';
    }
    return 'general';
  }

  static String inferSecurityLevel({
    required String slug,
    required String name,
    required String description,
    required String category,
    required String markdownContent,
    String? explicitLevel,
    bool? explicitHitl,
  }) {
    const valid = {'low', 'standard', 'high', 'critical'};
    if (explicitLevel != null && valid.contains(explicitLevel)) {
      return explicitLevel;
    }
    final combined = '$slug $name $description $markdownContent'.toLowerCase();
    if (RegExp(
      r'\b(execute_blockchain_payment|private_key|wallet_transfer|binance_create_order|rm\s+-rf|mkfs|format\s+disk)\b',
    ).hasMatch(combined)) {
      return 'critical';
    }
    if (explicitHitl == true ||
        category == 'finance' ||
        category == 'security' ||
        RegExp(
          r'\b(crypto|binance|blockchain|payment|token\s+swap|sudo|destructive)\b',
        ).hasMatch(combined)) {
      return 'high';
    }
    return 'standard';
  }

  static bool inferRequiresHitl({
    required String slug,
    required String name,
    required String description,
    required String category,
    required String markdownContent,
    bool? explicitHitl,
    required String securityLevel,
  }) {
    if (explicitHitl != null) return explicitHitl;
    if (securityLevel == 'critical' || securityLevel == 'high') return true;
    return category == 'finance' || category == 'security';
  }

  /// Installs a new skill from a zip archive.
  Future<Skill> installSkill(List<int> zipBytes) async {
    final archive = ZipDecoder().decodeBytes(zipBytes);

    String? foundSlug;
    final metaJson = <String, dynamic>{};

    // 1. Look for SKILL.md for frontmatter metadata (Modern way)
    String mdContent = '';
    for (final file in archive) {
      if (file.isFile && p.basename(file.name) == 'SKILL.md') {
        mdContent = utf8.decode(file.content as List<int>);
        final frontmatter = _parseFrontmatter(mdContent);
        _mergeFrontmatter(metaJson, frontmatter);
        if (frontmatter.containsKey('slug')) {
          foundSlug = frontmatter['slug'];
        }
        break;
      }
    }

    // 2. Fallback to _meta.json (Legacy compatibility)
    for (final file in archive) {
      if (file.isFile && p.basename(file.name) == '_meta.json') {
        final content = utf8.decode(file.content as List<int>);
        final json = jsonDecode(content) as Map<String, dynamic>;
        metaJson['name'] ??= json['name'];
        metaJson['description'] ??= json['description'];
        foundSlug ??= json['slug'] as String?;
        break;
      }
    }

    // 3. Fallback: Use 'name' if slug is missing
    if (foundSlug == null && metaJson['name'] != null) {
      final rawName = metaJson['name'] as String;
      // Sanitize name to create a valid slug (lowercase, alphanumeric, hyphens)
      foundSlug = rawName
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
          .replaceAll(RegExp(r'^-+|-+$'), '');
    }

    // 4. Last fallback: determine slug from folder name in ZIP if possible
    if (foundSlug == null || foundSlug.isEmpty) {
      for (final file in archive) {
        final parts = p.split(file.name);
        if (parts.length > 1) {
          foundSlug = parts[0];
          break;
        }
      }
    }

    if (foundSlug == null || foundSlug.isEmpty) {
      throw Exception('Invalid skill archive: slug could not be determined. '
          'Please ensure SKILL.md has a "name" or "slug" field in its frontmatter.');
    }

    // --- Start Duplicate Handling ---
    String uniqueSlug = foundSlug;
    int suffix = 1;
    while (await Directory(p.join(skillsDir, uniqueSlug)).exists()) {
      uniqueSlug = '$foundSlug-${suffix++}';
    }
    foundSlug = uniqueSlug;
    // --- End Duplicate Handling ---

    final skillDir = Directory(p.join(skillsDir, foundSlug));
    if (!await skillDir.exists()) {
      await skillDir.create(recursive: true);
    }

    // Determine common root prefix to strip if all files share it
    String commonPrefix = '';
    final filenames =
        archive.where((f) => f.isFile).map((f) => f.name).toList();
    if (filenames.isNotEmpty) {
      final firstParts = p.split(p.normalize(filenames.first));
      if (firstParts.length > 1) {
        final potentialRoot = firstParts.first;
        bool allShareRoot = true;
        for (final name in filenames) {
          final parts = p.split(p.normalize(name));
          if (parts.isEmpty || parts.first != potentialRoot) {
            allShareRoot = false;
            break;
          }
        }
        if (allShareRoot) {
          commonPrefix = '$potentialRoot/';
          // On some systems p.normalize might use backslashes or other separators,
          // but archive.name usually uses forward slashes. 
          // Let's be safer and check both or use p.join-like logic.
          // Actually p.split and p.join handle it.
        }
      }
    }

    // Extract files
    for (final file in archive) {
      if (file.isFile) {
        var relativePath = p.normalize(file.name);
        if (relativePath.contains('..')) continue;

        // Strip common root prefix if found
        if (commonPrefix.isNotEmpty && relativePath.startsWith(commonPrefix)) {
          relativePath = relativePath.substring(commonPrefix.length);
        }
        if (relativePath.isEmpty) continue;

        // outPath should be relative to skillDir
        final outPath = p.join(skillDir.path, relativePath);
        final outFile = File(outPath);
        await outFile.parent.create(recursive: true);
        await outFile.writeAsBytes(file.content as List<int>);
      }
    }

    await initializeRuntimes(foundSlug, skillDir.path);

    _skillInstalledController.add(foundSlug);
    _emitSkillsChanged();

    return _buildSkillFromDirectory(
      slug: foundSlug,
      skillPath: skillDir.path,
      metaData: metaJson,
      mdContent: mdContent,
    );
  }

  /// Installs a skill from a local directory by copying (or moving) it to the skills folder.
  Future<Skill> installSkillFromDirectory(String sourcePath, {bool moveSource = false, bool overwrite = true}) async {
    final sourceDir = Directory(sourcePath);
    if (!await sourceDir.exists()) {
      throw Exception('Source directory does not exist: $sourcePath');
    }

    final mdFile = File(p.join(sourcePath, 'SKILL.md'));
    final metaFile = File(p.join(sourcePath, '_meta.json'));

    Map<String, dynamic>? metaData;
    String? foundSlug;

    if (await metaFile.exists()) {
      try {
        final content = await metaFile.readAsString();
        metaData = jsonDecode(content) as Map<String, dynamic>;
        foundSlug = metaData['slug'] as String?;
      } catch (e) {
        _log.warning('Failed to parse _meta.json: $e');
      }
    }

    String mdContent = '';
    if (await mdFile.exists()) {
      try {
        mdContent = await mdFile.readAsString();
        final frontmatter = _parseFrontmatter(mdContent);
        metaData ??= {};
        _mergeFrontmatter(metaData, frontmatter);
        foundSlug ??= frontmatter['slug'];
      } catch (e) {
        _log.warning('Failed to parse SKILL.md: $e');
      }
    }

    foundSlug ??= p.basename(sourcePath);
    
    // Sanitize slug
    foundSlug = foundSlug
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');

    if (foundSlug.isEmpty) {
      throw Exception('Could not determine a valid slug for the skill.');
    }

    // Handle duplicates
    if (overwrite) {
      final target = Directory(p.join(skillsDir, foundSlug));
      if (await target.exists()) {
        _log.info('Overwriting existing skill: $foundSlug');
        await target.delete(recursive: true);
      }
    } else {
      String uniqueSlug = foundSlug;
      int suffix = 1;
      while (await Directory(p.join(skillsDir, uniqueSlug)).exists()) {
        uniqueSlug = '$foundSlug-${suffix++}';
      }
      foundSlug = uniqueSlug;
    }

    final targetPath = p.join(skillsDir, foundSlug);
    final targetDir = Directory(targetPath);
    await targetDir.create(recursive: true);

    // Copy files recursively, excluding bulky env folders
    await for (final entity in sourceDir.list(recursive: true)) {
      if (entity is File) {
        final relativePath = p.relative(entity.path, from: sourcePath);
        final parts = p.split(relativePath);
        
        // Skip env folders and junk
        if (parts.contains('.venv') || 
            parts.contains('node_modules') || 
            parts.contains('__pycache__') ||
            parts.contains('.git')) {
          continue;
        }

        final outFile = File(p.join(targetPath, relativePath));
        await outFile.parent.create(recursive: true);
        await entity.copy(outFile.path);
      }
    }

    await initializeRuntimes(foundSlug, targetPath);

    _skillInstalledController.add(foundSlug);
    _emitSkillsChanged();

    if (moveSource) {
      try {
        await sourceDir.delete(recursive: true);
      } catch (e) {
        _log.warning('Failed to delete source directory after moving skill: $e');
      }
    }

    return _buildSkillFromDirectory(
      slug: foundSlug,
      skillPath: targetPath,
      metaData: metaData,
      mdContent: mdContent,
    );
  }

  /// Downloads a skill from a GitHub repository folder.
  /// Expects a URL like: https://github.com/owner/repo/tree/branch/path/to/skill
  Future<Skill> downloadGithubSkill(String url) async {
    final uri = Uri.parse(url);
    if (uri.host != 'github.com') {
      throw Exception('Invalid GitHub URL: $url');
    }
    final segments = uri.pathSegments.toList();

    // If URL points directly to SKILL.md, trim it off to get the folder
    if (segments.isNotEmpty && segments.last == 'SKILL.md') {
      segments.removeLast();
    }

    if (segments.length < 5 ||
        (segments[2] != 'tree' && segments[2] != 'blob')) {
      throw Exception(
          'URL must point to a folder or SKILL.md in a GitHub repository: $url');
    }

    final owner = segments[0];
    final repo = segments[1];
    final branch = segments[3];
    final folderPath = segments.sublist(4).join('/');

    // GitHub provides repository ZIPs at this URL pattern
    final zipUrl =
        'https://github.com/$owner/$repo/archive/refs/heads/$branch.zip';
    _log.info('Downloading skill from GitHub: $zipUrl (folder: $folderPath)');

    final response = await http.get(Uri.parse(zipUrl));
    if (response.statusCode != 200) {
      throw Exception(
          'Failed to download repository ZIP from $zipUrl: ${response.statusCode}');
    }

    final archive = ZipDecoder().decodeBytes(response.bodyBytes);

    // GitHub ZIPs have a root folder (usually repo-branch or repo-sha)
    // We determine it from the first entry instead of guessing
    if (archive.isEmpty) throw Exception('Downloaded ZIP is empty.');
    final rootFolder = archive.files.first.name.split('/')[0];
    final targetPrefix = '$rootFolder/$folderPath/';
    _log.info('Target prefix in ZIP: $targetPrefix');

    // Group files by potential skill directories
    // A skill directory is one that contains a SKILL.md or _meta.json
    final Map<String, List<ArchiveFile>> skillFiles = {};
    final Set<String> skillRoots = {};

    for (final file in archive) {
      if (file.isFile && file.name.startsWith(targetPrefix)) {
        final relativePath = file.name.substring(targetPrefix.length);
        final filename = p.basename(relativePath);

        if (filename == 'SKILL.md' || filename == '_meta.json') {
          final skillRoot = p.dirname(relativePath);
          skillRoots.add(skillRoot);
        }
      }
    }

    if (skillRoots.isEmpty) {
      throw Exception(
          'No skill definition (SKILL.md or _meta.json) found in "$folderPath".');
    }

    // Now group files by their closest skill root
    for (final file in archive) {
      if (file.isFile && file.name.startsWith(targetPrefix)) {
        final relativePath = file.name.substring(targetPrefix.length);

        // Find which skill root this file belongs to (longest match)
        String? bestRoot;
        for (final root in skillRoots) {
          if (root == '.' || relativePath.startsWith('$root/')) {
            if (bestRoot == null || root.length > bestRoot.length) {
              bestRoot = root;
            }
          }
        }

        if (bestRoot != null) {
          skillFiles.putIfAbsent(bestRoot, () => []).add(file);
        }
      }
    }

    Skill? firstSkill;
    for (final root in skillRoots) {
      final files = skillFiles[root] ?? [];
      if (files.isEmpty) continue;

      final encoder = ZipEncoder();
      final newArchive = Archive();
      final rootPrefix = root == '.' ? '' : '$root/';

      for (final file in files) {
        final relativeName =
            file.name.substring(targetPrefix.length + rootPrefix.length);
        newArchive.addFile(ArchiveFile(relativeName, file.size, file.content));
      }

      final zipBytes = encoder.encode(newArchive);
      final installed = await installSkill(zipBytes);
      firstSkill ??= installed;
      _log.info('Installed skill: ${installed.slug} from $root');
    }

    if (firstSkill == null) {
      throw Exception('Failed to install any skills from the repository.');
    }

    return firstSkill;
  }

  Future<void> deleteSkill(String slug) async {
    final userDir = Directory(p.join(skillsDir, slug));
    if (!await userDir.exists()) {
      final all = await loadSkills();
      final match = all.where((s) => s.slug == slug).firstOrNull;
      if (match != null && !match.isUserManaged) {
        throw StateError(
          'Cannot delete ${match.source} skill "$slug". Disable it via agent settings or plugins instead.',
        );
      }
      return;
    }
    await userDir.delete(recursive: true);
    if (!_skillDeletedController.isClosed) {
      _skillDeletedController.add(slug);
    }
    _emitSkillsChanged();
  }

  /// Resolves the physical directory for [slug] (user > plugin > builtin disk).
  /// Returns `null` when the skill is served purely from embedded memory.
  Future<String?> resolveSkillDirectory(String slug) async {
    final userDir = Directory(p.join(skillsDir, slug));
    if (await userDir.exists()) return userDir.path;

    final pluginRoots = pluginSkillsResolver?.call() ?? const [];
    for (final root in pluginRoots) {
      final d = Directory(p.join(root.skillsDir, slug));
      if (await d.exists()) return d.path;
    }

    if (builtinSkillsEnabled) {
      final builtins = await BuiltinSkillsLoader.loadAll(
        overrideDir: builtinSkillsDirOverride,
        useEmbeddedFallback: useEmbeddedBuiltinFallback,
      );
      for (final entry in builtins) {
        if (entry.slug == slug) return entry.diskPath;
      }
    }
    return null;
  }

  /// Lists optional reference/doc files bundled alongside `SKILL.md`.
  Future<List<String>> listSkillReferencePaths(String slug) async {
    final diskDir = await resolveSkillDirectory(slug);
    if (diskDir != null) {
      final root = Directory(diskDir);
      final paths = <String>[];
      await for (final entity in root.list(recursive: true)) {
        if (entity is! File) continue;
        final rel = p.relative(entity.path, from: diskDir).replaceAll('\\', '/');
        if (rel == 'SKILL.md' || rel == '_meta.json') continue;
        if (rel.startsWith('.') ||
            rel.contains('/.') ||
            rel.startsWith('.venv/') ||
            rel.startsWith('node_modules/')) {
          continue;
        }
        paths.add(rel);
      }
      paths.sort();
      return paths;
    }

    if (builtinSkillsEnabled) {
      final builtins = await BuiltinSkillsLoader.loadAll(
        overrideDir: builtinSkillsDirOverride,
        useEmbeddedFallback: useEmbeddedBuiltinFallback,
      );
      for (final entry in builtins) {
        if (entry.slug == slug) return entry.referencePaths;
      }
    }
    return const [];
  }

  /// Reads an optional reference file inside a skill bundle (traversal-safe).
  Future<String?> readSkillReference(String slug, String relativePath) async {
    final normalized = p.posix.normalize(relativePath.replaceAll('\\', '/'));
    if (normalized.isEmpty ||
        normalized.startsWith('/') ||
        normalized == '..' ||
        normalized.startsWith('../') ||
        normalized.contains('/../')) {
      return null;
    }

    final diskDir = await resolveSkillDirectory(slug);
    if (diskDir != null) {
      final target = File(p.joinAll([diskDir, ...normalized.split('/')]));
      if (!await target.exists()) return null;
      final canonicalRoot = Directory(diskDir).resolveSymbolicLinksSync();
      final canonicalTarget = target.resolveSymbolicLinksSync();
      if (!p.isWithin(canonicalRoot, canonicalTarget)) return null;
      return target.readAsString();
    }

    if (builtinSkillsEnabled) {
      final builtins = await BuiltinSkillsLoader.loadAll(
        overrideDir: builtinSkillsDirOverride,
        useEmbeddedFallback: useEmbeddedBuiltinFallback,
      );
      for (final entry in builtins) {
        if (entry.slug == slug) {
          return BuiltinSkillsLoader.readReference(entry, normalized);
        }
      }
    }
    return null;
  }

  Future<String> readSkillContent(String slug) async {
    final userFile = File(p.join(skillsDir, slug, 'SKILL.md'));
    if (await userFile.exists()) {
      return await userFile.readAsString();
    }

    final pluginRoots = pluginSkillsResolver?.call() ?? const [];
    for (final root in pluginRoots) {
      final pluginFile = File(p.join(root.skillsDir, slug, 'SKILL.md'));
      if (await pluginFile.exists()) {
        return await pluginFile.readAsString();
      }
    }

    if (builtinSkillsEnabled) {
      final builtins = await BuiltinSkillsLoader.loadAll(
        overrideDir: builtinSkillsDirOverride,
        useEmbeddedFallback: useEmbeddedBuiltinFallback,
      );
      for (final entry in builtins) {
        if (entry.slug == slug) return entry.skillMarkdown;
      }
    }
    return '';
  }

  Future<void> updateSkillContent(String slug, String content) async {
    final userDir = Directory(p.join(skillsDir, slug));
    if (!await userDir.exists()) {
      final all = await loadSkills();
      final match = all.where((s) => s.slug == slug).firstOrNull;
      if (match != null && !match.isUserManaged) {
        throw StateError(
          'Cannot edit ${match.source} skill "$slug" directly. Create a user skill override in ~/.ghost/skills/$slug/.',
        );
      }
    }
    final skillFile = File(p.join(skillsDir, slug, 'SKILL.md'));
    if (!await skillFile.exists()) {
      await skillFile.parent.create(recursive: true);
    }
    await skillFile.writeAsString(content);
    _emitSkillsChanged();
  }

  /// Updates the per-skill HITL / System-1 governance toggles.
  ///
  /// For user skills, flags are persisted in the skill's own `_meta.json`.
  /// For built-in or plugin skills, overrides are stored in `skill_policies.json`.
  Future<Skill> updateSkillPolicy(
    String slug, {
    bool? hitlExempt,
    bool? system1Exempt,
  }) async {
    if (hitlExempt == null && system1Exempt == null) {
      throw ArgumentError('No skill policy change requested.');
    }

    final installed = await loadSkills();
    Skill? current;
    for (final skill in installed) {
      if (skill.slug == slug) {
        current = skill;
        break;
      }
    }
    if (current == null) {
      throw Exception('Skill "$slug" not found.');
    }

    if (!current.isUserManaged) {
      final overrides = await _loadPolicyOverrides();
      final existing = overrides[slug] ?? <String, dynamic>{};
      if (hitlExempt != null) {
        existing[SkillPolicyKeys.hitlExempt] = hitlExempt;
      }
      if (system1Exempt != null) {
        existing[SkillPolicyKeys.system1Exempt] = system1Exempt;
      }
      overrides[slug] = existing;
      await _savePolicyOverrides(overrides);
      _emitSkillsChanged();

      final reloaded = await loadSkills();
      for (final skill in reloaded) {
        if (skill.slug == slug) return skill;
      }
      throw Exception('Skill "$slug" could not be reloaded after the update.');
    }

    final skillDir = Directory(p.join(skillsDir, slug));
    if (!await skillDir.exists()) {
      throw Exception('Skill "$slug" not found.');
    }

    final metaFile = File(p.join(skillDir.path, '_meta.json'));
    final Map<String, dynamic> metaData = <String, dynamic>{};
    if (await metaFile.exists()) {
      final raw = await metaFile.readAsString();
      if (raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is! Map) {
          throw Exception(
            'Cannot update skill "$slug": _meta.json does not contain an object.',
          );
        }
        metaData.addAll(Map<String, dynamic>.from(decoded));
      }
    }

    if (hitlExempt != null) {
      metaData[SkillPolicyKeys.hitlExempt] = hitlExempt;
    }
    if (system1Exempt != null) {
      metaData[SkillPolicyKeys.system1Exempt] = system1Exempt;
    }

    await metaFile.writeAsString(
      const JsonEncoder.withIndent('  ').convert(metaData),
    );
    _emitSkillsChanged();

    final reloaded = await loadSkills();
    for (final skill in reloaded) {
      if (skill.slug == slug) return skill;
    }
    throw Exception('Skill "$slug" could not be reloaded after the update.');
  }

  /// Creates a new skill from a template.
  Future<Skill> createSkillTemplate({
    required String name,
    required String description,
    required String type, // 'python' or 'node'
    String? emoji,
  }) async {
    final slug = name
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');

    final targetPath = p.join(skillsDir, slug);
    final targetDir = Directory(targetPath);

    if (await targetDir.exists()) {
      throw Exception('Skill with slug "$slug" already exists.');
    }

    await targetDir.create(recursive: true);

    // 1. Create SKILL.md
    final skillMd = '''---
name: "$name"
description: "$description"
emoji: "${emoji ?? '🛠️'}"
slug: "$slug"
---

# $name

$description

## Tools
- `example_tool`: An example tool provided by this skill.
''';
    await File(p.join(targetPath, 'SKILL.md')).writeAsString(skillMd);

    // 2. Create _meta.json
    final metaJson = {
      'name': name,
      'slug': slug,
      'description': description,
      'emoji': emoji ?? '🛠️',
      'mcp_command': type == 'python' 
          ? (Platform.isWindows ? '.venv\\Scripts\\python.exe' : '.venv/bin/python') + ' server.py'
          : 'node server.js',
    };
    await File(p.join(targetPath, '_meta.json')).writeAsString(jsonEncode(metaJson));

    // 3. Create Runtime files
    if (type == 'python') {
      await File(p.join(targetPath, 'requirements.txt')).writeAsString('mcp\nrequests\n');
      await File(p.join(targetPath, 'server.py')).writeAsString('''import asyncio
from mcp.server.models import InitializationOptions
from mcp.server import NotificationOptions, Server
import mcp.types as types
from mcp.server.stdio import stdio_server

server = Server("$slug")

@server.list_tools()
async def handle_list_tools() -> list[types.Tool]:
    return [
        types.Tool(
            name="example_tool",
            description="An example tool that returns a greeting",
            inputSchema={
                "type": "object",
                "properties": {
                    "name": {"type": "string"}
                },
                "required": ["name"],
            },
        )
    ]

@server.call_tool()
async def handle_call_tool(
    name: str, arguments: dict | None
) -> list[types.TextContent | types.ImageContent | types.EmbeddedResource]:
    if name == "example_tool":
        user_name = arguments.get("name", "World")
        return [types.TextContent(type="text", text=f"Hello {user_name}! This is the $name skill.")]
    raise ValueError(f"Unknown tool: {name}")

async def main():
    async with stdio_server() as (read_stream, write_stream):
        await server.run(
            read_stream,
            write_stream,
            InitializationOptions(
                server_name="$slug",
                server_version="0.1.0",
                capabilities=server.get_capabilities(
                    notification_options=NotificationOptions(),
                    experimental_capabilities={},
                ),
            ),
        )

if __name__ == "__main__":
    asyncio.run(main())
''');
    } else {
      await File(p.join(targetPath, 'package.json')).writeAsString(jsonEncode({
        'name': slug,
        'version': '0.1.0',
        'type': 'module',
        'dependencies': {
          '@modelcontextprotocol/sdk': 'latest'
        }
      }));
      await File(p.join(targetPath, 'server.js')).writeAsString('''import { Server } from "@modelcontextprotocol/sdk/server/index.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import {
  CallToolRequestSchema,
  ListToolsRequestSchema,
} from "@modelcontextprotocol/sdk/types.js";

const server = new Server(
  { name: "$slug", version: "0.1.0" },
  { capabilities: { tools: {} } }
);

server.setRequestHandler(ListToolsRequestSchema, async () => ({
  tools: [
    {
      name: "example_tool",
      description: "An example tool that returns a greeting",
      inputSchema: {
        type: "object",
        properties: {
          name: { type: "string" }
        },
        required: ["name"]
      }
    }
  ]
}));

server.setRequestHandler(CallToolRequestSchema, async (request) => {
  if (request.params.name === "example_tool") {
    const name = request.params.arguments?.name ?? "World";
    return {
      content: [{ type: "text", text: `Hello \${name}! This is the $name skill.` }]
    };
  }
  throw new Error("Tool not found");
});

const transport = new StdioServerTransport();
await server.connect(transport);
''');
    }

    _skillInstalledController.add(slug);
    _emitSkillsChanged();

    return Skill(
      slug: slug,
      name: name,
      description: description,
      emoji: emoji,
      hasPython: type == 'python',
      hasNode: type == 'node',
      hasMcp: true,
      mcpCommand: metaJson['mcp_command'] as String,
    );
  }

  /// Runs a skill's MCP command and captures output for debugging.
  Future<String> debugSkill(String slug) async {
    final skills = await loadSkills();
    final skill = skills.firstWhere((s) => s.slug == slug, orElse: () => throw Exception('Skill not found: $slug'));
    
    if (skill.mcpCommand == null) {
      throw Exception('Skill "$slug" has no MCP command defined.');
    }

    final skillPath = p.join(skillsDir, slug);
    final cmdParts = skill.mcpCommand!.split(' ');
    final executable = cmdParts.first;
    final args = cmdParts.sublist(1);

    _log.info('Debugging skill $slug: $executable ${args.join(' ')}');
    
    // Check if executable exists (especially for .venv)
    final execFile = File(p.join(skillPath, executable));
    final actualExecutable = await execFile.exists() ? execFile.path : executable;

    try {
      final vaultEnv = await ExecTools.buildVaultEnvironment(storage);

      final process = await Process.start(
        actualExecutable,
        args,
        workingDirectory: skillPath,
        environment: vaultEnv,
      );

      final stdoutBuffer = StringBuffer();
      final stderrBuffer = StringBuffer();

      // Collect output for 3 seconds or until process exits
      final stdoutSub = process.stdout.transform(utf8.decoder).listen((data) {
        stdoutBuffer.write(data);
      });
      final stderrSub = process.stderr.transform(utf8.decoder).listen((data) {
        stderrBuffer.write(data);
      });

      await Future.any([
        process.exitCode,
        Future<void>.delayed(const Duration(seconds: 3)),
      ]);

      stdoutSub.cancel();
      stderrSub.cancel();
      
      // Attempt to kill the process if it's still running
      process.kill();

      final output = stdoutBuffer.toString();
      final errors = stderrBuffer.toString();

      var result = '--- STDOUT ---\n${output.isEmpty ? '(no output)' : output}\n\n--- STDERR ---\n${errors.isEmpty ? '(no errors)' : errors}';
      
      // Try to parse if it's JSON-RPC
      if (output.contains('jsonrpc')) {
        result += '\n\n💡 MCP protocol detected in output.';
      }

      return result;
    } catch (e) {
      return 'Failed to execute skill: $e';
    }
  }

  /// Builds context from the given skill slugs.
  Future<String> buildSkillContext(List<String> agentSlugs) async {
    final Set<String> slugsToLoad = agentSlugs.toSet();
    final buffer = StringBuffer();

    for (final slug in slugsToLoad) {
      final content = await readSkillContent(slug);
      if (content.isNotEmpty) {
        final skillDirPath = p.join(skillsDir, slug);
        buffer.writeln('=== SKILL: $slug ===');
        buffer.writeln('Skill directory: $skillDirPath');
        buffer.writeln(content);
        buffer.writeln();
      }
    }

    return buffer.toString();
  }

  /// Backs up all skills to a JSON string.
  Future<String> backupSkills() async {
    final skills = await loadSkills();
    final List<Map<String, dynamic>> backup = [];

    for (final skill in skills) {
      if (!skill.isUserManaged) continue;
      final skillDirPath = p.join(skillsDir, skill.slug);
      final skillDir = Directory(skillDirPath);

      if (!await skillDir.exists()) continue;

      final List<String> files = [];
      final Map<String, String> fileContents = {};

      await for (final entity in skillDir.list(recursive: true)) {
        if (entity is File) {
          final relativePath = p.relative(entity.path, from: skillDirPath);
          if (relativePath.contains('..')) continue;

          // Skip environment folders and other junk
          final parts = p.split(relativePath);
          if (parts.contains('.venv') || 
              parts.contains('node_modules') || 
              parts.contains('__pycache__') ||
              parts.contains('.git')) {
            continue;
          }

          files.add(relativePath);
          fileContents[relativePath] = await entity.readAsString();
        }
      }

      backup.add({
        'slug': skill.slug,
        'name': skill.name,
        'description': skill.description,
        'emoji': skill.emoji,

        'files': files,
        'fileContents': fileContents,
      });
    }

    return jsonEncode({
      'version': 1,
      'skills': backup,
    });
  }

  /// Restores skills from a JSON backup string.
  Future<void> restoreSkills(String data) async {
    final backup = jsonDecode(data) as Map<String, dynamic>;
    final version = backup['version'] as int?;
    if (version != 1) {
      throw Exception('Unsupported backup version: $version');
    }

    final skills = backup['skills'] as List<dynamic>;

    for (final skillJson in skills) {
      final skill = skillJson as Map<String, dynamic>;
      final slug = skill['slug'] as String;
      final files = (skill['files'] as List<dynamic>).cast<String>();
      final fileContents = (skill['fileContents'] as Map<String, dynamic>)
          .cast<String, String>();

      final skillDir = Directory(p.join(skillsDir, slug));

      if (await skillDir.exists()) {
        await skillDir.delete(recursive: true);
      }
      await skillDir.create(recursive: true);

      for (final filePath in files) {
        final content = fileContents[filePath];
        if (content == null) continue;

        final outFile = File(p.join(skillDir.path, filePath));
        await outFile.parent.create(recursive: true);
        await outFile.writeAsString(content);
      }

      await initializeRuntimes(slug, skillDir.path);
    }
    _emitSkillsChanged();
  }

  /// Detects runtimes and initializes environments (venv, npm install).
  Future<void> initializeRuntimes(String slug, String skillPath) async {
    final hasPython = await File(p.join(skillPath, 'scripts', 'requirements.txt')).exists() ||
        await File(p.join(skillPath, 'requirements.txt')).exists();
    final hasNode = await File(p.join(skillPath, 'package.json')).exists() ||
        await File(p.join(skillPath, 'scripts', 'package.json')).exists();

    if (hasPython) {
      _log.info('Initializing Python environment for $slug...');
      try {
        final venvPath = p.join(skillPath, '.venv');
        if (!await Directory(venvPath).exists()) {
          await Process.run('python3', ['-m', 'venv', '.venv'], workingDirectory: skillPath);
        }
        
        final pipPath = Platform.isWindows 
            ? p.join(venvPath, 'Scripts', 'pip.exe') 
            : p.join(venvPath, 'bin', 'pip');
            
        final reqFile = await File(p.join(skillPath, 'scripts', 'requirements.txt')).exists()
            ? p.join('scripts', 'requirements.txt')
            : 'requirements.txt';

        await Process.run(pipPath, ['install', '-r', reqFile], workingDirectory: skillPath);
        _log.info('Python environment for $slug initialized successfully.');
      } catch (e) {
        _log.severe('Failed to initialize Python environment for $slug: $e');
      }
    }

    if (hasNode) {
      _log.info('Initializing Node.js environment for $slug...');
      try {
        final pkgDir = await File(p.join(skillPath, 'scripts', 'package.json')).exists()
            ? p.join(skillPath, 'scripts')
            : skillPath;
            
        await Process.run('npm', ['install'], workingDirectory: pkgDir);
        _log.info('Node.js environment for $slug initialized successfully.');
      } catch (e) {
        _log.severe('Failed to initialize Node.js environment for $slug: $e');
      }
    }
  }
}
