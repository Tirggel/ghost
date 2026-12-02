// Ghost — Ontology-driven coding router ("Auto (Ontology)").
//
// Resolves, per turn, the best CodingAgent / InferenzEndpunkt / MCP servers for
// the active workspace by combining:
//  * workspace file extensions and manifests (language detection),
//  * a System-1 intent classification into `CodingCapability`s,
//  * ontology edges (`HAT_KOMPETENZ`, `NUTZT_ENDPUNKT`, `NUTZT_MCP`,
//    `UNTERSTUETZT_SPRACHE`, `BIETET_FAEHIGKEIT`),
//  * endpoint availability probes (<= 500 ms for local endpoints, cached).
//
// If no local endpoint can serve a complex multi-file task, the route escalates
// to the online fallback CodingAgent instead of blocking the turn.

import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../agent/ontology/ontology_models.dart';
import '../agent/ontology/ontology_store_service.dart';
import '../config/secure_storage.dart';
import '../system1/system1_service.dart';
import 'coding_constants.dart';
import 'endpoint_probe.dart';
import 'inference_endpoint.dart';
import 'mcp/mcp_server_config.dart';

final _log = Logger('Ghost.Coding.Router');

/// Languages and manifests detected in a workspace.
class WorkspaceLanguageProfile {
  const WorkspaceLanguageProfile({
    this.languages = const {},
    this.extensionCounts = const {},
    this.primaryManifest,
    this.fileCount = 0,
  });

  final Set<String> languages;
  final Map<String, int> extensionCounts;
  final String? primaryManifest;
  final int fileCount;

  bool get isEmpty => languages.isEmpty;

  String toPromptHint() {
    if (languages.isEmpty) return 'no source files detected';
    final parts = languages.map((l) => '$l(${extensionCounts[l] ?? 0})');
    return '${parts.join(', ')}'
        '${primaryManifest != null ? ' · $primaryManifest' : ''}';
  }

  Map<String, dynamic> toJson() => {
        'languages': languages.toList(),
        'extensionCounts': extensionCounts,
        if (primaryManifest != null) 'primaryManifest': primaryManifest,
        'fileCount': fileCount,
      };
}

/// A resolved inference route for one turn.
class CodingRoute {
  const CodingRoute({
    required this.capability,
    required this.endpoint,
    required this.agentKey,
    required this.languages,
    this.mcpServers = const [],
    this.reason = '',
    this.escalated = false,
    this.candidates = const [],
  });

  final String capability;
  final InferenceEndpoint endpoint;
  final String agentKey;
  final Set<String> languages;
  final List<McpServerConfig> mcpServers;
  final String reason;
  final bool escalated;
  final List<Map<String, dynamic>> candidates;

  bool get isMutating => CodingCapability.mutating.contains(capability);

  Map<String, dynamic> toJson() => {
        'capability': capability,
        'agent': agentKey,
        'endpoint': endpoint.canonicalKey,
        'model': endpoint.modelId,
        'providerType': endpoint.providerType.name,
        'schemaMode': endpoint.schemaMode.name,
        'costTier': endpoint.costTier.name,
        'ctx': endpoint.ctx,
        'languages': languages.toList(),
        'mcpServers': mcpServers.map((s) => s.canonicalKey).toList(),
        'escalated': escalated,
        'reason': reason,
        if (candidates.isNotEmpty) 'candidates': candidates,
      };
}

/// One agent/endpoint combination considered by the router.
class _Candidate {
  _Candidate({
    required this.agentKey,
    required this.agentLabel,
    required this.endpoint,
    required this.priority,
    required this.preferLocal,
    required this.capabilities,
  });

  final String agentKey;
  final String agentLabel;
  final InferenceEndpoint endpoint;
  final int priority;
  final bool preferLocal;
  final Set<String> capabilities;
}

/// Resolves coding routes from the ontology.
class CodingRouter {
  CodingRouter({
    required this.ontology,
    this.storage,
    EndpointProbe? probe,
    this.system1CapabilityChoice,
    this.maxScanFiles = 2000,
    this.maxScanDepth = 8,
  }) : probe = probe ?? EndpointProbe();

  final OntologyStoreService ontology;
  final SecureStorage? storage;
  final EndpointProbe probe;
  final int maxScanFiles;
  final int maxScanDepth;

