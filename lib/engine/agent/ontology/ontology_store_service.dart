// Ghost — Ontology Store Service (Graph Storage, Functional Rules, Multi-Hop Inference).

import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../../../objectbox.g.dart';
import '../../config/config.dart';
import '../../models/skill.dart';
import 'agent_domain_taxonomy.dart';
import 'ontology_models.dart';

final _log = Logger('Ghost.OntologyStore');

/// Default T-Box relation definitions seeded on first startup.
const List<Map<String, dynamic>> _defaultRelations = [
  {
    'predicate': 'WOHNT_IN',
    'domainType': 'Person',
    'rangeType': 'Place',
    'isFunctional': true,
    'isTransitive': false,
  },
  {
    'predicate': 'HEISST',
    'domainType': 'Entity',
    'rangeType': 'Text',
    'isFunctional': true,
    'isTransitive': false,
  },
  {
    'predicate': 'ARBEITET_AN',
    'domainType': 'Person',
    'rangeType': 'Project',
    'isFunctional': false,
    'isTransitive': false,
  },
  {
    'predicate': 'ARBEITET_BEI',
    'domainType': 'Person',
    'rangeType': 'Organization',
    'isFunctional': true,
    'isTransitive': false,
  },
  {
    'predicate': 'LIEGT_IN',
    'domainType': 'Place',
    'rangeType': 'Place',
    'isFunctional': true,
    'isTransitive': true,
  },
  {
    'predicate': 'TEIL_VON',
    'domainType': 'Entity',
    'rangeType': 'Entity',
    'isFunctional': false,
    'isTransitive': true,
  },
  {
    'predicate': 'MAG',
    'domainType': 'Person',
    'rangeType': 'Entity',
    'isFunctional': false,
    'isTransitive': false,
  },
  {
    'predicate': 'MAG_NICHT',
    'domainType': 'Person',
    'rangeType': 'Entity',
    'isFunctional': false,
    'isTransitive': false,
  },
  {
    'predicate': 'HAT_BERUF',
    'domainType': 'Person',
    'rangeType': 'Role',
    'isFunctional': true,
    'isTransitive': false,
  },
  {
    'predicate': 'BENUTZT',
    'domainType': 'Person',
    'rangeType': 'Technology',
    'isFunctional': false,
    'isTransitive': false,
  },
  {
    'predicate': 'SPRICHT',
    'domainType': 'Person',
    'rangeType': 'Language',
    'isFunctional': false,
    'isTransitive': false,
  },
  {
    'predicate': 'KENNT',
    'domainType': 'Person',
    'rangeType': 'Person',
    'isFunctional': false,
    'isTransitive': false,
  },
  {
    'predicate': 'HAT_ADRESSE',
    'domainType': 'Person',
    'rangeType': 'Place',
    'isFunctional': true,
    'isTransitive': false,
  },
  {
    'predicate': 'HAT_TELEFON',
    'domainType': 'Person',
    'rangeType': 'Contact',
    'isFunctional': true,
    'isTransitive': false,
  },
  {
    'predicate': 'HAT_EMAIL',
    'domainType': 'Person',
    'rangeType': 'Contact',
    'isFunctional': true,
    'isTransitive': false,
  },
  {
    'predicate': 'HAT_GEBURTSTAG',
    'domainType': 'Person',
    'rangeType': 'Date',
    'isFunctional': true,
    'isTransitive': false,
  },
  {
    'predicate': 'IST_KIND_VON',
    'domainType': 'Person',
    'rangeType': 'Person',
    'isFunctional': false,
    'isTransitive': false,
  },
  {
    'predicate': 'IST_SOHN_VON',
    'domainType': 'Person',
    'rangeType': 'Person',
    'isFunctional': false,
    'isTransitive': false,
  },
  {
    'predicate': 'IST_TOCHTER_VON',
    'domainType': 'Person',
    'rangeType': 'Person',
    'isFunctional': false,
    'isTransitive': false,
  },
  {
    'predicate': 'IST_ELTERNTEIL_VON',
    'domainType': 'Person',
    'rangeType': 'Person',
    'isFunctional': false,
    'isTransitive': false,
  },
  {
    'predicate': 'IST_PARTNER_VON',
    'domainType': 'Person',
    'rangeType': 'Person',
    'isFunctional': false,
    'isTransitive': false,
  },
  {
    'predicate': 'DARF_NUTZEN',
    'domainType': 'Agent',
    'rangeType': 'Skill',
    'isFunctional': false,
    'isTransitive': false,
  },
  {
    'predicate': 'HAT_KOMPETENZ',
    'domainType': 'Agent',
    'rangeType': 'Domain',
    'isFunctional': false,
    'isTransitive': false,
  },
  {
    'predicate': 'GEHOERT_ZU_DOMAIN',
    'domainType': 'Skill',
    'rangeType': 'Domain',
    'isFunctional': true,
    'isTransitive': false,
  },
  {
    'predicate': 'BENOETIGT_SKILL',
    'domainType': 'Skill',
    'rangeType': 'Skill',
    'isFunctional': false,
    'isTransitive': true,
  },
  {
    'predicate': 'ERFORDERT_HITL',
    'domainType': 'Skill',
    'rangeType': 'SecurityPolicy',
    'isFunctional': true,
    'isTransitive': false,
  },
  // --- Coding infrastructure (see GEMINI.md §10) ---
  {
    'predicate': 'NUTZT_ENDPUNKT',
    'domainType': 'CodingAgent',
    'rangeType': 'InferenzEndpunkt',
    'isFunctional': false,
    'isTransitive': false,
  },
  {
    'predicate': 'UNTERSTUETZT_SPRACHE',
    'domainType': 'McpServer',
    'rangeType': 'ProgrammingLanguage',
    'isFunctional': false,
    'isTransitive': false,
  },
  {
    'predicate': 'BIETET_FAEHIGKEIT',
    'domainType': 'McpServer',
    'rangeType': 'McpFaehigkeit',
    'isFunctional': false,
    'isTransitive': false,
  },
  {
    'predicate': 'NUTZT_MCP',
    'domainType': 'CodingAgent',
    'rangeType': 'McpServer',
    'isFunctional': false,
    'isTransitive': false,
  },
];

/// Native ObjectBox-backed Knowledge Graph and T-Box/A-Box Ontology engine.
class OntologyStoreService {
  OntologyStoreService({
    required this.config,
    required this.stateDir,
  });

  MemoryConfig config;
  final String stateDir;

  Store? _store;
  bool _ownsStore = false;
  Box<OntologyRelationDef>? _relationBox;
  Box<OntologyNode>? _nodeBox;
  Box<OntologyEdge>? _edgeBox;
  Map<String, OntologyRelationDef>? _relationDefCache;
  bool _initialized = false;

  static const String primaryUserKey = 'user:primary';
  static const String hitlPolicyKey = 'policy:hitl_required';
  static const String backupFileName = 'ontology_backup.json';

  static const String predicateHeisst = 'HEISST';
  static const String predicateCanUseSkill = 'DARF_NUTZEN';
  static const String predicateHasCompetency = 'HAT_KOMPETENZ';
  static const String predicateSkillDomain = 'GEHOERT_ZU_DOMAIN';
  static const String predicateRequiresSkill = 'BENOETIGT_SKILL';
  static const String predicateRequiresHitl = 'ERFORDERT_HITL';

  // --- Coding infrastructure predicates (see GEMINI.md §10) ---
  static const String predicateUsesEndpoint = 'NUTZT_ENDPUNKT';
  static const String predicateSupportsLanguage = 'UNTERSTUETZT_SPRACHE';
  static const String predicateProvidesCapability = 'BIETET_FAEHIGKEIT';
  static const String predicateUsesMcp = 'NUTZT_MCP';

  static const Set<String> governancePredicates = {
    predicateCanUseSkill,
    predicateHasCompetency,
    predicateSkillDomain,
    predicateRequiresSkill,
    predicateRequiresHitl,
    predicateUsesEndpoint,
    predicateSupportsLanguage,
    predicateProvidesCapability,
    predicateUsesMcp,
  };

  static const Set<String> governanceEntityTypes = {
    'Agent',
    'Skill',
    'Domain',
    'SecurityPolicy',
    // Infrastructure nodes are system-managed configuration, not user facts.
    'CodingAgent',
    'InferenzEndpunkt',
    'CodingFaehigkeit',
    'McpServer',
    'McpFaehigkeit',
    'ProgrammingLanguage',
  };

  /// Infrastructure node types that the conversation fact extractor must never
  /// create, rewires or relabels. They are written exclusively through
  /// [upsertInfrastructureNode] (CodingOntologySeeder / config tooling) and are
  /// still part of [exportJson] / [importJson] (ontology_backup.json).
  static const Set<String> protectedInfrastructureEntityTypes = {
    'CodingAgent',
    'InferenzEndpunkt',
    'CodingFaehigkeit',
    'McpServer',
    'McpFaehigkeit',
    'ProgrammingLanguage',
    'SecurityPolicy',
  };

  /// True when [entityType] is a system-managed infrastructure node type.
  static bool isInfrastructureEntityType(String entityType) =>
      protectedInfrastructureEntityTypes.contains(entityType.trim());

  /// True when [node] is a system-managed infrastructure node.
  bool isInfrastructureNode(OntologyNode node) =>
      isInfrastructureEntityType(node.entityType) ||
      protectedInfrastructureCanonicalKeyPrefixes.any(
        (prefix) => node.canonicalKey.startsWith('$prefix:'),
      );

  static const List<String> protectedInfrastructureCanonicalKeyPrefixes = [
    'codingagent',
    'endpoint',
    'capability',
    'mcpserver',
    'mcp',
    'language',
    'policy',
  ];

  /// Returns all nodes of [entityType] (case-sensitive on the stored type).
  List<OntologyNode> getNodesByType(String entityType) {
    if (!_initialized || _nodeBox == null) return const [];
    final clean = entityType.trim();
    if (clean.isEmpty) return const [];
    final q = _nodeBox!.query(OntologyNode_.entityType.equals(clean)).build();
    try {
      return q.find();
    } finally {
      q.close();
    }
  }

  /// Returns the node with [canonicalKey] or `null`.
  OntologyNode? getNodeByKey(String canonicalKey) {
    if (!_initialized || _nodeBox == null) return null;
    return _findNodeByKeySync(canonicalKey.trim());
  }

