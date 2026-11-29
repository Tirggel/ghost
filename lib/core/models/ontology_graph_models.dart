import 'ontology_ui_models.dart';

/// Pure-Dart representation of a node in the Ontology Graph visualizer.
class OntologyGraphNode {
  const OntologyGraphNode({
    required this.canonicalKey,
    required this.label,
    required this.entityType,
    this.nodeId,
    this.edgeCount = 0,
    this.visibleDegree = 0,
    this.isGovernance = false,
    this.isPrimaryUser = false,
    this.isQueryRoot = false,
    this.updatedAt,
  });

  final String canonicalKey;
  final String label;
  final String entityType;
  final int? nodeId;
  final int edgeCount;
  final int visibleDegree;
  final bool isGovernance;
  final bool isPrimaryUser;
  final bool isQueryRoot;
  final DateTime? updatedAt;

  OntologyNodeDto toNodeDto() {
    return OntologyNodeDto(
      nodeId: nodeId,
      canonicalKey: canonicalKey,
      label: label,
      entityType: entityType,
      edgeCount: edgeCount > 0 ? edgeCount : visibleDegree,
      isGovernance: isGovernance,
      updatedAt: updatedAt,
    );
  }
}

/// Pure-Dart representation of a directed edge in the Ontology Graph visualizer.
class OntologyGraphEdge {
  const OntologyGraphEdge({
    required this.id,
    required this.sourceKey,
    required this.targetKey,
    required this.predicate,
    required this.triple,
    this.confidence = 1.0,
    this.isGovernance = false,
    this.isTransitiveRelation = false,
    this.isInferredShortcut = false,
    this.isQueryDirect = false,
    this.isQueryInferred = false,
    this.hopDepth = 1,
    this.curveIndex = 0,
    this.isSelfLoop = false,
  });

  final String id;
  final String sourceKey;
  final String targetKey;
  final String predicate;
  final OntologyTripleDto triple;
  final double confidence;
  final bool isGovernance;
  final bool isTransitiveRelation;
  final bool isInferredShortcut;
  final bool isQueryDirect;
  final bool isQueryInferred;
  final int hopDepth;

  /// Symmetric curve offset index for parallel or bidirectional edges (`0` = straight).
  final int curveIndex;
  final bool isSelfLoop;
}

/// Complete graph projection produced by [OntologyGraphBuilder].
class OntologyGraphData {
  const OntologyGraphData({
    this.nodes = const [],
    this.edges = const [],
    this.nodesByKey = const {},
    this.totalNodeCount = 0,
    this.truncatedNodeCount = 0,
    this.hasQueryOverlay = false,
  });

  final List<OntologyGraphNode> nodes;
  final List<OntologyGraphEdge> edges;
  final Map<String, OntologyGraphNode> nodesByKey;
  final int totalNodeCount;
  final int truncatedNodeCount;
  final bool hasQueryOverlay;

  bool get isEmpty => nodes.isEmpty;
  bool get isTruncated => truncatedNodeCount > 0;

  List<OntologyGraphEdge> outgoingEdgesFor(String canonicalKey) =>
      edges.where((e) => e.sourceKey == canonicalKey).toList(growable: false);

  List<OntologyGraphEdge> incomingEdgesFor(String canonicalKey) =>
      edges.where((e) => e.targetKey == canonicalKey).toList(growable: false);

  Set<String> neighborsFor(String canonicalKey) {
    final neighbors = <String>{};
    for (final edge in edges) {
      if (edge.sourceKey == canonicalKey) {
        neighbors.add(edge.targetKey);
      }
      if (edge.targetKey == canonicalKey) {
        neighbors.add(edge.sourceKey);
      }
    }
    return neighbors;
  }
}

/// Builds a clean, self-contained [OntologyGraphData] projection from
/// `memory.ontology.list` and an optional `memory.ontology.query` result.
///
/// Ensures every edge endpoint has a valid node even when search filtering
/// causes `listData.nodes` to omit 1-hop neighbor endpoints returned in `facts`.
class OntologyGraphBuilder {
  const OntologyGraphBuilder._();

  static const int defaultMaxNodes = 150;
  static const String primaryUserKey = 'user:primary';

  static const Set<String> _governanceTypes = {
    'Agent',
    'Skill',
    'Domain',
    'SecurityPolicy',
  };