  /// Injectable System-1 capability classification (tests / no-daemon mode).
  final Future<String?> Function(String premise, List<String> options)?
      system1CapabilityChoice;

  final Map<String, _WorkspaceCache> _workspaceCache = {};

  /// Detects languages/manifests in [workspaceDir] (cached for 30 s).
  Future<WorkspaceLanguageProfile> detectLanguages(String workspaceDir) async {
    final cached = _workspaceCache[workspaceDir];
    if (cached != null &&
        DateTime.now().difference(cached.detectedAt) <
            const Duration(seconds: 30)) {
      return cached.profile;
    }

    final counts = <String, int>{};
    var fileCount = 0;
    String? primaryManifest;

    final root = Directory(workspaceDir);
    if (!await root.exists()) {
      return const WorkspaceLanguageProfile();
    }

    try {
      // Explicit BFS walk so ignored directories (.git, node_modules, build,
      // .dart_tool, .venv, ...) are pruned before descending into them.
      final queue = Queue<({Directory dir, int depth})>()
        ..add((dir: root, depth: 0));

      while (queue.isNotEmpty && fileCount < maxScanFiles) {
        final current = queue.removeFirst();
        if (current.depth >= maxScanDepth) continue;

        await for (final entity
            in current.dir.list(recursive: false, followLinks: false)) {
          if (fileCount >= maxScanFiles) break;
          final name = p.basename(entity.path);
          if (entity is Directory) {
            if (_ignoredSegments.contains(name)) continue;
            if (current.depth + 1 < maxScanDepth) {
              queue.add((dir: entity, depth: current.depth + 1));
            }
            continue;
          }
          if (entity is! File) continue;

          fileCount++;
          final lower = name.toLowerCase();
          if (_manifests.contains(lower)) {
            primaryManifest ??= lower;
            final language = _manifestLanguage(lower);
            if (language != null) {
              counts[language] = (counts[language] ?? 0) + 1;
            }
          }

          final extension = p.extension(lower);
          final language = CodingLanguage.fromExtension(extension);
          if (language != null) {
            counts[language] = (counts[language] ?? 0) + 1;
          }
        }
      }
    } catch (e) {
      _log.fine('Workspace scan failed for $workspaceDir: $e');
    }

    // A Dart workspace that depends on Flutter is also a Flutter workspace.
    if (counts.containsKey(CodingLanguage.dart) &&
        primaryManifest == 'pubspec.yaml') {
      final pubspec = File(p.join(workspaceDir, 'pubspec.yaml'));
      try {
        if (await pubspec.exists() &&
            (await pubspec.readAsString()).contains('sdk: flutter')) {
          counts[CodingLanguage.flutter] = counts[CodingLanguage.dart]!;
        }
      } catch (_) {}
    }

    final languages = counts.entries
        .where((e) => e.value > 0)
        .map((e) => e.key)
        .toSet();
    final profile = WorkspaceLanguageProfile(
      languages: languages,
      extensionCounts: counts,
      primaryManifest: primaryManifest,
      fileCount: fileCount,
    );
    _workspaceCache[workspaceDir] =
        _WorkspaceCache(profile: profile, detectedAt: DateTime.now());
    return profile;
  }

  static const Set<String> _manifests = {
    'pubspec.yaml',
    'package.json',
    'tsconfig.json',
    'pyproject.toml',
    'requirements.txt',
    'setup.py',
    'cargo.toml',
    'go.mod',
  };

  static const Set<String> _ignoredSegments = {
    '.git',
    'build',
    '.dart_tool',
    'node_modules',
    '.venv',
    'venv',
    '.idea',
    '.vscode',
    'dist',
    'target',
    '.next',
  };

  String? _manifestLanguage(String manifest) {
    switch (manifest) {
      case 'pubspec.yaml':
        return CodingLanguage.dart;
      case 'package.json':
      case 'tsconfig.json':
        return CodingLanguage.typescript;
      case 'pyproject.toml':
      case 'requirements.txt':
      case 'setup.py':
        return CodingLanguage.python;
      case 'cargo.toml':
        return CodingLanguage.rust;
      case 'go.mod':
        return CodingLanguage.go;
      default:
        return null;
    }
  }