  /// Creates or updates a system-managed infrastructure node (CodingAgent,
  /// InferenzEndpunkt, McpServer, ...). Unlike [assertFact] this is allowed to
  /// write [metadata] and to touch protected node types.
  Future<OntologyNode> upsertInfrastructureNode({
    required String canonicalKey,
    required String label,
    required String entityType,
    Map<String, dynamic>? metadata,
  }) async {
    _ensureReady();
    final cleanKey = canonicalKey.trim();
    if (cleanKey.isEmpty) {
      throw ArgumentError.value(canonicalKey, 'canonicalKey', 'must not be empty');
    }
    return _store!.runInTransaction(TxMode.write, () {
      return _upsertNodeSync(
        canonicalKey: cleanKey,
        label: label.trim().isEmpty ? cleanKey : label.trim(),
        entityType: entityType.trim().isEmpty ? 'Entity' : entityType.trim(),
        metadataJson: metadata == null ? null : jsonEncode(metadata),
      );
    });
  }

  static String agentCanonicalKey(String agentId) => 'agent:${agentId.trim()}';
  static String skillCanonicalKey(String slug) =>
      'skill:${slug.trim().toLowerCase()}';
  static String domainCanonicalKey(String category) =>
      canonicalizeKey('Domain', category.trim().isEmpty ? 'general' : category);

  bool get isInitialized => _initialized;

  /// Update memory configuration dynamically.
  void updateConfig(MemoryConfig newConfig) {
    config = newConfig;
  }

  /// Initialize ObjectBox boxes using an optional [sharedStore] (from RAGMemoryEngine)
  /// or opening a dedicated store in `$stateDir/objectbox_ontology`.
  Future<void> initialize({Store? sharedStore}) async {
    if (_initialized) return;

    try {
      if (sharedStore != null) {
        _store = sharedStore;
        _ownsStore = false;
      } else {
        _store = await openStore(directory: p.join(stateDir, 'objectbox_ontology'));
        _ownsStore = true;
      }

      _relationBox = _store!.box<OntologyRelationDef>();
      _nodeBox = _store!.box<OntologyNode>();
      _edgeBox = _store!.box<OntologyEdge>();
      _initialized = true;

      // Apply pending portable JSON restore if present (created during config.restore)
      final pendingBackup = File(p.join(stateDir, backupFileName));
      if (await pendingBackup.exists()) {
        try {
          final raw = await pendingBackup.readAsString();
          await importJson(raw);
          await pendingBackup.delete();
          _log.info('Applied pending ontology restore from ${pendingBackup.path}');
        } catch (e) {
          _log.warning('Failed to apply pending ontology backup: $e');
        }
      }

      await _seedDefaultRelations();
      _log.info(
        'OntologyStoreService initialized (${_ownsStore ? "standalone" : "shared"} store at $stateDir)',
      );
    } catch (e) {
      _log.severe('Failed to initialize OntologyStoreService: $e');
    }
  }

  /// Close references and release the ObjectBox store if owned by this service.
  Future<void> close() async {
    if (_ownsStore) {
      _store?.close();
    }
    _store = null;
    _ownsStore = false;
    _relationBox = null;
    _nodeBox = null;
    _edgeBox = null;
    _relationDefCache = null;
    _initialized = false;
  }

  Map<String, OntologyRelationDef> _getRelationDefCacheSync() {
    if (_relationDefCache != null) return _relationDefCache!;
    final map = <String, OntologyRelationDef>{
      for (final r in _relationBox!.getAll()) r.predicate: r,
    };
    _relationDefCache = map;
    return map;
  }

  /// Idempotently seeds default T-Box relation rules on startup and cleans up
  /// any legacy `HEISST` self-edges.
  Future<void> _seedDefaultRelations() async {
    if (_store == null || _relationBox == null) return;

    _store!.runInTransaction(TxMode.write, () {
      for (final item in _defaultRelations) {
        final pred = item['predicate'] as String;
        final existing = _findRelationDefSync(pred);
        if (existing == null) {
          _relationBox!.put(
            OntologyRelationDef(
              predicate: pred,
              domainType: item['domainType'] as String,
              rangeType: item['rangeType'] as String,
              isFunctional: item['isFunctional'] as bool,
              isTransitive: item['isTransitive'] as bool,
            ),
          );
        }
      }
      _cleanupHeisstSelfEdgesSync();
    });
    _relationDefCache = null;
  }

  /// Defines or updates an explicit T-Box relation rule.
  Future<OntologyRelationDef> defineRelation({
    required String predicate,
    String domainType = 'Entity',
    String rangeType = 'Entity',
    bool isFunctional = false,
    bool isTransitive = false,
  }) async {
    _ensureReady();
    final normPred = normalizePredicate(predicate);
    if (normPred.isEmpty) {
      throw ArgumentError.value(predicate, 'predicate', 'Predicate must not be empty');
    }

    final def = _store!.runInTransaction(TxMode.write, () {
      final existing = _findRelationDefSync(normPred);
      final def = existing ??
          OntologyRelationDef(
            predicate: normPred,
            domainType: domainType,
            rangeType: rangeType,
            isFunctional: isFunctional,
            isTransitive: isTransitive,
          );
      if (existing != null) {
        def.domainType = domainType;
        def.rangeType = rangeType;
        def.isFunctional = isFunctional;
        def.isTransitive = isTransitive;
      }
      _relationBox!.put(def);
      return def;
    });
    _relationDefCache = null;
    return def;
  }

  /// Synchronizes the configured primary user profile to the `user:primary` anchor node.
  Future<void> syncUserProfile(UserConfig user) async {
    if (!_initialized || _store == null || _edgeBox == null) return;
    final cleanName = user.name.trim();
    final label = cleanName.isNotEmpty ? cleanName : 'User';

    _store!.runInTransaction(TxMode.write, () {
      final userNode = _upsertNodeSync(
        canonicalKey: primaryUserKey,
        label: label,
        entityType: 'Person',
      );
      _removeEdgesSync(
        subjectId: userNode.obxId,
        predicate: predicateHeisst,
      );
    });
  }

  /// Asserts a structured triple `(subject, predicate, object)` with T-Box rule enforcement.
  ///
  /// - Functional predicates (e.g. `WOHNT_IN`) overwrite existing edges of the
  ///   same predicate for the subject.
  /// - Non-functional predicates (e.g. `MAG`) allow multiple distinct objects
  ///   while deduplicating exact `(subject, predicate, object)` triples.
  Future<OntologyAssertResult> assertFact({
    required String subjectLabel,
    String subjectType = 'Entity',
    String? subjectKey,
    required String predicate,
    required String objectLabel,
    String objectType = 'Entity',
    String? objectKey,
    double confidence = 1.0,
    bool autoDefineRelation = true,
    /// When true (used by the conversation fact extractor), writes that would
    /// create, relabel or rewire a protected infrastructure node are rejected
    /// with a [StateError]. Protects seeded CodingAgent/InferenzEndpunkt/
    /// McpServer nodes from memory poisoning while keeping them in backups.
    bool protectInfrastructure = false,
  }) async {
    _ensureReady();

    final cleanSubject = subjectLabel.trim();
    final cleanObject = objectLabel.trim();
    final normPredicate = normalizePredicate(predicate);

    if (cleanSubject.isEmpty) {
      throw ArgumentError.value(subjectLabel, 'subjectLabel', 'Subject must not be empty');
    }
    if (cleanObject.isEmpty) {
      throw ArgumentError.value(objectLabel, 'objectLabel', 'Object must not be empty');
    }
    if (normPredicate.isEmpty) {
      throw ArgumentError.value(predicate, 'predicate', 'Predicate must not be empty');
    }

    final clampedConfidence = confidence.clamp(0.0, 1.0).toDouble();

    return _store!.runInTransaction(TxMode.write, () {
      var relDef = _findRelationDefSync(normPredicate);
      if (relDef == null) {
        if (!autoDefineRelation) {
          throw StateError('Unknown ontology predicate: $normPredicate');
        }
        relDef = OntologyRelationDef(
          predicate: normPredicate,
          domainType: subjectType.trim().isEmpty ? 'Entity' : subjectType.trim(),
          rangeType: objectType.trim().isEmpty ? 'Entity' : objectType.trim(),
          isFunctional: false,
          isTransitive: false,
        );
        _relationBox!.put(relDef);
      }

      final effectiveSubjType = _resolveNodeType(subjectType, relDef.domainType);
      final effectiveObjType = _resolveNodeType(objectType, relDef.rangeType);

      if (protectInfrastructure) {
        if (governancePredicates.contains(normPredicate)) {
          throw StateError(
            'Protected infrastructure predicate "$normPredicate": '
            'conversation extraction may not modify system-managed edges.',
          );
        }
        if (isInfrastructureEntityType(effectiveSubjType) ||
            isInfrastructureEntityType(effectiveObjType)) {
          throw StateError(
            'Protected infrastructure entity type '
            '("$effectiveSubjType" -> "$effectiveObjType"): '
            'conversation extraction may not write system-managed nodes.',
          );
        }
        for (final key in [
          if (subjectKey != null && subjectKey.trim().isNotEmpty)
            subjectKey.trim(),
          if (objectKey != null && objectKey.trim().isNotEmpty)
            objectKey.trim(),
        ]) {
          final existing = _findNodeByKeySync(key);
          if (existing != null && isInfrastructureNode(existing)) {
            throw StateError(
              'Protected infrastructure node "$key" '
              '(entityType "${existing.entityType}") cannot be modified '
              'by conversation extraction.',
            );
          }
        }
      }

      final resolvedSubjKey =
          (subjectKey != null && subjectKey.trim().isNotEmpty)
              ? subjectKey.trim()
              : _resolveOrCanonicalizeKeySync(effectiveSubjType, cleanSubject);

      // Option 1 (no self-echo): HEISST updates the subject node's label
      // directly instead of creating a redundant (X) -[HEISST]-> (X) edge.
      if (normPredicate == predicateHeisst) {
        final existingSubject = _findNodeByKeySync(resolvedSubjKey);
        final previousLabel = existingSubject?.label;
        final subjectNode = _upsertNodeSync(
          canonicalKey: resolvedSubjKey,
          label: cleanObject,
          entityType: effectiveSubjType,
        );
        final removedCount = _removeEdgesSync(
          subjectId: subjectNode.obxId,
          predicate: predicateHeisst,
        );
        return OntologyAssertResult(
          subject: subjectNode,
          predicate: normPredicate,
          object: subjectNode,
          confidence: clampedConfidence,
          replacedCount: removedCount,
          wasDuplicate: existingSubject != null && previousLabel == cleanObject,
          isFunctional: relDef.isFunctional,
        );
      }

      final resolvedObjKey =
          (objectKey != null && objectKey.trim().isNotEmpty)
              ? objectKey.trim()
              : _resolveOrCanonicalizeKeySync(effectiveObjType, cleanObject);

      final subjectNode = _upsertNodeSync(
        canonicalKey: resolvedSubjKey,
        label: cleanSubject,
        entityType: effectiveSubjType,
      );
      final objectNode = _upsertNodeSync(
        canonicalKey: resolvedObjKey,
        label: cleanObject,
        entityType: effectiveObjType,
      );

      final q = _edgeBox!
          .query(
            OntologyEdge_.subjectId.equals(subjectNode.obxId) &
                OntologyEdge_.predicate.equals(normPredicate),
          )
          .build();
      final List<OntologyEdge> existingEdges;
      try {
        existingEdges = q.find();
      } finally {
        q.close();
      }

      final now = DateTime.now();
      OntologyEdge? exactMatch;
      final toRemoveIds = <int>[];

      for (final edge in existingEdges) {
        if (edge.objectId == objectNode.obxId) {
          exactMatch = edge;
        } else if (relDef.isFunctional) {
          toRemoveIds.add(edge.obxId);
        }
      }

      if (toRemoveIds.isNotEmpty) {
        _edgeBox!.removeMany(toRemoveIds);
      }

      if (exactMatch != null) {
        exactMatch.confidence = clampedConfidence;
        exactMatch.createdAt = now;
        _edgeBox!.put(exactMatch);
        return OntologyAssertResult(
          subject: subjectNode,
          predicate: normPredicate,
          object: objectNode,
          edge: exactMatch,
          replacedCount: toRemoveIds.length,
          wasDuplicate: true,
          isFunctional: relDef.isFunctional,
        );
      }

      final newEdge = OntologyEdge(
        subjectId: subjectNode.obxId,
        predicate: normPredicate,
        objectId: objectNode.obxId,
        confidence: clampedConfidence,
        createdAt: now,
      );
      _edgeBox!.put(newEdge);

      return OntologyAssertResult(
        subject: subjectNode,
        predicate: normPredicate,
        object: objectNode,
        edge: newEdge,
        replacedCount: toRemoveIds.length,
        wasDuplicate: false,
        isFunctional: relDef.isFunctional,
      );
    });
  }

