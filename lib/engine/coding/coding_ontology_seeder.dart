// Ghost — Idempotent seeding of the coding infrastructure into the ontology.
//
// Seeded nodes (CodingAgent, InferenzEndpunkt, McpServer, CodingFaehigkeit,
// McpFaehigkeit, ProgrammingLanguage) are system-managed: the conversation
// fact extractor cannot write or rewire them (see
// `OntologyStoreService.assertFact(protectInfrastructure: true)`), but they are
// fully contained in `ontology_backup.json` (exportJson/importJson).

import 'dart:convert';

import 'package:logging/logging.dart';

import '../agent/ontology/ontology_models.dart';
import '../agent/ontology/ontology_store_service.dart';
import '../config/config.dart';
import 'coding_constants.dart';

final _log = Logger('Ghost.Coding.Seeder');

/// Seeds/repairs the coding infrastructure graph.
class CodingOntologySeeder {
  CodingOntologySeeder({required this.ontology});

  final OntologyStoreService ontology;

  /// Ensures all default coding nodes and edges exist.
  ///
  /// Seeded nodes keep user modifications: a node is only created when missing
  /// (except the online fallback endpoint, which follows the configured default
  /// provider/model). Returns true when seeding ran.
  Future<bool> ensureSeeded({required GhostConfig config}) async {
    if (!config.coding.enabled) return false;
    if (!config.memory.ontologyEnabled) return false;
    if (!ontology.isInitialized) return false;

    try {
      final languages = <String, (String, String)>{
        CodingLanguage.dart: ('Dart', 'Dart SDK language server / analyzer'),
        CodingLanguage.flutter: ('Flutter', 'Flutter framework & widget docs'),
        CodingLanguage.python: ('Python', 'Python analyzer & tooling'),
        CodingLanguage.typescript: (
          'TypeScript',
          'TypeScript language service'
        ),
      };

      for (final entry in languages.entries) {
        await _ensureNode(
          canonicalKey: CodingKeys.language(entry.key),
          label: entry.value.$1,
          entityType: CodingEntityTypes.language,
          metadata: {
            'languageId': entry.key,
            'description': entry.value.$2,
            'managed': true,
          },
        );
      }

      final capabilities = <String, Map<String, dynamic>>{
        CodingCapability.inlineFim: {
          'minCtx': 2048,
          'requiresTools': false,
          'isMutating': false,
          'description': 'Inline fill-in-the-middle completion',
        },
        CodingCapability.singleFilePatch: {
          'minCtx': 8192,
          'requiresTools': true,
          'isMutating': true,
          'description': 'SEARCH/REPLACE single-file patch',
        },
        CodingCapability.unitTestGen: {
          'minCtx': 8192,
          'requiresTools': true,
          'isMutating': true,
          'description': 'Generate and run unit tests',
        },
        CodingCapability.multiFileArchitecture: {
          'minCtx': 32768,
          'requiresTools': true,
          'isMutating': true,
          'description': 'Multi-file refactoring & architecture tasks',
        },
      };

      for (final entry in capabilities.entries) {
        await _ensureNode(
          canonicalKey: CodingKeys.capability(entry.key),
          label: entry.key,
          entityType: CodingEntityTypes.capability,
          metadata: {...entry.value, 'capability': entry.key, 'managed': true},
        );
      }

      // --- Endpoints -------------------------------------------------------
      await _ensureNode(
        canonicalKey: CodingKeys.fimEndpoint,
        label: 'Local FIM 1.5B',
        entityType: CodingEntityTypes.endpoint,
        metadata: {
          'providerType': 'ollama',
          'baseUrl': 'http://localhost:11434',
          'modelId': 'qwen2.5-coder:1.5b-base',
          'ctx': 8192,
          'schemaMode': 'gbnf',
          'fimMode': 'generate',
          'temperature': 0.1,
          'maxTokens': 256,
          'timeoutMs': 60000,
          'costTier': 'local',
          'priority': 10,
          'supportsTools': false,
          'enabled': true,
          'managed': true,
        },
      );

      await _ensureNode(
        canonicalKey: CodingKeys.codingEndpoint,
        label: 'Local Coding Agent 3B',
        entityType: CodingEntityTypes.endpoint,
        metadata: {
          'providerType': 'ollama',
          'baseUrl': 'http://localhost:11434',
          'modelId': 'qwen2.5-coder:3b',
          'ctx': 16384,
          'schemaMode': 'native_tools',
          'fimMode': 'none',
          'temperature': 0.1,
          'maxTokens': 2048,
          'timeoutMs': 180000,
          'costTier': 'local',
          'priority': 20,
          'supportsTools': true,
          'enabled': true,
          'managed': true,
        },
      );

      // The online fallback always follows the configured default provider so
      // it stays in sync with Settings → Agent.
      await _upsertNode(
        canonicalKey: CodingKeys.onlineFallbackEndpoint,
        label: 'Online Fallback (default provider)',
        entityType: CodingEntityTypes.endpoint,
        metadata: {
          'providerType': 'native_provider',
          'providerId': config.agent.provider,
          'baseUrl': '',
          'modelId': config.agent.model,
          'ctx': 128000,
          'schemaMode': 'native_tools',
          'fimMode': 'none',
          'temperature': 0.2,
          'maxTokens': 4096,
          'timeoutMs': 300000,
          'costTier': 'online',
          'priority': 90,
          'supportsTools': true,
          'enabled': true,
          'autoManaged': true,
          'managed': true,
        },
      );

      // --- Coding agents ---------------------------------------------------
      await _ensureNode(
        canonicalKey: CodingKeys.inlineAgent,
        label: 'Inline Completion Agent',
        entityType: CodingEntityTypes.codingAgent,
        metadata: {
          'description': 'Fast CPU FIM completion for the editor',
          'maxParallel': 4,
          'preferLocal': true,
          'managed': true,
        },
      );
      await _ensureNode(
        canonicalKey: CodingKeys.localAgent,
        label: 'Local Coding Agent',
        entityType: CodingEntityTypes.codingAgent,
        metadata: {
          'description': 'Local diffs, tests and self-correction on the CPU',
          'maxParallel': 1,
          'preferLocal': true,
          'escalateTo': CodingKeys.architectAgent,
          'managed': true,
        },
      );
      await _ensureNode(
        canonicalKey: CodingKeys.architectAgent,
        label: 'Architecture Fallback Agent',
        entityType: CodingEntityTypes.codingAgent,
        metadata: {
          'description': 'Online fallback for multi-file architecture tasks',
          'maxParallel': 1,
          'preferLocal': false,
          'managed': true,
        },
      );

      // --- MCP servers -----------------------------------------------------
      await _ensureNode(
        canonicalKey: CodingKeys.dartMcp,
        label: 'Dart / Flutter MCP Server',
        entityType: CodingEntityTypes.mcpServer,
        metadata: {
          'transport': 'stdio',
          'command': 'dart',
          'args': ['mcp-server'],
          'cwd': 'workspace',
          'languages': ['dart', 'flutter'],
          'lookupTools': ['dart_sdk', 'pub_docs'],
          'verifyTools': ['analyze', 'dart_analyze'],
          'readOnlyTools': ['analyze', 'dart_analyze', 'pub_docs', 'dart_sdk'],
          'idleTimeoutSeconds': 120,
          'startupTimeoutMs': 20000,
          'callTimeoutMs': 120000,
          'maxTools': 40,
          'enabled': true,
          'managed': true,
        },
      );
      await _ensureNode(
        canonicalKey: CodingKeys.pythonMcp,
        label: 'Python MCP Server',
        entityType: CodingEntityTypes.mcpServer,
        metadata: {
          'transport': 'stdio',
          'command': 'python3',
          'args': ['-m', 'mcp_server_python'],
          'cwd': 'workspace',
          'languages': ['python'],
          'lookupTools': ['python_tools', 'inspect'],
          'verifyTools': ['lint', 'typecheck'],
          'readOnlyTools': ['lint', 'typecheck', 'python_tools', 'inspect'],
          'idleTimeoutSeconds': 120,
          'startupTimeoutMs': 20000,
          'callTimeoutMs': 120000,
          'maxTools': 40,
          // No universal Python MCP server ships with Ghost; enable once the
          // user provides one (or point this node at their own command).
          'enabled': false,
          'managed': true,
        },
      );
      await _ensureNode(
        canonicalKey: CodingKeys.typescriptMcp,
        label: 'TypeScript MCP Server',
        entityType: CodingEntityTypes.mcpServer,
        metadata: {
          'transport': 'stdio',
          'command': 'npx',
          'args': ['-y', '@modelcontextprotocol/server-typescript'],
          'cwd': 'workspace',
          'envKeys': ['NODE_OPTIONS'],
          'languages': ['typescript', 'javascript'],
          'lookupTools': ['ts_lsp', 'docs'],
          'verifyTools': ['diagnostics', 'lint'],
          'readOnlyTools': ['ts_lsp', 'docs', 'diagnostics', 'lint'],
          'idleTimeoutSeconds': 120,
          'startupTimeoutMs': 30000,
          'callTimeoutMs': 120000,
          'maxTools': 40,
          'enabled': false,
          'managed': true,
        },
      );

      // --- MCP capabilities ------------------------------------------------
      final mcpCapabilities = <String, (String, String)>{
        'dart_sdk': ('Dart SDK', 'Symbol lookup, signatures and analyzer output'),
        'pub_docs': ('pub.dev docs', 'Package documentation lookup'),
        'python_tools': ('Python tools', 'Symbol inspection and linting'),
        'ts_lsp': ('TypeScript LSP', 'Language service diagnostics'),
      };
      for (final entry in mcpCapabilities.entries) {
        await _ensureNode(
          canonicalKey: CodingKeys.mcpCapability(entry.key),
          label: entry.value.$1,
          entityType: CodingEntityTypes.mcpCapability,
          metadata: {
            'capabilityId': entry.key,
            'description': entry.value.$2,
            'managed': true,
          },
        );
      }

      // --- Edges -----------------------------------------------------------
      await _edge(
        subjectKey: CodingKeys.inlineAgent,
        subjectLabel: 'Inline Completion Agent',
        subjectType: CodingEntityTypes.codingAgent,
        predicate: OntologyStoreService.predicateHasCompetency,
        objectKey: CodingKeys.capability(CodingCapability.inlineFim),
        objectLabel: CodingCapability.inlineFim,
        objectType: CodingEntityTypes.capability,
      );
      await _edge(
        subjectKey: CodingKeys.inlineAgent,
        subjectLabel: 'Inline Completion Agent',
        subjectType: CodingEntityTypes.codingAgent,
        predicate: OntologyStoreService.predicateUsesEndpoint,
        objectKey: CodingKeys.fimEndpoint,
        objectLabel: 'Local FIM 1.5B',
        objectType: CodingEntityTypes.endpoint,
      );

      for (final capability in [
        CodingCapability.singleFilePatch,
        CodingCapability.unitTestGen,
      ]) {
        await _edge(
          subjectKey: CodingKeys.localAgent,
          subjectLabel: 'Local Coding Agent',
          subjectType: CodingEntityTypes.codingAgent,
          predicate: OntologyStoreService.predicateHasCompetency,
          objectKey: CodingKeys.capability(capability),
          objectLabel: capability,
          objectType: CodingEntityTypes.capability,
        );
      }
      await _edge(
        subjectKey: CodingKeys.localAgent,
        subjectLabel: 'Local Coding Agent',
        subjectType: CodingEntityTypes.codingAgent,
        predicate: OntologyStoreService.predicateUsesEndpoint,
        objectKey: CodingKeys.codingEndpoint,
        objectLabel: 'Local Coding Agent 3B',
        objectType: CodingEntityTypes.endpoint,
      );

      await _edge(
        subjectKey: CodingKeys.architectAgent,
        subjectLabel: 'Architecture Fallback Agent',
        subjectType: CodingEntityTypes.codingAgent,
        predicate: OntologyStoreService.predicateHasCompetency,
        objectKey: CodingKeys.capability(CodingCapability.multiFileArchitecture),
        objectLabel: CodingCapability.multiFileArchitecture,
        objectType: CodingEntityTypes.capability,
      );
      await _edge(
        subjectKey: CodingKeys.architectAgent,
        subjectLabel: 'Architecture Fallback Agent',
        subjectType: CodingEntityTypes.codingAgent,
        predicate: OntologyStoreService.predicateUsesEndpoint,
        objectKey: CodingKeys.onlineFallbackEndpoint,
        objectLabel: 'Online Fallback (default provider)',
        objectType: CodingEntityTypes.endpoint,
      );

      final mcpLanguages = <String, List<String>>{
        CodingKeys.dartMcp: ['dart', 'flutter'],
        CodingKeys.pythonMcp: ['python'],
        CodingKeys.typescriptMcp: ['typescript', 'javascript'],
      };
      final mcpLabels = <String, String>{
        CodingKeys.dartMcp: 'Dart / Flutter MCP Server',
        CodingKeys.pythonMcp: 'Python MCP Server',
        CodingKeys.typescriptMcp: 'TypeScript MCP Server',
      };
      for (final entry in mcpLanguages.entries) {
        for (final language in entry.value) {
          final languageLabel = switch (language) {
            CodingLanguage.dart => 'Dart',
            CodingLanguage.flutter => 'Flutter',
            CodingLanguage.python => 'Python',
            CodingLanguage.typescript => 'TypeScript',
            CodingLanguage.javascript => 'JavaScript',
            _ => language,
          };
          await _edge(
            subjectKey: entry.key,
            subjectLabel: mcpLabels[entry.key]!,
            subjectType: CodingEntityTypes.mcpServer,
            predicate: OntologyStoreService.predicateSupportsLanguage,
            objectKey: CodingKeys.language(language),
            objectLabel: languageLabel,
            objectType: CodingEntityTypes.language,
          );
        }
      }

      final mcpCapabilityEdges = <String, List<String>>{
        CodingKeys.dartMcp: ['dart_sdk', 'pub_docs'],
        CodingKeys.pythonMcp: ['python_tools'],
        CodingKeys.typescriptMcp: ['ts_lsp'],
      };
      final mcpCapabilityLabels = <String, String>{
        'dart_sdk': 'Dart SDK',
        'pub_docs': 'pub.dev docs',
        'python_tools': 'Python tools',
        'ts_lsp': 'TypeScript LSP',
      };
      for (final entry in mcpCapabilityEdges.entries) {
        for (final capability in entry.value) {
          await _edge(
            subjectKey: entry.key,
            subjectLabel: mcpLabels[entry.key]!,
            subjectType: CodingEntityTypes.mcpServer,
            predicate: OntologyStoreService.predicateProvidesCapability,
            objectKey: CodingKeys.mcpCapability(capability),
            objectLabel: mcpCapabilityLabels[capability] ?? capability,
            objectType: CodingEntityTypes.mcpCapability,
          );
        }
      }

      _log.info('Coding ontology seeded (endpoints, agents, MCP servers).');
      return true;
    } catch (e, st) {
      _log.warning('Coding ontology seeding failed: $e\n$st');
      return false;
    }
  }