  static String resolveEndpointKey(String key, String label, String type) {
    final trimmedKey = key.trim();
    if (trimmedKey.isNotEmpty) return trimmedKey;
    final normType = type.trim().isEmpty ? 'entity' : type.trim().toLowerCase();
    final normLabel = label.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '_');
    return '$normType:${normLabel.isEmpty ? 'unknown' : normLabel}';
  }

  static OntologyGraphData build({
    required OntologyListResponseDto listData,
    OntologyQueryResponseDto? queryResult,
    int maxNodes = defaultMaxNodes,
  }) {
    final transitivePredicates = <String>{
      for (final rel in listData.relations)
        if (rel.isTransitive) rel.predicate.trim(),
    };

    final rawNodes = <String, _MutableNode>{};

    for (final node in listData.nodes) {
      final key = resolveEndpointKey(
        node.canonicalKey,
        node.label,
        node.entityType,
      );
      rawNodes[key] = _MutableNode(
        canonicalKey: key,
        label: node.label.trim().isEmpty ? key : node.label.trim(),
        entityType: node.entityType.trim().isEmpty ? 'Entity' : node.entityType.trim(),
        nodeId: node.nodeId,
        edgeCount: node.edgeCount,
        isGovernance: node.isGovernance || _governanceTypes.contains(node.entityType),
        updatedAt: node.updatedAt,
      );
    }

    // Union endpoints from visible facts so 1-hop neighbors during search always render.
    final resolvedFacts = <_ResolvedFact>[];
    for (var i = 0; i < listData.facts.length; i++) {
      final fact = listData.facts[i];
      final subjKey = resolveEndpointKey(
        fact.subjectKey,
        fact.subject,
        fact.subjectType,
      );
      final objKey = resolveEndpointKey(
        fact.objectKey,
        fact.object,
        fact.objectType,
      );

      final subjNode = rawNodes.putIfAbsent(
        subjKey,
        () => _MutableNode(
          canonicalKey: subjKey,
          label: fact.subject.trim().isEmpty ? subjKey : fact.subject.trim(),
          entityType:
              fact.subjectType.trim().isEmpty ? 'Entity' : fact.subjectType.trim(),
          isGovernance:
              fact.isGovernance || _governanceTypes.contains(fact.subjectType),
        ),
      );
      final objNode = rawNodes.putIfAbsent(
        objKey,
        () => _MutableNode(
          canonicalKey: objKey,
          label: fact.object.trim().isEmpty ? objKey : fact.object.trim(),
          entityType:
              fact.objectType.trim().isEmpty ? 'Entity' : fact.objectType.trim(),
          isGovernance:
              fact.isGovernance || _governanceTypes.contains(fact.objectType),
        ),
      );

      subjNode.visibleDegree++;
      if (objKey != subjKey) {
        objNode.visibleDegree++;
      }

      resolvedFacts.add(
        _ResolvedFact(
          index: i,
          fact: fact,
          sourceKey: subjKey,
          targetKey: objKey,
        ),
      );
    }

    if (rawNodes.isEmpty) {
      return const OntologyGraphData();
    }

    // Extract optional query-inspector highlight metadata.
    final queryRootKeys = <String>{};
    final queryDirectEdgeIds = <int>{};
    final queryDirectSignatures = <String>{};
    final queryInferredMap = <String, OntologyTripleDto>{};

    final hasQueryOverlay = queryResult != null && !queryResult.isEmpty;
    if (hasQueryOverlay) {
      for (final root in queryResult.rootNodes) {
        final key = resolveEndpointKey(
          root.canonicalKey,
          root.label,
          root.entityType,
        );
        queryRootKeys.add(key);
      }
      for (final direct in queryResult.directFacts) {
        if (direct.edgeId != null) {
          queryDirectEdgeIds.add(direct.edgeId!);
        }
        final sKey = resolveEndpointKey(
          direct.subjectKey,
          direct.subject,
          direct.subjectType,
        );
        final oKey = resolveEndpointKey(
          direct.objectKey,
          direct.object,
          direct.objectType,
        );
        queryDirectSignatures.add('$sKey|${direct.predicate}|$oKey');
      }
      for (final inferred in queryResult.inferredFacts) {
        final sKey = resolveEndpointKey(
          inferred.subjectKey,
          inferred.subject,
          inferred.subjectType,
        );
        final oKey = resolveEndpointKey(
          inferred.objectKey,
          inferred.object,
          inferred.objectType,
        );
        queryInferredMap['$sKey|${inferred.predicate}|$oKey'] = inferred;
      }
    }

    // Prioritized deterministic truncation if graph exceeds maxNodes.
    final totalNodeCount = rawNodes.length;
    final allMutable = rawNodes.values.toList()
      ..sort((a, b) {
        final aPrimary = a.canonicalKey == primaryUserKey ? 1 : 0;
        final bPrimary = b.canonicalKey == primaryUserKey ? 1 : 0;
        if (aPrimary != bPrimary) return bPrimary.compareTo(aPrimary);

        final aRoot = queryRootKeys.contains(a.canonicalKey) ? 1 : 0;
        final bRoot = queryRootKeys.contains(b.canonicalKey) ? 1 : 0;
        if (aRoot != bRoot) return bRoot.compareTo(aRoot);

        final degCmp = b.visibleDegree.compareTo(a.visibleDegree);
        if (degCmp != 0) return degCmp;

        final edgeCmp = b.edgeCount.compareTo(a.edgeCount);
        if (edgeCmp != 0) return edgeCmp;

        return a.canonicalKey.compareTo(b.canonicalKey);
      });

    final safeMax = maxNodes < 1 ? 1 : maxNodes;
    final keptMutable = allMutable.length > safeMax
        ? allMutable.sublist(0, safeMax)
        : allMutable;
    final keptKeys = {for (final n in keptMutable) n.canonicalKey};

    final nodes = <OntologyGraphNode>[];
    final nodesByKey = <String, OntologyGraphNode>{};
    for (final m in keptMutable) {
      final node = OntologyGraphNode(
        canonicalKey: m.canonicalKey,
        label: m.label,
        entityType: m.entityType,
        nodeId: m.nodeId,
        edgeCount: m.edgeCount > 0 ? m.edgeCount : m.visibleDegree,
        visibleDegree: m.visibleDegree,
        isGovernance: m.isGovernance,
        isPrimaryUser: m.canonicalKey == primaryUserKey,
        isQueryRoot: queryRootKeys.contains(m.canonicalKey),
        updatedAt: m.updatedAt,
      );
      nodes.add(node);
      nodesByKey[node.canonicalKey] = node;
    }

    // Filter edges to kept nodes and detect existing signatures for query overlay.
    final existingSignatures = <String>{};
    final pendingEdges = <_PendingEdge>[];

    for (final rf in resolvedFacts) {
      if (!keptKeys.contains(rf.sourceKey) || !keptKeys.contains(rf.targetKey)) {
        continue;
      }
      final sig = '${rf.sourceKey}|${rf.fact.predicate}|${rf.targetKey}';
      existingSignatures.add(sig);

      final isDirect = (rf.fact.edgeId != null &&
              queryDirectEdgeIds.contains(rf.fact.edgeId)) ||
          queryDirectSignatures.contains(sig);
      final inferredMatch = queryInferredMap[sig];

      pendingEdges.add(
        _PendingEdge(
          id: rf.fact.edgeId != null
              ? 'edge_${rf.fact.edgeId}'
              : 'fact_${rf.index}_$sig',
          sourceKey: rf.sourceKey,
          targetKey: rf.targetKey,
          predicate: rf.fact.predicate,
          triple: rf.fact,
          confidence: rf.fact.confidence,
          isGovernance: rf.fact.isGovernance,
          isTransitiveRelation: transitivePredicates.contains(rf.fact.predicate),
          isInferredShortcut: false,
          isQueryDirect: isDirect,
          isQueryInferred: inferredMatch != null,
          hopDepth: inferredMatch?.hopDepth ?? rf.fact.hopDepth,
        ),
      );
    }

    // Add synthetic transitive shortcut edges from queryResult.inferredFacts when
    // both endpoints are visible in the current graph and no direct edge matches.
    if (hasQueryOverlay) {
      var shortcutIdx = 0;
      for (final entry in queryInferredMap.entries) {
        if (existingSignatures.contains(entry.key)) continue;
        final inferred = entry.value;
        final sKey = resolveEndpointKey(
          inferred.subjectKey,
          inferred.subject,
          inferred.subjectType,
        );
        final oKey = resolveEndpointKey(
          inferred.objectKey,
          inferred.object,
          inferred.objectType,
        );
        if (!keptKeys.contains(sKey) || !keptKeys.contains(oKey)) continue;

        pendingEdges.add(
          _PendingEdge(
            id: 'inferred_${shortcutIdx++}_${entry.key}',
            sourceKey: sKey,
            targetKey: oKey,
            predicate: inferred.predicate,
            triple: inferred,
            confidence: inferred.confidence,
            isGovernance: inferred.isGovernance,
            isTransitiveRelation: true,
            isInferredShortcut: true,
            isQueryDirect: false,
            isQueryInferred: true,
            hopDepth: inferred.hopDepth,
          ),
        );
      }
    }

    // Assign symmetric curve indices per unordered node pair for parallel/bidirectional edges.
    final pairBuckets = <String, List<int>>{};
    for (var i = 0; i < pendingEdges.length; i++) {
      final edge = pendingEdges[i];
      if (edge.sourceKey == edge.targetKey) continue;
      final pairKey = edge.sourceKey.compareTo(edge.targetKey) <= 0
          ? '${edge.sourceKey}\u0000${edge.targetKey}'
          : '${edge.targetKey}\u0000${edge.sourceKey}';
      pairBuckets.putIfAbsent(pairKey, () => []).add(i);
    }

    final curveIndices = List<int>.filled(pendingEdges.length, 0);
    for (final bucket in pairBuckets.values) {
      if (bucket.length <= 1) continue;
      final offsets = _symmetricOffsets(bucket.length);
      for (var k = 0; k < bucket.length; k++) {
        final idx = bucket[k];
        final edge = pendingEdges[idx];
        // Flip sign if edge runs opposite to canonical pair ordering so
        // A->B and B->A separate on opposite sides of the centerline.
        final canonicalForward = edge.sourceKey.compareTo(edge.targetKey) <= 0;
        curveIndices[idx] = canonicalForward ? offsets[k] : -offsets[k];
      }
    }

    final edges = <OntologyGraphEdge>[
      for (var i = 0; i < pendingEdges.length; i++)
        OntologyGraphEdge(
          id: pendingEdges[i].id,
          sourceKey: pendingEdges[i].sourceKey,
          targetKey: pendingEdges[i].targetKey,
          predicate: pendingEdges[i].predicate,
          triple: pendingEdges[i].triple,
          confidence: pendingEdges[i].confidence,
          isGovernance: pendingEdges[i].isGovernance,
          isTransitiveRelation: pendingEdges[i].isTransitiveRelation,
          isInferredShortcut: pendingEdges[i].isInferredShortcut,
          isQueryDirect: pendingEdges[i].isQueryDirect,
          isQueryInferred: pendingEdges[i].isQueryInferred,
          hopDepth: pendingEdges[i].hopDepth,
          curveIndex: curveIndices[i],
          isSelfLoop: pendingEdges[i].sourceKey == pendingEdges[i].targetKey,
        ),
    ];

    return OntologyGraphData(
      nodes: nodes,
      edges: edges,
      nodesByKey: nodesByKey,
      totalNodeCount: totalNodeCount,
      truncatedNodeCount: totalNodeCount - nodes.length,
      hasQueryOverlay: hasQueryOverlay,
    );
  }

  static List<int> _symmetricOffsets(int count) {
    if (count == 2) return const [1, -1];
    final result = <int>[];
    if (count.isOdd) {
      result.add(0);
    }
    var step = 1;
    while (result.length < count) {
      result.add(step);
      if (result.length < count) {
        result.add(-step);
      }
      step++;
    }
    return result;
  }
}