  /// Queries facts for [entityQuery] with BFS multi-hop traversal and cycle detection.
  ///
  /// Resolves implicit multi-hop chains (e.g. `Peter -> Zürich -> Schweiz`) up to
  /// [maxDepth] hops (clamped to `1..4`).
  Future<OntologyQueryResult> queryFactsForEntity(
    String entityQuery, {
    int maxDepth = 2,
    int maxResults = 30,
    bool includeIncoming = true,
    double minConfidence = 0.0,
  }) async {
    if (!_initialized || _store == null || _nodeBox == null || _edgeBox == null) {
      return OntologyQueryResult(
        query: entityQuery,
        rootNodes: const [],
        directFacts: const [],
        inferredFacts: const [],
      );
    }

    final cleanQuery = entityQuery.trim();
    if (cleanQuery.isEmpty) {
      return OntologyQueryResult(
        query: entityQuery,
        rootNodes: const [],
        directFacts: const [],
        inferredFacts: const [],
      );
    }

    final effectiveDepth = maxDepth.clamp(1, 4);
    final rootNodes = _resolveNodesSync(cleanQuery);
    if (rootNodes.isEmpty) {
      return OntologyQueryResult(
        query: entityQuery,
        rootNodes: const [],
        directFacts: const [],
        inferredFacts: const [],
      );
    }

    // Seed on-demand node cache with root nodes & use cached T-Box relation map.
    final nodeCache = <int, OntologyNode>{
      for (final r in rootNodes) r.obxId: r,
    };
    final relDefCache = _getRelationDefCacheSync();

    final directFacts = <OntologyTriple>[];
    final inferredFacts = <OntologyTriple>[];
    final visitedNodeIds = <int>{};
    final visitedEdgeIds = <int>{};
    final seenInferredKeys = <String>{};

    final queue = Queue<_TraversalItem>();
    for (final root in rootNodes) {
      if (visitedNodeIds.add(root.obxId)) {
        queue.add(
          _TraversalItem(
            rootNode: root,
            currentNode: root,
            depth: 0,
            pathChain: const [],
            predicatesChain: const [],
            minConfidence: 1.0,
          ),
        );
      }
    }

    int totalCollected() => directFacts.length + inferredFacts.length;

    while (queue.isNotEmpty && totalCollected() < maxResults) {
      final current = queue.removeFirst();
      if (current.depth >= effectiveDepth) continue;

      final outgoing = _getOutgoingEdgesSync(
        current.currentNode.obxId,
        minConfidence: minConfidence,
      );
      _loadNodesByIdsSync(outgoing.map((e) => e.objectId), nodeCache);

      for (final edge in outgoing) {
        if (totalCollected() >= maxResults) break;

        final targetNode = nodeCache[edge.objectId];
        if (targetNode == null) continue;

        final stepLabel =
            '${current.currentNode.label} --[${edge.predicate}]--> ${targetNode.label}';
        final nextPath = [...current.pathChain, stepLabel];
        final nextPreds = [...current.predicatesChain, edge.predicate];
        final pathConfidence =
            edge.confidence < current.minConfidence ? edge.confidence : current.minConfidence;
        final hopDepth = current.depth + 1;

        if (visitedEdgeIds.add(edge.obxId)) {
          final isGov = isGovernanceTriple(
            current.currentNode,
            edge.predicate,
            targetNode,
          );
          final triple = OntologyTriple(
            edgeId: hopDepth == 1 ? edge.obxId : null,
            subject: current.currentNode,
            predicate: edge.predicate,
            object: targetNode,
            confidence: edge.confidence,
            createdAt: edge.createdAt,
            isInferred: hopDepth > 1,
            hopDepth: hopDepth,
            pathChain: hopDepth > 1 ? nextPath : const [],
            isGovernance: isGov,
          );

          if (hopDepth == 1) {
            directFacts.add(triple);
          } else {
            inferredFacts.add(triple);
          }
        }

        // Emit homogeneous transitive shortcut if all predicates from root are the same transitive predicate
        if (hopDepth >= 2 && totalCollected() < maxResults) {
          final firstPred = nextPreds.first;
          final isHomogeneousTransitive =
              nextPreds.every((p) => p == firstPred) &&
              (relDefCache[firstPred]?.isTransitive ?? false);

          if (isHomogeneousTransitive && current.rootNode.obxId != targetNode.obxId) {
            final shortcutKey =
                '${current.rootNode.obxId}|$firstPred|${targetNode.obxId}';
            if (seenInferredKeys.add(shortcutKey)) {
              inferredFacts.add(
                OntologyTriple(
                  subject: current.rootNode,
                  predicate: firstPred,
                  object: targetNode,
                  confidence: pathConfidence,
                  createdAt: edge.createdAt,
                  isInferred: true,
                  hopDepth: hopDepth,
                  pathChain: nextPath,
                  isGovernance: isGovernanceTriple(
                    current.rootNode,
                    firstPred,
                    targetNode,
                  ),
                ),
              );
            }
          }
        }

        // Continue BFS only if target hasn't been expanded (cycle prevention)
        if (hopDepth < effectiveDepth && visitedNodeIds.add(targetNode.obxId)) {
          queue.add(
            _TraversalItem(
              rootNode: current.rootNode,
              currentNode: targetNode,
              depth: hopDepth,
              pathChain: nextPath,
              predicatesChain: nextPreds,
              minConfidence: pathConfidence,
            ),
          );
        }
      }

      // Include 1-hop incoming edges for root nodes for bidirectional context
      if (includeIncoming && current.depth == 0) {
        final incoming = _getIncomingEdgesSync(
          current.currentNode.obxId,
          minConfidence: minConfidence,
        );
        _loadNodesByIdsSync(incoming.map((e) => e.subjectId), nodeCache);
        for (final edge in incoming) {
          if (totalCollected() >= maxResults) break;
          if (!visitedEdgeIds.add(edge.obxId)) continue;
          final sourceNode = nodeCache[edge.subjectId];
          if (sourceNode == null) continue;
          directFacts.add(
            OntologyTriple(
              edgeId: edge.obxId,
              subject: sourceNode,
              predicate: edge.predicate,
              object: current.currentNode,
              confidence: edge.confidence,
              createdAt: edge.createdAt,
              isInferred: false,
              hopDepth: 1,
              isGovernance: isGovernanceTriple(
                sourceNode,
                edge.predicate,
                current.currentNode,
              ),
            ),
          );
        }
      }
    }

    return OntologyQueryResult(
      query: entityQuery,
      rootNodes: rootNodes,
      directFacts: directFacts,
      inferredFacts: inferredFacts,
    );
  }

  static const Set<String> _personNameStopwords = {
    'von',
    'van',
    'der',
    'den',
    'des',
    'dem',
    'die',
    'das',
    'del',
    'dos',
    'und',
    'mit',
    'bei',
    'aus',
    'zum',
    'zur',
    'fuer',
    'für',
    'the',
    'and',
    'for',
    'wer',
    'wie',
    'was',
    'ist',
    'hat',
    'war',
    'sind',
    'who',
    'what',
    'how',
    'has',
    'have',
    'user',
  };