  /// Creates [canonicalKey] only when missing (keeps user modifications).
  Future<OntologyNode?> _ensureNode({
    required String canonicalKey,
    required String label,
    required String entityType,
    required Map<String, dynamic> metadata,
  }) async {
    final existing = ontology.getNodeByKey(canonicalKey);
    if (existing != null) return existing;
    return _upsertNode(
      canonicalKey: canonicalKey,
      label: label,
      entityType: entityType,
      metadata: metadata,
    );
  }

  Future<OntologyNode?> _upsertNode({
    required String canonicalKey,
    required String label,
    required String entityType,
    required Map<String, dynamic> metadata,
  }) async {
    try {
      return await ontology.upsertInfrastructureNode(
        canonicalKey: canonicalKey,
        label: label,
        entityType: entityType,
        metadata: metadata,
      );
    } catch (e) {
      _log.fine('Could not upsert infrastructure node "$canonicalKey": $e');
      return null;
    }
  }

  Future<void> _edge({
    required String subjectKey,
    required String subjectLabel,
    required String subjectType,
    required String predicate,
    required String objectKey,
    required String objectLabel,
    required String objectType,
  }) async {
    try {
      await ontology.assertFact(
        subjectLabel: subjectLabel,
        subjectType: subjectType,
        subjectKey: subjectKey,
        predicate: predicate,
        objectLabel: objectLabel,
        objectType: objectType,
        objectKey: objectKey,
      );
    } catch (e) {
      _log.fine('Could not assert coding edge $subjectKey -[$predicate]-> '
          '$objectKey: $e');
    }
  }

  /// Exports the seeded infrastructure as JSON (used by tests/diagnostics).
  Future<String> exportInfrastructureJson() async {
    final nodes = <OntologyNode>[
      ...ontology.getNodesByType(CodingEntityTypes.codingAgent),
      ...ontology.getNodesByType(CodingEntityTypes.endpoint),
      ...ontology.getNodesByType(CodingEntityTypes.capability),
      ...ontology.getNodesByType(CodingEntityTypes.mcpServer),
      ...ontology.getNodesByType(CodingEntityTypes.mcpCapability),
      ...ontology.getNodesByType(CodingEntityTypes.language),
    ];
    return jsonEncode({
      'nodes': nodes.map((n) => n.toJson()).toList(),
    });
  }
}