class _MutableNode {
  _MutableNode({
    required this.canonicalKey,
    required this.label,
    required this.entityType,
    this.nodeId,
    this.edgeCount = 0,
    this.isGovernance = false,
    this.updatedAt,
  });

  final String canonicalKey;
  final String label;
  final String entityType;
  final int? nodeId;
  final int edgeCount;
  final bool isGovernance;
  final DateTime? updatedAt;
  int visibleDegree = 0;
}

class _ResolvedFact {
  const _ResolvedFact({
    required this.index,
    required this.fact,
    required this.sourceKey,
    required this.targetKey,
  });

  final int index;
  final OntologyTripleDto fact;
  final String sourceKey;
  final String targetKey;
}

class _PendingEdge {
  const _PendingEdge({
    required this.id,
    required this.sourceKey,
    required this.targetKey,
    required this.predicate,
    required this.triple,
    required this.confidence,
    required this.isGovernance,
    required this.isTransitiveRelation,
    required this.isInferredShortcut,
    required this.isQueryDirect,
    required this.isQueryInferred,
    required this.hopDepth,
  });

  final String id;
  final String sourceKey;
  final String targetKey;
  final String predicate;
  final OntologyTripleDto triple;
  final double confidence;
  final bool isGovernance;
  final bool isTransitiveRelation;
  final bool isInferredShortcut;
  final bool isQueryDirect;
  final bool isQueryInferred;
  final int hopDepth;
}