  /// Finds existing [OntologyNode]s whose labels appear in [text] without LLM calls.
  ///
  /// Matches full labels (whitespace-normalized & umlaut-aware) first, and also
  /// supports partial token matches on multi-part `Person` node labels when
  /// [includePartialPersonMatches] is `true`.
  List<OntologyNode> findMatchingNodesInText(
    String text, {
    int limit = 5,
    Set<String> excludeEntityTypes = governanceEntityTypes,
    bool includePartialPersonMatches = true,
  }) {
    if (!_initialized || _nodeBox == null) return const [];
    final normalizedText = text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (normalizedText.isEmpty) return const [];

    final textLower = normalizedText.toLowerCase();
    final textSlugBounded = '_${_slugify(normalizedText)}_';
    final List<OntologyNode> allNodes;
    if (excludeEntityTypes.isEmpty) {
      allNodes = _nodeBox!.getAll();
    } else {
      Condition<OntologyNode>? cond;
      for (final excluded in excludeEntityTypes) {
        final c = OntologyNode_.entityType.notEquals(excluded);
        cond = cond == null ? c : (cond & c);
      }
      final q = _nodeBox!.query(cond).build();
      try {
        allNodes = q.find();
      } finally {
        q.close();
      }
    }

    // Sort longest labels first so specific multi-part entities match before substrings
    allNodes.sort((a, b) => b.label.length.compareTo(a.label.length));

    final scoredMatches = <({OntologyNode node, int score})>[];
    final matchedKeys = <String>{};
    final coveredPersonTokens = <String>{};

    // Pass 1: Full-label matches (word-boundary regex or umlaut-folded slug boundary)
    for (final node in allNodes) {
      final normalizedLabel = node.label.trim().replaceAll(RegExp(r'\s+'), ' ');
      if (normalizedLabel.length < 3) continue;

      final isFullMatch = _matchesTextCandidate(
        normalizedText: normalizedText,
        textLower: textLower,
        textSlugBounded: textSlugBounded,
        candidate: normalizedLabel,
      );

      if (isFullMatch && matchedKeys.add(node.canonicalKey)) {
        scoredMatches.add((node: node, score: 1000 + normalizedLabel.length));
        if (node.entityType == 'Person') {
          for (final token in _extractPersonTokens(normalizedLabel)) {
            coveredPersonTokens.add(token.toLowerCase());
            coveredPersonTokens.add(_slugify(token));
          }
        }
      }
    }

    // Pass 2: Partial token matches on known multi-part Person nodes
    if (includePartialPersonMatches) {
      for (final node in allNodes) {
        if (node.entityType != 'Person') continue;
        if (matchedKeys.contains(node.canonicalKey)) continue;

        final tokens = _extractPersonTokens(node.label);
        if (tokens.length < 2) continue;

        var matchedTokenCount = 0;
        var matchedCharCount = 0;
        for (final token in tokens) {
          final tokenLower = token.toLowerCase();
          final tokenSlug = _slugify(token);
          if (coveredPersonTokens.contains(tokenLower) ||
              coveredPersonTokens.contains(tokenSlug)) {
            continue;
          }

          if (_matchesTextCandidate(
            normalizedText: normalizedText,
            textLower: textLower,
            textSlugBounded: textSlugBounded,
            candidate: token,
          )) {
            matchedTokenCount++;
            matchedCharCount += token.length;
          }
        }

        if (matchedTokenCount > 0 && matchedKeys.add(node.canonicalKey)) {
          scoredMatches.add((
            node: node,
            score: matchedTokenCount * 100 + matchedCharCount,
          ));
        }
      }
    }

    scoredMatches.sort((a, b) {
      final cmp = b.score.compareTo(a.score);
      if (cmp != 0) return cmp;
      return b.node.label.length.compareTo(a.node.label.length);
    });

    return scoredMatches.take(limit).map((m) => m.node).toList();
  }

  static bool _matchesTextCandidate({
    required String normalizedText,
    required String textLower,
    required String textSlugBounded,
    required String candidate,
  }) {
    final candidateLower = candidate.toLowerCase();
    if (textLower.contains(candidateLower)) {
      final escaped = RegExp.escape(candidateLower);
      final suffix = candidate.length >= 4
          ? "(?:['\\u2019]?s)?"
          : "(?:['\\u2019]s)?";
      final wordPattern = RegExp(
        '(^|[^\\p{L}\\p{N}_])$escaped$suffix(\$|[^\\p{L}\\p{N}_])',
        caseSensitive: false,
        unicode: true,
      );
      if (wordPattern.hasMatch(normalizedText)) {
        return true;
      }
    }

    final candidateSlug = _slugify(candidate);
    return candidateSlug.length >= 3 &&
        candidateSlug != 'unknown' &&
        textSlugBounded.contains('_${candidateSlug}_');
  }

  static List<String> _extractPersonTokens(String label) {
    return label
        .trim()
        .split(RegExp(r'[\s\-,]+'))
        .map((t) => t.trim())
        .where(
          (t) =>
              t.length >= 3 && !_personNameStopwords.contains(t.toLowerCase()),
        )
        .toList();
  }

  /// Returns whether a triple belongs to the Skill / Agent governance layer.
  static bool isGovernanceTriple(
    OntologyNode subject,
    String predicate,
    OntologyNode object,
  ) {
    return governancePredicates.contains(predicate) ||
        governanceEntityTypes.contains(subject.entityType) ||
        governanceEntityTypes.contains(object.entityType);
  }

  /// Returns all T-Box relation definitions.
  List<OntologyRelationDef> getAllRelationDefs() {
    if (!_initialized || _relationBox == null) return const [];
    return _relationBox!.getAll();
  }

  /// Returns summary statistics for the ontology store.
  OntologyStats getStats() {
    if (!_initialized || _relationBox == null || _nodeBox == null || _edgeBox == null) {
      return const OntologyStats(relationCount: 0, nodeCount: 0, edgeCount: 0);
    }

    final nodes = _nodeBox!.getAll();
    final edges = _edgeBox!.getAll();
    final nodeCache = <int, OntologyNode>{
      for (final n in nodes) n.obxId: n,
    };

    var skillCount = 0;
    for (final node in nodes) {
      if (node.entityType == 'Skill') {
        skillCount++;
      }
    }

    final linkedSkillIds = <int>{};
    var personalEdgeCount = 0;
    var governanceEdgeCount = 0;

    for (final edge in edges) {
      final subj = nodeCache[edge.subjectId];
      final obj = nodeCache[edge.objectId];
      if (subj == null || obj == null) continue;

      if (edge.predicate == predicateCanUseSkill && obj.entityType == 'Skill') {
        linkedSkillIds.add(obj.obxId);
      }

      if (isGovernanceTriple(subj, edge.predicate, obj)) {
        governanceEdgeCount++;
      } else {
        personalEdgeCount++;
      }
    }

    return OntologyStats(
      relationCount: _relationBox!.count(),
      nodeCount: nodes.length,
      edgeCount: edges.length,
      skillCount: skillCount,
      linkedSkillCount: linkedSkillIds.length,
      personalEdgeCount: personalEdgeCount,
      governanceEdgeCount: governanceEdgeCount,
    );
  }

  /// Returns all resolved triples in the ontology without pagination caps,
  /// sorted newest-first.
  List<OntologyTriple> getAllTriples() {
    if (!_initialized || _nodeBox == null || _edgeBox == null) {
      return const [];
    }

    final nodeCache = <int, OntologyNode>{
      for (final n in _nodeBox!.getAll()) n.obxId: n,
    };
    final edges = _edgeBox!.getAll();
    final triples = <OntologyTriple>[];

    for (final edge in edges) {
      final subj = nodeCache[edge.subjectId];
      final obj = nodeCache[edge.objectId];
      if (subj == null || obj == null) continue;

      triples.add(
        OntologyTriple(
          edgeId: edge.obxId,
          subject: subj,
          predicate: edge.predicate,
          object: obj,
          confidence: edge.confidence,
          createdAt: edge.createdAt,
          isInferred: false,
          hopDepth: 1,
          isGovernance: isGovernanceTriple(subj, edge.predicate, obj),
        ),
      );
    }

    triples.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return triples;
  }

  /// Lists resolved triples filtered by [category] (`all`, `personal`, `governance`)
  /// and case-insensitive search [query], sorted newest-first.
  ({List<OntologyTriple> facts, int totalCount}) listFacts({
    String category = 'all',
    String query = '',
    int limit = 200,
    int offset = 0,
  }) {
    if (!_initialized || _nodeBox == null || _edgeBox == null) {
      return (facts: const <OntologyTriple>[], totalCount: 0);
    }

    final nodeCache = <int, OntologyNode>{
      for (final n in _nodeBox!.getAll()) n.obxId: n,
    };
    final edges = _edgeBox!.getAll();
    final normalizedCat = category.trim().toLowerCase();
    final normalizedQuery = query.trim().toLowerCase();

    final matched = <OntologyTriple>[];
    for (final edge in edges) {
      final subj = nodeCache[edge.subjectId];
      final obj = nodeCache[edge.objectId];
      if (subj == null || obj == null) continue;

      final isGov = isGovernanceTriple(subj, edge.predicate, obj);
      if (normalizedCat == 'personal' && isGov) continue;
      if (normalizedCat == 'governance' && !isGov) continue;

      if (normalizedQuery.isNotEmpty) {
        final haystacks = [
          subj.label,
          subj.canonicalKey,
          subj.entityType,
          edge.predicate,
          obj.label,
          obj.canonicalKey,
          obj.entityType,
        ];
        final hits = haystacks.any((h) => h.toLowerCase().contains(normalizedQuery));
        if (!hits) continue;
      }

      matched.add(
        OntologyTriple(
          edgeId: edge.obxId,
          subject: subj,
          predicate: edge.predicate,
          object: obj,
          confidence: edge.confidence,
          createdAt: edge.createdAt,
          isInferred: false,
          hopDepth: 1,
          isGovernance: isGov,
        ),
      );
    }

    matched.sort((a, b) => b.createdAt.compareTo(a.createdAt));

    final totalCount = matched.length;
    final safeOffset = offset.clamp(0, totalCount);
    final safeLimit = limit.clamp(1, 1000);
    final end = (safeOffset + safeLimit).clamp(0, totalCount);

    return (
      facts: matched.sublist(safeOffset, end),
      totalCount: totalCount,
    );
  }

  /// Lists entity nodes filtered by [category] (`all`, `personal`, `governance`)
  /// and case-insensitive [query], including each node's incident edge count.
  List<OntologyNodeSummary> listNodes({
    String category = 'all',
    String query = '',
  }) {
    if (!_initialized || _nodeBox == null || _edgeBox == null) {
      return const [];
    }

    final nodes = _nodeBox!.getAll();
    final edges = _edgeBox!.getAll();
    final edgeCounts = <int, int>{};
    for (final edge in edges) {
      edgeCounts[edge.subjectId] = (edgeCounts[edge.subjectId] ?? 0) + 1;
      if (edge.objectId != edge.subjectId) {
        edgeCounts[edge.objectId] = (edgeCounts[edge.objectId] ?? 0) + 1;
      }
    }

    final normalizedCat = category.trim().toLowerCase();
    final normalizedQuery = query.trim().toLowerCase();
    final summaries = <OntologyNodeSummary>[];

    for (final node in nodes) {
      final isGov = governanceEntityTypes.contains(node.entityType);
      if (normalizedCat == 'personal' && isGov) continue;
      if (normalizedCat == 'governance' && !isGov) continue;

      if (normalizedQuery.isNotEmpty) {
        final hits = node.label.toLowerCase().contains(normalizedQuery) ||
            node.canonicalKey.toLowerCase().contains(normalizedQuery) ||
            node.entityType.toLowerCase().contains(normalizedQuery);
        if (!hits) continue;
      }

      summaries.add(
        OntologyNodeSummary(
          nodeId: node.obxId,
          canonicalKey: node.canonicalKey,
          label: node.label,
          entityType: node.entityType,
          edgeCount: edgeCounts[node.obxId] ?? 0,
          isGovernance: isGov,
          updatedAt: node.updatedAt,
        ),
      );
    }

    summaries.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return summaries;
  }