  /// Resolves a route for [prompt] in [workspaceDir].
  ///
  /// Returns null when the ontology has no usable candidate; callers then keep
  /// the default provider.
  Future<CodingRoute?> resolve({
    required String prompt,
    required String workspaceDir,
    String? modeHint,
    bool allowRemote = true,
    String? forcedCapability,
  }) async {
    if (!ontology.isInitialized) {
      _log.info('Coding routing skipped: ontology not initialized.');
      return null;
    }
    if (!ontology.config.ontologyEnabled) {
      _log.info('Coding routing skipped: memory.ontologyEnabled = false.');
      return null;
    }

    final profile = await detectLanguages(workspaceDir);
    final classification = forcedCapability != null &&
            CodingCapability.isKnown(forcedCapability)
        ? (capability: forcedCapability.trim(), source: 'forced')
        : await classifyIntent(
            prompt: prompt,
            modeHint: modeHint,
            profile: profile,
          );
    final capability = classification.capability;
    _log.info(
      'Coding intent: capability=$capability source=${classification.source} '
      'languages=${profile.toPromptHint()} promptChars=${prompt.length}',
    );

    final agents = ontology.getNodesByType(CodingEntityTypes.codingAgent);
    if (agents.isEmpty) {
      _log.info(
        'Coding routing fallback: no CodingAgent nodes in the ontology '
        '(capability=$capability).',
      );
      return null;
    }

    final candidates = <_Candidate>[];
    for (final agent in agents) {
      final meta = agent.metadata;
      if (meta['enabled'] == false) continue;
      final facts = await ontology.queryFactsForEntity(
        agent.canonicalKey,
        maxDepth: 1,
        maxResults: 60,
        includeIncoming: false,
      );
      final capabilities = <String>{};
      final endpointNodes = <OntologyNode>[];
      for (final fact in facts.directFacts) {
        if (fact.predicate == OntologyStoreService.predicateHasCompetency) {
          final id = _capabilityId(fact.object);
          if (id != null) capabilities.add(id);
        } else if (fact.predicate ==
            OntologyStoreService.predicateUsesEndpoint) {
          endpointNodes.add(fact.object);
        }
      }
      if (!capabilities.contains(capability)) continue;

      for (final node in endpointNodes) {
        InferenceEndpoint endpoint;
        try {
          endpoint = InferenceEndpoint.fromNode(node);
        } catch (e) {
          _log.fine('Skipping endpoint ${node.canonicalKey}: $e');
          continue;
        }
        candidates.add(
          _Candidate(
            agentKey: agent.canonicalKey,
            agentLabel: agent.label,
            endpoint: endpoint,
            priority: endpoint.priority,
            preferLocal: meta['preferLocal'] as bool? ?? true,
            capabilities: capabilities,
          ),
        );
      }
    }

    if (candidates.isEmpty) {
      _log.info(
        'Coding routing fallback: no CodingAgent declares '
        'capability=$capability.',
      );
      return null;
    }

    final estimatedTokens = (prompt.length / 4).ceil();
    final evaluated = <Map<String, dynamic>>[];
    final probeCandidates = <_Candidate>[];
    final probeIndexByCandidate = <int, int>{};

    for (final candidate in candidates) {
      final endpoint = candidate.endpoint;
      if (!endpoint.canServe(capability)) {
        evaluated.add(_evaluate(candidate, 'endpoint cannot serve capability'));
        continue;
      }
      if (!allowRemote && endpoint.costTier == EndpointCostTier.online) {
        evaluated.add(_evaluate(candidate, 'remote endpoints disabled'));
        continue;
      }
      if (estimatedTokens > (endpoint.ctx * 0.7).round()) {
        evaluated.add(_evaluate(candidate, 'prompt too large for ctx'));
        continue;
      }
      probeIndexByCandidate[probeCandidates.length] = evaluated.length;
      evaluated.add(_evaluate(candidate, 'pending'));
      probeCandidates.add(candidate);
    }

    final probeResults = probeCandidates.isEmpty
        ? const <bool>[]
        : await Future.wait(
            probeCandidates.map(
              (c) => probe.isOnline(c.endpoint, storage: storage),
            ),
          );

    final usable = <_Candidate>[];
    for (int i = 0; i < probeCandidates.length; i++) {
      final candidate = probeCandidates[i];
      final online = probeResults[i];
      final evalIdx = probeIndexByCandidate[i]!;
      if (!online) {
        evaluated[evalIdx] = _evaluate(candidate, 'endpoint offline');
        continue;
      }
      evaluated[evalIdx] = _evaluate(candidate, 'available');
      usable.add(candidate);
    }

    if (usable.isEmpty) {
      final rejected = evaluated
          .where((e) => e['status'] != 'available')
          .map((e) => '${e['endpoint']}: ${e['status']}')
          .join('; ');
      _log.info(
        'Coding routing fallback: no usable endpoint for capability='
        '$capability${
          rejected.isEmpty ? '' : ' (rejected: $rejected)'
        }.',
      );
      return null;
    }