  /// Deletes a single fact edge by its ObjectBox [edgeId].
  Future<bool> deleteEdge(int edgeId) async {
    if (!_initialized || _store == null || _edgeBox == null) {
      return false;
    }
    return _store!.runInTransaction(TxMode.write, () {
      return _edgeBox!.remove(edgeId);
    });
  }

  /// Deletes an entity node by [canonicalKey] along with all incident edges.
  Future<bool> deleteNode(String canonicalKey) async {
    if (!_initialized || _store == null || _nodeBox == null || _edgeBox == null) {
      return false;
    }
    final cleanKey = canonicalKey.trim();
    if (cleanKey.isEmpty) return false;
    return _store!.runInTransaction(TxMode.write, () {
      final node = _findNodeByKeySync(cleanKey);
      if (node == null) return false;
      _deleteNodeAndEdgesSync(node.obxId);
      return true;
    });
  }

  /// Exports the full T-Box and A-Box as portable JSON using `canonicalKey` references.
  Future<String> exportJson() async {
    if (!_initialized || _relationBox == null || _nodeBox == null || _edgeBox == null) {
      return jsonEncode({
        'version': 1,
        'exportedAt': DateTime.now().toIso8601String(),
        'relations': const <dynamic>[],
        'nodes': const <dynamic>[],
        'edges': const <dynamic>[],
      });
    }

    final relations = _relationBox!.getAll();
    final nodes = _nodeBox!.getAll();
    final edges = _edgeBox!.getAll();

    final idToKey = <int, String>{
      for (final node in nodes) node.obxId: node.canonicalKey,
    };

    final serializedEdges = <Map<String, dynamic>>[];
    for (final edge in edges) {
      final subjKey = idToKey[edge.subjectId];
      final objKey = idToKey[edge.objectId];
      if (subjKey == null || objKey == null) continue;
      serializedEdges.add({
        'subjectKey': subjKey,
        'predicate': edge.predicate,
        'objectKey': objKey,
        'confidence': edge.confidence,
        'createdAt': edge.createdAt.toIso8601String(),
      });
    }

    return jsonEncode({
      'version': 1,
      'exportedAt': DateTime.now().toIso8601String(),
      'relations': relations.map((r) => r.toJson()).toList(),
      'nodes': nodes.map((n) => n.toJson()).toList(),
      'edges': serializedEdges,
    });
  }

  /// Restores T-Box and A-Box from a portable JSON export, remapping node IDs.
  Future<void> importJson(String jsonData) async {
    _ensureReady();
    final decoded = jsonDecode(jsonData);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid ontology backup format: root must be an object');
    }

    final rawRelations = decoded['relations'] as List<dynamic>? ?? const [];
    final rawNodes = decoded['nodes'] as List<dynamic>? ?? const [];
    final rawEdges = decoded['edges'] as List<dynamic>? ?? const [];

    _store!.runInTransaction(TxMode.write, () {
      _edgeBox!.removeAll();
      _nodeBox!.removeAll();
      _relationBox!.removeAll();

      for (final item in rawRelations) {
        if (item is Map<String, dynamic>) {
          _relationBox!.put(OntologyRelationDef.fromJson(item));
        } else if (item is Map) {
          _relationBox!.put(OntologyRelationDef.fromJson(Map<String, dynamic>.from(item)));
        }
      }

      final keyToId = <String, int>{};
      for (final item in rawNodes) {
        final map = item is Map<String, dynamic>
            ? item
            : Map<String, dynamic>.from(item as Map);
        final node = OntologyNode.fromJson(map);
        final id = _nodeBox!.put(node);
        keyToId[node.canonicalKey] = id;
      }

      for (final item in rawEdges) {
        final map = item is Map<String, dynamic>
            ? item
            : Map<String, dynamic>.from(item as Map);
        final subjId = keyToId[map['subjectKey'] as String? ?? ''];
        final objId = keyToId[map['objectKey'] as String? ?? ''];
        final pred = map['predicate'] as String? ?? '';
        if (subjId == null || objId == null || pred.isEmpty) continue;

        _edgeBox!.put(
          OntologyEdge(
            subjectId: subjId,
            predicate: normalizePredicate(pred),
            objectId: objId,
            confidence: (map['confidence'] as num?)?.toDouble() ?? 1.0,
            createdAt: map['createdAt'] != null
                ? DateTime.tryParse(map['createdAt'] as String) ?? DateTime.now()
                : DateTime.now(),
          ),
        );
      }
    });

    _relationDefCache = null;
    await _seedDefaultRelations();
    _log.info(
      'Imported ontology backup: ${rawRelations.length} relations, ${rawNodes.length} nodes, ${rawEdges.length} edges',
    );
  }

  /// Clears all ontology edges, nodes, and relation definitions.
  /// Set [reseedDefaults] to `true` when clearing user knowledge while keeping T-Box rules.
  Future<void> clear({bool reseedDefaults = false}) async {
    if (!_initialized || _store == null || _edgeBox == null || _nodeBox == null || _relationBox == null) {
      return;
    }

    _store!.runInTransaction(TxMode.write, () {
      _edgeBox!.removeAll();
      _nodeBox!.removeAll();
      _relationBox!.removeAll();
    });
    _relationDefCache = null;

    if (reseedDefaults) {
      await _seedDefaultRelations();
    }
    _log.info('Cleared ontology store (reseedDefaults: $reseedDefaults)');
  }

  /// Normalizes a predicate string to `UPPER_SNAKE_CASE`.
  static String normalizePredicate(String raw) {
    var s = raw.trim().toUpperCase();
    s = s
        .replaceAll('Ä', 'AE')
        .replaceAll('Ö', 'OE')
        .replaceAll('Ü', 'UE')
        .replaceAll('ß', 'SS');
    s = s.replaceAll(RegExp(r'[^A-Z0-9]+'), '_');
    s = s.replaceAll(RegExp(r'^_+|_+$'), '');
    return s;
  }

  /// Produces a deterministic canonical key `<type>:<slug>` for an entity.
  static String canonicalizeKey(String entityType, String label) {
    final typeSlug = _slugify(entityType.isEmpty ? 'entity' : entityType);
    final labelSlug = _slugify(label);
    return '$typeSlug:$labelSlug';
  }

  static String _slugify(String raw) {
    var s = raw.trim().toLowerCase();
    s = s
        .replaceAll('ä', 'ae')
        .replaceAll('ö', 'oe')
        .replaceAll('ü', 'ue')
        .replaceAll('ß', 'ss');
    s = s.replaceAll(RegExp(r'[^a-z0-9]+'), '_');
    s = s.replaceAll(RegExp(r'^_+|_+$'), '');
    return s.isEmpty ? 'unknown' : s;
  }

  // ---------------------------------------------------------------------------
  // Skill & Agent Permission Graph Synchronization
  // ---------------------------------------------------------------------------

  /// Synchronizes all installed [skills] into the Ontology Knowledge Graph:
  /// - Upserts `Skill` nodes with compact metadata (`shortDescription`, `category`,
  ///   `requiresHitl`, `securityLevel`, runtime flags, `dependencies`).
  /// - Maintains `GEHOERT_ZU_DOMAIN`, `BENOETIGT_SKILL`, and `ERFORDERT_HITL` edges.
  /// - Prunes uninstalled `Skill` nodes and their stale edges.
  Future<void> syncSkills(
    List<Skill> skills, {
    Map<String, String>? shortDescriptions,
  }) async {
    if (!_initialized || _store == null || _nodeBox == null || _edgeBox == null) {
      return;
    }

    _store!.runInTransaction(TxMode.write, () {
      final hitlNode = _upsertNodeSync(
        canonicalKey: hitlPolicyKey,
        label: 'HITL Approval Required',
        entityType: 'SecurityPolicy',
      );

      final activeSkillKeys = <String>{};
      final skillNodeBySlug = <String, OntologyNode>{};

      for (final skill in skills) {
        final normSlug = skill.slug.trim().toLowerCase();
        if (normSlug.isEmpty) continue;

        final skillKey = skillCanonicalKey(normSlug);
        activeSkillKeys.add(skillKey);

        final shortDesc = (shortDescriptions?[skill.slug] ??
                shortDescriptions?[normSlug] ??
                skill.description)
            .trim();
        final category = skill.category.trim().isEmpty
            ? 'general'
            : skill.category.trim().toLowerCase();

        final metaJson = jsonEncode({
          'slug': skill.slug,
          'shortDescription': shortDesc,
          'category': category,
          'requiresHitl': skill.requiresHitl,
          'hitlExempt': skill.hitlExempt,
          'system1Exempt': skill.system1Exempt,
          'securityLevel': skill.securityLevel,
          'hasMcp': skill.hasMcp,
          'hasPython': skill.hasPython,
          'hasNode': skill.hasNode,
          'dependencies': skill.requiredSkills,
        });

        final skillNode = _upsertNodeSync(
          canonicalKey: skillKey,
          label: skill.name.trim().isNotEmpty ? skill.name.trim() : skill.slug,
          entityType: 'Skill',
          metadataJson: metaJson,
        );
        skillNodeBySlug[normSlug] = skillNode;

        // 1. GEHOERT_ZU_DOMAIN (functional)
        final domainNode = _upsertNodeSync(
          canonicalKey: domainCanonicalKey(category),
          label: category,
          entityType: 'Domain',
        );
        _setFunctionalEdgeSync(
          subjectId: skillNode.obxId,
          predicate: predicateSkillDomain,
          objectId: domainNode.obxId,
        );

        // 2. ERFORDERT_HITL (functional)
        if (skill.requiresHitl) {
          _setFunctionalEdgeSync(
            subjectId: skillNode.obxId,
            predicate: predicateRequiresHitl,
            objectId: hitlNode.obxId,
          );
        } else {
          _removeEdgesSync(
            subjectId: skillNode.obxId,
            predicate: predicateRequiresHitl,
          );
        }
      }

      // 3. BENOETIGT_SKILL edges (after all active Skill nodes exist)
      for (final skill in skills) {
        final normSlug = skill.slug.trim().toLowerCase();
        final skillNode = skillNodeBySlug[normSlug];
        if (skillNode == null) continue;

        final targetIds = <int>{};
        for (final dep in skill.requiredSkills) {
          final depSlug = dep.trim().toLowerCase();
          if (depSlug.isEmpty || depSlug == normSlug) continue;
          final depNode = skillNodeBySlug[depSlug];
          if (depNode != null) {
            targetIds.add(depNode.obxId);
          }
        }
        _syncEdgeTargetsSync(
          subjectId: skillNode.obxId,
          predicate: predicateRequiresSkill,
          targetObjectIds: targetIds,
        );
      }

      // 4. Prune uninstalled Skill nodes and all incident edges
      for (final node in getNodesByType('Skill')) {
        if (!activeSkillKeys.contains(node.canonicalKey)) {
          _deleteNodeAndEdgesSync(node.obxId);
        }
      }
    });
  }

  /// Removes a deleted skill node and all its incident edges from the ontology.
  Future<void> removeSkillNode(String slug) async {
    if (!_initialized || _store == null || _nodeBox == null || _edgeBox == null) {
      return;
    }
    final key = skillCanonicalKey(slug);
    _store!.runInTransaction(TxMode.write, () {
      final node = _findNodeByKeySync(key);
      if (node != null) {
        _deleteNodeAndEdgesSync(node.obxId);
      }
    });
  }

  /// Synchronizes `DARF_NUTZEN` permission edges for an agent.
  Future<void> syncAgentSkillPermissions({
    required String agentId,
    required String agentName,
    required List<String> allowedSkillSlugs,
  }) async {
    if (!_initialized || _store == null || _nodeBox == null || _edgeBox == null) {
      return;
    }

    _store!.runInTransaction(TxMode.write, () {
      final agentNode = _upsertNodeSync(
        canonicalKey: agentCanonicalKey(agentId),
        label: agentName.trim().isNotEmpty ? agentName.trim() : agentId,
        entityType: 'Agent',
      );

      final targetIds = <int>{};
      for (final slug in allowedSkillSlugs) {
        final skillNode = _findNodeByKeySync(skillCanonicalKey(slug));
        if (skillNode != null) {
          targetIds.add(skillNode.obxId);
        }
      }

      _syncEdgeTargetsSync(
        subjectId: agentNode.obxId,
        predicate: predicateCanUseSkill,
        targetObjectIds: targetIds,
      );
    });
  }

  /// Synchronizes `(Agent) -[HAT_KOMPETENZ]-> (Domain)` competency edges for an agent.
  ///
  /// Combines:
  /// 1. Explicit competencies from config (`confidence = 1.0`)
  /// 2. Implicit competencies derived from [systemPrompt], [agentName], [cronMessage], [notes] (`0.65..0.78`)
  /// 3. Implicit competencies derived from `(Agent) -[DARF_NUTZEN]-> (Skill) -[GEHOERT_ZU_DOMAIN]-> (Domain)`
  ///    weighted by the agent's skill focus relative to [totalInstalledSkills].
  Future<void> syncAgentCompetencies({
    required String agentId,
    required String agentName,
    List<String> explicitCompetencies = const [],
    String systemPrompt = '',
    String cronMessage = '',
    String notes = '',
    int? totalInstalledSkills,
    String languageCode = 'de',
  }) async {
    if (!_initialized || _store == null || _nodeBox == null || _edgeBox == null) {
      return;
    }

    _store!.runInTransaction(TxMode.write, () {
      final int allSkillsCount;
      if (totalInstalledSkills != null) {
        allSkillsCount = totalInstalledSkills;
      } else {
        final sq = _nodeBox!.query(OntologyNode_.entityType.equals('Skill')).build();
        try {
          allSkillsCount = sq.count();
        } finally {
          sq.close();
        }
      }
      final nodeCache = <int, OntologyNode>{};

      final existingAgent = _findNodeByKeySync(agentCanonicalKey(agentId));
      final existingMeta = existingAgent?.metadata ?? const <String, dynamic>{};

      // Map<canonicalDomainKey, ({String label, double confidence, String source})>
      final merged = <String, ({String label, double confidence, String source})>{};
      final explicitKeys = <String>[];
      final promptKeys = <String>[];
      final skillKeys = <String>[];

      void record(
        String domainKey,
        String label,
        double confidence,
        String source,
      ) {
        final prev = merged[domainKey];
        if (prev == null || confidence > prev.confidence) {
          merged[domainKey] = (
            label: prev != null && prev.source == 'explicit' ? prev.label : label,
            confidence: confidence,
            source: source,
          );
        }
      }

      // 1. Explicit competencies (highest priority: confidence 1.0)
      for (final raw in explicitCompetencies) {
        final trimmed = raw.trim();
        if (trimmed.isEmpty) continue;
        final domainKey = AgentDomainTaxonomy.canonicalDomainKey(trimmed);
        if (domainKey == 'general') continue;
        final label = AgentDomainTaxonomy.displayLabel(
          trimmed,
          languageCode: languageCode,
        );
        if (!explicitKeys.contains(domainKey)) explicitKeys.add(domainKey);
        record(domainKey, label, 1.0, 'explicit');
      }

      // 2. Prompt / role profile inference
      final promptInferred = AgentDomainTaxonomy.inferCompetenciesFromProfile(
        name: agentName,
        systemPrompt: systemPrompt,
        cronMessage: cronMessage,
        notes: notes,
        languageCode: languageCode,
      );
      for (final item in promptInferred) {
        if (!promptKeys.contains(item.domainKey)) promptKeys.add(item.domainKey);
        record(item.domainKey, item.label, item.confidence, 'prompt');
      }

      // 3. Skill-derived competencies from DARF_NUTZEN -> GEHOERT_ZU_DOMAIN
      if (existingAgent != null) {
        final allowedSkillEdges = _getOutgoingEdgesSync(existingAgent.obxId)
            .where((e) => e.predicate == predicateCanUseSkill)
            .toList();
        _loadNodesByIdsSync(allowedSkillEdges.map((e) => e.objectId), nodeCache);

        final domainSkillCounts = <String, int>{};
        var totalCategorized = 0;

        for (final skillEdge in allowedSkillEdges) {
          final skillNode = nodeCache[skillEdge.objectId];
          if (skillNode == null || skillNode.entityType != 'Skill') continue;

          String? rawCategory;
          final domainEdges = _getOutgoingEdgesSync(skillNode.obxId)
              .where((e) => e.predicate == predicateSkillDomain)
              .toList();
          _loadNodesByIdsSync(domainEdges.map((e) => e.objectId), nodeCache);
          for (final de in domainEdges) {
            final domNode = nodeCache[de.objectId];
            if (domNode != null) {
              rawCategory = domNode.label;
              break;
            }
          }
          rawCategory ??= skillNode.metadata['category'] as String? ?? 'general';
          final canonicalDomain = AgentDomainTaxonomy.canonicalDomainKey(rawCategory);
          if (canonicalDomain == 'general') continue;
          domainSkillCounts[canonicalDomain] =
              (domainSkillCounts[canonicalDomain] ?? 0) + 1;
          totalCategorized++;
        }

        if (totalCategorized > 0) {
          final allowedCount = allowedSkillEdges.length;
          final specificity = allSkillsCount <= 1
              ? 0.5
              : (1.0 - (allowedCount / allSkillsCount).clamp(0.0, 1.0));
          for (final entry in domainSkillCounts.entries) {
            final share = entry.value / totalCategorized;
            // Base 0.50, boosted up to 0.75 when agent is focused on this domain
            final conf = (0.50 + 0.15 * share + 0.10 * specificity)
                .clamp(0.50, 0.75)
                .toDouble();
            if (!skillKeys.contains(entry.key)) skillKeys.add(entry.key);
            record(
              entry.key,
              AgentDomainTaxonomy.displayLabel(
                entry.key,
                languageCode: languageCode,
              ),
              conf,
              'skill',
            );
          }
        }
      }

      final nextMeta = Map<String, dynamic>.from(existingMeta)
        ..['agentId'] = agentId
        ..['explicitCompetencies'] = explicitKeys
        ..['promptCompetencies'] = promptKeys
        ..['skillCompetencies'] = skillKeys;

      final agentNode = _upsertNodeSync(
        canonicalKey: agentCanonicalKey(agentId),
        label: agentName.trim().isNotEmpty ? agentName.trim() : agentId,
        entityType: 'Agent',
        metadataJson: jsonEncode(nextMeta),
      );

      final targetWeights = <int, double>{};
      for (final entry in merged.entries) {
        final domKey = domainCanonicalKey(entry.key);
        final existingDom = _findNodeByKeySync(domKey);
        final domNode = _upsertNodeSync(
          canonicalKey: domKey,
          label: existingDom != null && existingDom.label.trim().isNotEmpty
              ? existingDom.label
              : entry.value.label,
          entityType: 'Domain',
        );
        targetWeights[domNode.obxId] = entry.value.confidence;
      }

      _syncWeightedEdgeTargetsSync(
        subjectId: agentNode.obxId,
        predicate: predicateHasCompetency,
        targetWeights: targetWeights,
      );
    });
  }

  /// Returns all `(Agent) -[HAT_KOMPETENZ]-> (Domain)` competencies for [agentId].
  List<AgentCompetency> getCompetenciesForAgent(String agentId) {
    if (!_initialized || _nodeBox == null || _edgeBox == null) {
      return const [];
    }
    final agentNode = _findNodeByKeySync(agentCanonicalKey(agentId));
    if (agentNode == null) return const [];

    final nodeCache = <int, OntologyNode>{agentNode.obxId: agentNode};
    return _extractAgentCompetenciesSync(agentNode, nodeCache);
  }

  /// Returns capability profiles for all `Agent` nodes currently in the ontology.
  List<AgentCapabilityProfile> getAllAgentCapabilityProfiles() {
    if (!_initialized || _nodeBox == null || _edgeBox == null) {
      return const [];
    }
    final allNodes = _nodeBox!.getAll();
    final nodeCache = <int, OntologyNode>{
      for (final n in allNodes) n.obxId: n,
    };
    final profiles = <AgentCapabilityProfile>[];

    for (final agentNode in allNodes) {
      if (agentNode.entityType != 'Agent') continue;
      final agentId = agentNode.canonicalKey.startsWith('agent:')
          ? agentNode.canonicalKey.substring(6)
          : agentNode.canonicalKey;

      final competencies = _extractAgentCompetenciesSync(agentNode, nodeCache);
      final allowedSkills = <SkillOntologySummary>[];
      final skillDomainsBySlug = <String, String>{};
      final seenSlugs = <String>{};

      final skillEdges = _getOutgoingEdgesSync(agentNode.obxId)
          .where((e) => e.predicate == predicateCanUseSkill);

      for (final edge in skillEdges) {
        final skillNode = nodeCache[edge.objectId];
        if (skillNode == null || skillNode.entityType != 'Skill') continue;
        final skillEdgesOut = _getOutgoingEdgesSync(skillNode.obxId);
        final hasHitlEdge =
            skillEdgesOut.any((e) => e.predicate == predicateRequiresHitl);
        final summary = SkillOntologySummary.fromNode(
          skillNode,
          requiresHitlOverride: hasHitlEdge ? true : null,
        );
        if (seenSlugs.add(summary.slug)) {
          allowedSkills.add(summary);
          String? domainRaw;
          for (final se in skillEdgesOut) {
            if (se.predicate == predicateSkillDomain) {
              final dom = nodeCache[se.objectId];
              if (dom != null) {
                domainRaw = dom.label;
                break;
              }
            }
          }
          skillDomainsBySlug[summary.slug] =
              AgentDomainTaxonomy.canonicalDomainKey(domainRaw ?? summary.category);
        }
      }

      profiles.add(
        AgentCapabilityProfile(
          agentId: agentId,
          agentName: agentNode.label,
          competencies: competencies,
          allowedSkills: allowedSkills,
          skillDomainsBySlug: skillDomainsBySlug,
        ),
      );
    }

    return profiles;
  }

  /// Returns all canonical domain keys currently present as `Domain` nodes.
  Set<String> getKnownDomainKeys() {
    if (!_initialized || _nodeBox == null) return const {};
    return getNodesByType('Domain')
        .map((n) => AgentDomainTaxonomy.canonicalDomainKey(n.label))
        .where((k) => k != 'general')
        .toSet();
  }

  List<AgentCompetency> _extractAgentCompetenciesSync(
    OntologyNode agentNode,
    Map<int, OntologyNode> nodeCache,
  ) {
    final meta = agentNode.metadata;
    final explicitSet = ((meta['explicitCompetencies'] as List<dynamic>?) ?? const [])
        .map((e) => e.toString())
        .toSet();
    final promptSet = ((meta['promptCompetencies'] as List<dynamic>?) ?? const [])
        .map((e) => e.toString())
        .toSet();

    final out = _getOutgoingEdgesSync(agentNode.obxId)
        .where((e) => e.predicate == predicateHasCompetency)
        .toList();
    _loadNodesByIdsSync(out.map((e) => e.objectId), nodeCache);

    final list = <AgentCompetency>[];
    final seen = <String>{};
    for (final edge in out) {
      final domNode = nodeCache[edge.objectId];
      if (domNode == null || domNode.entityType != 'Domain') continue;
      final key = AgentDomainTaxonomy.canonicalDomainKey(domNode.label);
      if (!seen.add(key)) continue;
      final isExplicit = explicitSet.contains(key) || edge.confidence >= 0.95;
      final source = isExplicit
          ? 'explicit'
          : (promptSet.contains(key) ? 'prompt' : 'skill');
      list.add(
        AgentCompetency(
          domainKey: key,
          label: domNode.label,
          confidence: edge.confidence,
          source: source,
          isExplicit: isExplicit,
        ),
      );
    }
    list.sort((a, b) => b.confidence.compareTo(a.confidence));
    return list;
  }

  /// Removes a deleted custom agent node and its `DARF_NUTZEN` edges.
  Future<void> removeAgentNode(String agentId) async {
    if (!_initialized || _store == null || _nodeBox == null || _edgeBox == null) {
      return;
    }
    final key = agentCanonicalKey(agentId);
    _store!.runInTransaction(TxMode.write, () {
      final node = _findNodeByKeySync(key);
      if (node != null) {
        _deleteNodeAndEdgesSync(node.obxId);
      }
    });
  }

  /// Removes any `Agent` nodes whose IDs are not in [activeAgentIds].
  Future<void> pruneOrphanAgentNodes(Set<String> activeAgentIds) async {
    if (!_initialized || _store == null || _nodeBox == null || _edgeBox == null) {
      return;
    }
    final validKeys = activeAgentIds.map(agentCanonicalKey).toSet();
    _store!.runInTransaction(TxMode.write, () {
      for (final node in getNodesByType('Agent')) {
        if (!validKeys.contains(node.canonicalKey)) {
          _deleteNodeAndEdgesSync(node.obxId);
        }
      }
    });
  }

  /// Returns all skills that [agentId] is authorized to use via `DARF_NUTZEN`.
  List<SkillOntologySummary> getAllowedSkillsForAgent(String agentId) {
    if (!_initialized || _nodeBox == null || _edgeBox == null) {
      return const [];
    }

    final agentNode = _findNodeByKeySync(agentCanonicalKey(agentId));
    if (agentNode == null) return const [];

    final outgoing = _getOutgoingEdgesSync(agentNode.obxId)
        .where((e) => e.predicate == predicateCanUseSkill)
        .toList();
    final nodeCache = <int, OntologyNode>{};
    _loadNodesByIdsSync(outgoing.map((e) => e.objectId), nodeCache);

    final summaries = <SkillOntologySummary>[];
    final seenSlugs = <String>{};

    for (final edge in outgoing) {
      final skillNode = nodeCache[edge.objectId];
      if (skillNode == null || skillNode.entityType != 'Skill') continue;

      final skillEdges = _getOutgoingEdgesSync(skillNode.obxId);
      final hasHitlEdge = skillEdges.any((e) => e.predicate == predicateRequiresHitl);
      final summary = SkillOntologySummary.fromNode(
        skillNode,
        requiresHitlOverride: hasHitlEdge ? true : null,
      );
      if (seenSlugs.add(summary.slug)) {
        summaries.add(summary);
      }
    }

    summaries.sort((a, b) {
      final catCmp = a.category.compareTo(b.category);
      if (catCmp != 0) return catCmp;
      return a.slug.compareTo(b.slug);
    });
    return summaries;
  }

  /// Resolves [skillQuery] (slug or display name) ONLY if [agentId] has a `DARF_NUTZEN` edge to it.
  SkillOntologySummary? resolveAuthorizedSkill(
    String agentId,
    String skillQuery,
  ) {
    final clean = skillQuery.trim().toLowerCase();
    if (clean.isEmpty) return null;
    final normalizedKeySlug = clean.startsWith('skill:')
        ? clean.substring(6)
        : clean;

    final allowed = getAllowedSkillsForAgent(agentId);
    for (final s in allowed) {
      if (s.slug.toLowerCase() == normalizedKeySlug) return s;
    }
    for (final s in allowed) {
      if (s.name.toLowerCase() == normalizedKeySlug) return s;
    }
    return null;
  }

  /// Checks whether a skill node matching [skillQuery] exists in the ontology at all.
  bool isSkillInstalledInOntology(String skillQuery) {
    if (!_initialized || _nodeBox == null) return false;
    final clean = skillQuery.trim().toLowerCase();
    if (clean.isEmpty) return false;
    final slug = clean.startsWith('skill:') ? clean.substring(6) : clean;

    if (_findNodeByKeySync(skillCanonicalKey(slug)) != null) return true;
    return getNodesByType('Skill').any(
      (n) => n.label.trim().toLowerCase() == slug,
    );
  }

  /// Returns whether the skill [slug] requires HITL via `ERFORDERT_HITL` edge or metadata.
  bool skillRequiresHitl(String slug) {
    if (!_initialized || _nodeBox == null || _edgeBox == null) return false;
    final node = _findNodeByKeySync(skillCanonicalKey(slug));
    if (node == null) return false;
    final hasEdge = _getOutgoingEdgesSync(node.obxId)
        .any((e) => e.predicate == predicateRequiresHitl);
    if (hasEdge) return true;
    return node.metadata['requiresHitl'] as bool? ?? false;
  }

  /// Resolves transitive `BENOETIGT_SKILL` dependencies for [slug] with cycle protection.
  List<String> getRequiredSkillSlugs(String slug, {int maxDepth = 3}) {
    if (!_initialized || _nodeBox == null || _edgeBox == null) {
      return const [];
    }
    final rootNode = _findNodeByKeySync(skillCanonicalKey(slug));
    if (rootNode == null) return const [];

    final nodeCache = <int, OntologyNode>{rootNode.obxId: rootNode};
    final visitedIds = <int>{rootNode.obxId};
    final result = <String>[];
    final queue = Queue<({int nodeId, int depth})>()
      ..add((nodeId: rootNode.obxId, depth: 0));

    while (queue.isNotEmpty) {
      final current = queue.removeFirst();
      if (current.depth >= maxDepth) continue;

      final outgoing = _getOutgoingEdgesSync(current.nodeId)
          .where((e) => e.predicate == predicateRequiresSkill)
          .toList();
      _loadNodesByIdsSync(outgoing.map((e) => e.objectId), nodeCache);
      for (final edge in outgoing) {
        final target = nodeCache[edge.objectId];
        if (target == null || target.entityType != 'Skill') continue;
        if (!visitedIds.add(target.obxId)) continue;
        final depSummary = SkillOntologySummary.fromNode(target);
        result.add(depSummary.slug);
        queue.add((nodeId: target.obxId, depth: current.depth + 1));
      }
    }

    return result;
  }

  // ---------------------------------------------------------------------------
  // Internal Synchronous Helpers (safe inside ObjectBox transactions)
  // ---------------------------------------------------------------------------

  void _ensureReady() {
    if (!_initialized || _store == null || _relationBox == null || _nodeBox == null || _edgeBox == null) {
      throw StateError('OntologyStoreService is not initialized.');
    }
  }

  String _resolveNodeType(String requestedType, String fallbackType) {
    final clean = requestedType.trim();
    if (clean.isEmpty || clean == 'Entity') {
      return fallbackType.trim().isEmpty ? 'Entity' : fallbackType.trim();
    }
    return clean;
  }

  void _loadNodesByIdsSync(
    Iterable<int> ids,
    Map<int, OntologyNode> cache,
  ) {
    final missing = <int>[];
    final seen = <int>{};
    for (final id in ids) {
      if (id > 0 && !cache.containsKey(id) && seen.add(id)) {
        missing.add(id);
      }
    }
    if (missing.isEmpty) return;
    final fetched = _nodeBox!.getMany(missing);
    for (final node in fetched) {
      if (node != null) {
        cache[node.obxId] = node;
      }
    }
  }

  OntologyRelationDef? _findRelationDefSync(String normPredicate) {
    final cached = _relationDefCache?[normPredicate];
    if (cached != null) return cached;
    final q = _relationBox!
        .query(OntologyRelationDef_.predicate.equals(normPredicate))
        .build();
    try {
      return q.findFirst();
    } finally {
      q.close();
    }
  }

  String _resolveOrCanonicalizeKeySync(String entityType, String label) {
    final candidateKey = canonicalizeKey(entityType, label);
    final exactKeyNode = _findNodeByKeySync(candidateKey);
    if (exactKeyNode != null) return exactKeyNode.canonicalKey;

    // Also reuse an existing node with identical case-insensitive label (indexed lookup).
    final cleanLabel = label.trim();
    if (cleanLabel.isEmpty) return candidateKey;
    final q = _nodeBox!
        .query(OntologyNode_.label.equals(cleanLabel, caseSensitive: false))
        .build();
    final List<OntologyNode> labelMatches;
    try {
      labelMatches = q.find();
    } finally {
      q.close();
    }
    for (final node in labelMatches) {
      if (node.entityType == entityType ||
          node.entityType == 'Entity' ||
          entityType == 'Entity' ||
          node.canonicalKey == primaryUserKey) {
        return node.canonicalKey;
      }
    }
    return candidateKey;
  }

  OntologyNode? _findNodeByKeySync(String canonicalKey) {
    final q = _nodeBox!
        .query(OntologyNode_.canonicalKey.equals(canonicalKey))
        .build();
    try {
      return q.findFirst();
    } finally {
      q.close();
    }
  }

  OntologyNode _upsertNodeSync({
    required String canonicalKey,
    required String label,
    required String entityType,
    String? metadataJson,
  }) {
    final existing = _findNodeByKeySync(canonicalKey);
    final now = DateTime.now();
    if (existing != null) {
      existing.label = label;
      if (existing.entityType == 'Entity' && entityType != 'Entity') {
        existing.entityType = entityType;
      }
      if (metadataJson != null) {
        existing.metadataJson = metadataJson;
      }
      existing.updatedAt = now;
      _nodeBox!.put(existing);
      return existing;
    }

    final created = OntologyNode(
      canonicalKey: canonicalKey,
      label: label,
      entityType: entityType,
      metadataJson: metadataJson ?? '{}',
      updatedAt: now,
    );
    _nodeBox!.put(created);
    return created;
  }

  void _setFunctionalEdgeSync({
    required int subjectId,
    required String predicate,
    required int objectId,
  }) {
    final q = _edgeBox!
        .query(
          OntologyEdge_.subjectId.equals(subjectId) &
              OntologyEdge_.predicate.equals(predicate),
        )
        .build();
    final List<OntologyEdge> existing;
    try {
      existing = q.find();
    } finally {
      q.close();
    }

    OntologyEdge? exact;
    final toRemove = <int>[];
    for (final edge in existing) {
      if (edge.objectId == objectId) {
        exact = edge;
      } else {
        toRemove.add(edge.obxId);
      }
    }
    if (toRemove.isNotEmpty) {
      _edgeBox!.removeMany(toRemove);
    }
    if (exact == null) {
      _edgeBox!.put(
        OntologyEdge(
          subjectId: subjectId,
          predicate: predicate,
          objectId: objectId,
          confidence: 1.0,
        ),
      );
    }
  }

  void _cleanupHeisstSelfEdgesSync() {
    if (_edgeBox == null || _nodeBox == null) return;
    final q = _edgeBox!
        .query(OntologyEdge_.predicate.equals(predicateHeisst))
        .build();
    final List<OntologyEdge> heisstEdges;
    try {
      heisstEdges = q.find();
    } finally {
      q.close();
    }
    if (heisstEdges.isEmpty) return;

    final nodeCache = <int, OntologyNode>{};
    _loadNodesByIdsSync(
      heisstEdges.expand((e) => [e.subjectId, e.objectId]),
      nodeCache,
    );

    final toRemoveIds = <int>[];
    for (final edge in heisstEdges) {
      if (edge.subjectId == edge.objectId) {
        toRemoveIds.add(edge.obxId);
        continue;
      }
      final subj = nodeCache[edge.subjectId];
      final obj = nodeCache[edge.objectId];
      if (subj != null &&
          obj != null &&
          subj.label.trim().toLowerCase() == obj.label.trim().toLowerCase()) {
        toRemoveIds.add(edge.obxId);
      }
    }

    if (toRemoveIds.isNotEmpty) {
      _edgeBox!.removeMany(toRemoveIds);
      _log.info(
        'Cleaned up ${toRemoveIds.length} redundant $predicateHeisst self-edge(s).',
      );
    }
  }

  int _removeEdgesSync({
    required int subjectId,
    required String predicate,
  }) {
    final q = _edgeBox!
        .query(
          OntologyEdge_.subjectId.equals(subjectId) &
              OntologyEdge_.predicate.equals(predicate),
        )
        .build();
    try {
      final edges = q.find();
      if (edges.isNotEmpty) {
        _edgeBox!.removeMany(edges.map((e) => e.obxId).toList());
      }
      return edges.length;
    } finally {
      q.close();
    }
  }

  void _syncEdgeTargetsSync({
    required int subjectId,
    required String predicate,
    required Set<int> targetObjectIds,
  }) {
    final q = _edgeBox!
        .query(
          OntologyEdge_.subjectId.equals(subjectId) &
              OntologyEdge_.predicate.equals(predicate),
        )
        .build();
    final List<OntologyEdge> existing;
    try {
      existing = q.find();
    } finally {
      q.close();
    }

    final existingTargetIds = <int>{};
    final toRemove = <int>[];
    for (final edge in existing) {
      if (targetObjectIds.contains(edge.objectId) &&
          existingTargetIds.add(edge.objectId)) {
        continue;
      }
      toRemove.add(edge.obxId);
    }
    if (toRemove.isNotEmpty) {
      _edgeBox!.removeMany(toRemove);
    }

    final now = DateTime.now();
    for (final targetId in targetObjectIds) {
      if (!existingTargetIds.contains(targetId)) {
        _edgeBox!.put(
          OntologyEdge(
            subjectId: subjectId,
            predicate: predicate,
            objectId: targetId,
            confidence: 1.0,
            createdAt: now,
          ),
        );
      }
    }
  }

  void _syncWeightedEdgeTargetsSync({
    required int subjectId,
    required String predicate,
    required Map<int, double> targetWeights,
  }) {
    final q = _edgeBox!
        .query(
          OntologyEdge_.subjectId.equals(subjectId) &
              OntologyEdge_.predicate.equals(predicate),
        )
        .build();
    final List<OntologyEdge> existing;
    try {
      existing = q.find();
    } finally {
      q.close();
    }

    final existingByTarget = <int, OntologyEdge>{};
    final toRemove = <int>[];
    for (final edge in existing) {
      if (targetWeights.containsKey(edge.objectId) &&
          !existingByTarget.containsKey(edge.objectId)) {
        existingByTarget[edge.objectId] = edge;
      } else {
        toRemove.add(edge.obxId);
      }
    }
    if (toRemove.isNotEmpty) {
      _edgeBox!.removeMany(toRemove);
    }

    final now = DateTime.now();
    for (final entry in targetWeights.entries) {
      final targetId = entry.key;
      final weight = entry.value.clamp(0.0, 1.0).toDouble();
      final existingEdge = existingByTarget[targetId];
      if (existingEdge == null) {
        _edgeBox!.put(
          OntologyEdge(
            subjectId: subjectId,
            predicate: predicate,
            objectId: targetId,
            confidence: weight,
            createdAt: now,
          ),
        );
      } else if ((existingEdge.confidence - weight).abs() > 0.001) {
        existingEdge.confidence = weight;
        existingEdge.createdAt = now;
        _edgeBox!.put(existingEdge);
      }
    }
  }

  void _deleteNodeAndEdgesSync(int nodeId) {
    final outQ = _edgeBox!.query(OntologyEdge_.subjectId.equals(nodeId)).build();
    final inQ = _edgeBox!.query(OntologyEdge_.objectId.equals(nodeId)).build();
    try {
      final edgeIds = <int>{
        ...outQ.find().map((e) => e.obxId),
        ...inQ.find().map((e) => e.obxId),
      };
      if (edgeIds.isNotEmpty) {
        _edgeBox!.removeMany(edgeIds.toList());
      }
    } finally {
      outQ.close();
      inQ.close();
    }
    _nodeBox!.remove(nodeId);
  }

  List<OntologyNode> _resolveNodesSync(String query) {
    final clean = query.trim();
    if (clean.isEmpty) return const [];

    // 1. Exact canonicalKey match
    final byKey = _findNodeByKeySync(clean);
    if (byKey != null) return [byKey];

    final slug = _slugify(clean);

    // 2. Exact case-insensitive label match (indexed)
    final exactQ = _nodeBox!
        .query(OntologyNode_.label.equals(clean, caseSensitive: false))
        .build();
    final List<OntologyNode> exactLabels;
    try {
      exactLabels = exactQ.find();
    } finally {
      exactQ.close();
    }
    if (exactLabels.isNotEmpty) return exactLabels;

    // 3. Slug suffix match on canonicalKey (e.g. "zuerich" matches "place:zuerich")
    if (slug.isNotEmpty) {
      final slugQ = _nodeBox!
          .query(OntologyNode_.canonicalKey.endsWith(':$slug'))
          .build();
      final List<OntologyNode> slugCandidates;
      try {
        slugCandidates = slugQ.find();
      } finally {
        slugQ.close();
      }
      final slugMatches = slugCandidates.where((n) {
        final parts = n.canonicalKey.split(':');
        return parts.length == 2 && parts[1] == slug;
      }).toList();
      if (slugMatches.isNotEmpty) return slugMatches;
    }

    // 4. Fallback substring match on label (bounded)
    final subQ = _nodeBox!
        .query(OntologyNode_.label.contains(clean, caseSensitive: false))
        .build()
      ..limit = 3;
    try {
      return subQ.find();
    } finally {
      subQ.close();
    }
  }

  List<OntologyEdge> _getOutgoingEdgesSync(
    int subjectId, {
    double minConfidence = 0.0,
  }) {
    final q = _edgeBox!
        .query(OntologyEdge_.subjectId.equals(subjectId))
        .build();
    try {
      return q.find().where((e) => e.confidence >= minConfidence).toList();
    } finally {
      q.close();
    }
  }

  List<OntologyEdge> _getIncomingEdgesSync(
    int objectId, {
    double minConfidence = 0.0,
  }) {
    final q = _edgeBox!
        .query(OntologyEdge_.objectId.equals(objectId))
        .build();
    try {
      return q.find().where((e) => e.confidence >= minConfidence).toList();
    } finally {
      q.close();
    }
  }
}

class _TraversalItem {
  const _TraversalItem({
    required this.rootNode,
    required this.currentNode,
    required this.depth,
    required this.pathChain,
    required this.predicatesChain,
    required this.minConfidence,
  });

  final OntologyNode rootNode;
  final OntologyNode currentNode;
  final int depth;
  final List<String> pathChain;
  final List<String> predicatesChain;
  final double minConfidence;
}