    usable.sort((a, b) {
      if (a.preferLocal != b.preferLocal) {
        return a.preferLocal ? -1 : 1;
      }
      final tier = a.endpoint.costTier.index.compareTo(b.endpoint.costTier.index);
      if (tier != 0) return tier;
      final priority = a.priority.compareTo(b.priority);
      if (priority != 0) return priority;
      return b.endpoint.ctx.compareTo(a.endpoint.ctx);
    });

    final selected = usable.first;
    final escalated = selected.endpoint.costTier == EndpointCostTier.online &&
        usable.any((c) => c.endpoint.costTier != EndpointCostTier.online) ==
            false;

    final mcpServers = await mcpServersFor(profile.languages);

    final route = CodingRoute(
      capability: capability,
      endpoint: selected.endpoint,
      agentKey: selected.agentKey,
      languages: profile.languages,
      mcpServers: mcpServers,
      reason: _reasonFor(selected, capability, profile, escalated),
      escalated: escalated,
      candidates: evaluated,
    );
    _log.info(
      'Coding route: capability=$capability agent=${selected.agentKey} '
      'endpoint=${selected.endpoint.canonicalKey} '
      'model=${selected.endpoint.modelId} '
      'tier=${selected.endpoint.costTier.name} '
      'mode=${selected.endpoint.schemaMode.name} '
      'escalated=$escalated reason="${route.reason}"',
    );
    return route;
  }

  Map<String, dynamic> _evaluate(_Candidate candidate, String status) => {
        'agent': candidate.agentKey,
        'endpoint': candidate.endpoint.canonicalKey,
        'model': candidate.endpoint.modelId,
        'costTier': candidate.endpoint.costTier.name,
        'priority': candidate.priority,
        'status': status,
      };

  String _reasonFor(
    _Candidate selected,
    String capability,
    WorkspaceLanguageProfile profile,
    bool escalated,
  ) {
    final tier = selected.endpoint.costTier.name;
    final base = '$capability on ${selected.endpoint.modelId} '
        '($tier, ${selected.endpoint.schemaMode.name})';
    final languages =
        profile.languages.isEmpty ? '' : ' for ${profile.toPromptHint()}';
    return escalated
        ? '$base$languages — escalated: no capable local endpoint available'
        : '$base$languages';
  }

  /// MCP servers relevant for [languages] (enabled, language-matched).
  Future<List<McpServerConfig>> mcpServersFor(Set<String> languages) async {
    final nodes = ontology.getNodesByType(CodingEntityTypes.mcpServer);
    final configs = <McpServerConfig>[];
    for (final node in nodes) {
      try {
        final config = McpServerConfig.fromNode(node);
        if (!config.enabled) continue;
        if (languages.isNotEmpty &&
            !languages.any((l) => config.supportsLanguage(l))) {
          continue;
        }
        configs.add(config);
      } catch (e) {
        _log.fine('Skipping MCP server ${node.canonicalKey}: $e');
      }
    }
    configs.sort((a, b) {
      final aScore = _languageScore(a, languages);
      final bScore = _languageScore(b, languages);
      if (aScore != bScore) return bScore.compareTo(aScore);
      return a.canonicalKey.compareTo(b.canonicalKey);
    });
    // Never inject more than two language servers into one turn.
    return configs.take(2).toList();
  }

  int _languageScore(McpServerConfig config, Set<String> languages) {
    var score = 0;
    for (final language in languages) {
      if (config.languages.contains(language)) score += 3;
      if (config.languages.contains(CodingLanguage.family(language))) score += 2;
    }
    return score;
  }

  String? _capabilityId(OntologyNode node) {
    final meta = node.metadata['capability'];
    if (meta is String && CodingCapability.isKnown(meta)) return meta.trim();
    final key = node.canonicalKey;
    if (key.startsWith('capability:')) {
      final id = key.substring('capability:'.length);
      if (CodingCapability.isKnown(id)) return id;
    }
    if (CodingCapability.isKnown(node.label)) return node.label.trim();
    return null;
  }

  /// Classifies the turn intent into a [CodingCapability].
  ///
  /// Returns the capability and its source (`heuristic`, `system1` or
  /// `default`) so routing decisions stay transparent in the logs.
  Future<({String capability, String source})> classifyIntent({
    required String prompt,
    String? modeHint,
    WorkspaceLanguageProfile profile = const WorkspaceLanguageProfile(),
  }) async {
    final heuristic = _heuristicCapability(prompt, modeHint, profile);
    if (heuristic != null) {
      return (capability: heuristic, source: 'heuristic');
    }

    final classifier = system1CapabilityChoice ?? _system1Choice;
    try {
      final choice = await classifier(prompt, CodingCapability.all);
      if (choice != null && CodingCapability.isKnown(choice)) {
        return (capability: choice.trim(), source: 'system1');
      }
    } catch (_) {}
    return (
      capability: CodingCapability.singleFilePatch,
      source: 'default',
    );
  }

  Future<String?> _system1Choice(String premise, List<String> options) async {
    final result = await System1Service.instance.choice(
      premise: premise,
      options: options,
    );
    if (result == null || result.confidence < 0.55) return null;
    return result.winner;
  }

  String? _heuristicCapability(
    String prompt,
    String? modeHint,
    WorkspaceLanguageProfile profile,
  ) {
    final lower = prompt.toLowerCase();

    if (modeHint == 'review' || modeHint == 'think' || modeHint == 'boost') {
      return null;
    }

    if (modeHint == 'fix') {
      return CodingCapability.singleFilePatch;
    }
    // Order matters: "write unit tests for the patch parser" must not be
    // classified as a patch just because it mentions "patch".
    if (RegExp(r'\b(unit ?tests?|test(s)? (schreiben|generieren|erstellen)|'
            r'write tests|generate tests|coverage)\b')
        .hasMatch(lower)) {
      return CodingCapability.unitTestGen;
    }
    if (RegExp(r'\b(architektur|architecture|refactor|refactoring|migrate|'
            r'migration|multi[- ]file|umbau|rewrite|restructure)\b')
        .hasMatch(lower)) {
      return CodingCapability.multiFileArchitecture;
    }
    if (RegExp(r'\b(fix|bug|fehler|repariere|patch)\b').hasMatch(lower)) {
      return CodingCapability.singleFilePatch;
    }
    if (RegExp(r'\b(autocomplete|completion|fim|inline|snippet|vervollständ)')
        .hasMatch(lower)) {
      return CodingCapability.inlineFim;
    }
    if (modeHint == 'goal' && profile.fileCount > 40) {
      return CodingCapability.multiFileArchitecture;
    }
    return null;
  }

  /// Forgets cached workspace scans (after file changes / workspace switch).
  void invalidateWorkspace([String? workspaceDir]) {
    if (workspaceDir == null) {
      _workspaceCache.clear();
    } else {
      _workspaceCache.remove(workspaceDir);
    }
    probe.invalidate();
  }

  /// All configured inference endpoints (for diagnostics/UI).
  List<InferenceEndpoint> endpoints() {
    final result = <InferenceEndpoint>[];
    for (final node in ontology.getNodesByType(CodingEntityTypes.endpoint)) {
      try {
        result.add(InferenceEndpoint.fromNode(node));
      } catch (_) {}
    }
    result.sort((a, b) => a.priority.compareTo(b.priority));
    return result;
  }
}

class _WorkspaceCache {
  const _WorkspaceCache({required this.profile, required this.detectedAt});

  final WorkspaceLanguageProfile profile;
  final DateTime detectedAt;
}
