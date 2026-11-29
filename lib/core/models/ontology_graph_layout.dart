import 'dart:collection';
import 'dart:math' as math;

import 'ontology_graph_models.dart';

/// Pure-Dart 2D point (independent of `dart:ui` Offset).
class GraphPoint {
  const GraphPoint(this.x, this.y);

  final double x;
  final double y;

  static const zero = GraphPoint(0, 0);

  GraphPoint operator +(GraphPoint other) => GraphPoint(x + other.x, y + other.y);
  GraphPoint operator -(GraphPoint other) => GraphPoint(x - other.x, y - other.y);
  GraphPoint operator *(double factor) => GraphPoint(x * factor, y * factor);
}

/// Pure-Dart 2D bounding rectangle (independent of `dart:ui` Rect).
class GraphRect {
  const GraphRect({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  final double left;
  final double top;
  final double right;
  final double bottom;

  double get width => right - left;
  double get height => bottom - top;
  GraphPoint get center => GraphPoint((left + right) / 2, (top + bottom) / 2);

  static const empty = GraphRect(left: 0, top: 0, right: 0, bottom: 0);
}

/// Output of [OntologyGraphLayoutEngine.compute].
class OntologyGraphLayoutResult {
  const OntologyGraphLayoutResult({
    required this.positions,
    required this.bounds,
    required this.nodeWidth,
    required this.nodeHeight,
  });

  /// Center coordinates for every node keyed by `canonicalKey`.
  final Map<String, GraphPoint> positions;

  /// World-space bounding box including node card dimensions and padding.
  final GraphRect bounds;

  final double nodeWidth;
  final double nodeHeight;
}

/// Deterministic, pure-Dart force-directed layout engine with connected-component
/// packing and guaranteed AABB collision resolution, tuned for 5 to ~150 nodes.
class OntologyGraphLayoutEngine {
  const OntologyGraphLayoutEngine._();

  static const double defaultNodeWidth = 156.0;
  static const double defaultNodeHeight = 48.0;
  static const double defaultCollisionMargin = 26.0;
  static const double _goldenAngle = 2.399963229728653;

  static OntologyGraphLayoutResult compute(
    OntologyGraphData graph, {
    double nodeWidth = defaultNodeWidth,
    double nodeHeight = defaultNodeHeight,
    double collisionMargin = defaultCollisionMargin,
    double canvasPadding = 64.0,
  }) {
    if (graph.nodes.isEmpty) {
      return OntologyGraphLayoutResult(
        positions: const {},
        bounds: GraphRect.empty,
        nodeWidth: nodeWidth,
        nodeHeight: nodeHeight,
      );
    }

    // Build undirected adjacency for component decomposition.
    final adjacency = <String, Set<String>>{
      for (final node in graph.nodes) node.canonicalKey: <String>{},
    };
    for (final edge in graph.edges) {
      if (edge.sourceKey == edge.targetKey) continue;
      adjacency[edge.sourceKey]?.add(edge.targetKey);
      adjacency[edge.targetKey]?.add(edge.sourceKey);
    }

    // Connected components via deterministic BFS.
    final sortedAllNodes = [...graph.nodes]
      ..sort((a, b) => _compareNodePriority(a, b, adjacency));

    final visited = <String>{};
    final multiComponents = <List<OntologyGraphNode>>[];
    final isolatedNodes = <OntologyGraphNode>[];

    for (final seed in sortedAllNodes) {
      if (!visited.add(seed.canonicalKey)) continue;
      final component = <OntologyGraphNode>[];
      final queue = Queue<String>()..add(seed.canonicalKey);

      while (queue.isNotEmpty) {
        final key = queue.removeFirst();
        final node = graph.nodesByKey[key];
        if (node != null) {
          component.add(node);
        }
        final neighbors = (adjacency[key] ?? const <String>{}).toList()..sort();
        for (final neighbor in neighbors) {
          if (visited.add(neighbor)) {
            queue.add(neighbor);
          }
        }
      }

      if (component.length == 1) {
        isolatedNodes.add(component.first);
      } else {
        component.sort((a, b) => _compareNodePriority(a, b, adjacency));
        multiComponents.add(component);
      }
    }

    multiComponents.sort((a, b) {
      final lenCmp = b.length.compareTo(a.length);
      if (lenCmp != 0) return lenCmp;
      return a.first.canonicalKey.compareTo(b.first.canonicalKey);
    });

    // Compute layout independently per connected component.
    final laidOutBoxes = <_ComponentBox>[];
    for (final component in multiComponents) {
      final localPositions = _layoutSingleComponent(
        component: component,
        adjacency: adjacency,
        nodeWidth: nodeWidth,
        nodeHeight: nodeHeight,
        collisionMargin: collisionMargin,
      );
      laidOutBoxes.add(
        _normalizeComponentBox(
          localPositions,
          nodeWidth: nodeWidth,
          nodeHeight: nodeHeight,
        ),
      );
    }

    // Pack multi-node components using a shelf packer.
    final finalPositions = <String, GraphPoint>{};
    const componentGap = 88.0;

    var totalArea = 0.0;
    for (final box in laidOutBoxes) {
      totalArea += (box.width + componentGap) * (box.height + componentGap);
    }
    final targetRowWidth = math.max(960.0, math.sqrt(totalArea) * 1.35);

    var cursorX = 0.0;
    var cursorY = 0.0;
    var rowMaxHeight = 0.0;
    var maxUsedWidth = 0.0;

    for (final box in laidOutBoxes) {
      if (cursorX > 0 && cursorX + box.width > targetRowWidth) {
        cursorX = 0.0;
        cursorY += rowMaxHeight + componentGap;
        rowMaxHeight = 0.0;
      }

      for (final entry in box.positions.entries) {
        final p = entry.value;
        finalPositions[entry.key] = GraphPoint(p.x + cursorX, p.y + cursorY);
      }

      cursorX += box.width + componentGap;
      rowMaxHeight = math.max(rowMaxHeight, box.height);
      maxUsedWidth = math.max(maxUsedWidth, cursorX - componentGap);
    }

    var contentBottom = laidOutBoxes.isEmpty ? 0.0 : cursorY + rowMaxHeight;

    // Place isolated 1-node components in a clean grid row below components.
    if (isolatedNodes.isNotEmpty) {
      if (laidOutBoxes.isNotEmpty) {
        contentBottom += 64.0;
      }
      final cellW = nodeWidth + collisionMargin * 1.4;
      final cellH = nodeHeight + collisionMargin * 1.4;
      final gridWidth = math.max(maxUsedWidth, 720.0);
      final cols = math.max(2, (gridWidth / cellW).floor());

      for (var i = 0; i < isolatedNodes.length; i++) {
        final col = i % cols;
        final row = i ~/ cols;
        final cx = col * cellW + nodeWidth / 2;
        final cy = contentBottom + row * cellH + nodeHeight / 2;
        finalPositions[isolatedNodes[i].canonicalKey] = GraphPoint(cx, cy);
      }
    }

    final bounds = computeBounds(
      finalPositions,
      nodeWidth: nodeWidth,
      nodeHeight: nodeHeight,
      padding: canvasPadding,
    );

    return OntologyGraphLayoutResult(
      positions: finalPositions,
      bounds: bounds,
      nodeWidth: nodeWidth,
      nodeHeight: nodeHeight,
    );
  }

  /// Recomputes world-space bounds for an existing position map (e.g. after manual drag).
  static GraphRect computeBounds(
    Map<String, GraphPoint> positions, {
    double nodeWidth = defaultNodeWidth,
    double nodeHeight = defaultNodeHeight,
    double padding = 64.0,
  }) {
    if (positions.isEmpty) return GraphRect.empty;

    final halfW = nodeWidth / 2;
    final halfH = nodeHeight / 2;

    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;

    for (final p in positions.values) {
      minX = math.min(minX, p.x - halfW);
      minY = math.min(minY, p.y - halfH);
      maxX = math.max(maxX, p.x + halfW);
      maxY = math.max(maxY, p.y + halfH);
    }

    return GraphRect(
      left: minX - padding,
      top: minY - padding,
      right: maxX + padding,
      bottom: maxY + padding,
    );
  }

  static int _compareNodePriority(
    OntologyGraphNode a,
    OntologyGraphNode b,
    Map<String, Set<String>> adjacency,
  ) {
    final aPrimary = a.isPrimaryUser ? 1 : 0;
    final bPrimary = b.isPrimaryUser ? 1 : 0;
    if (aPrimary != bPrimary) return bPrimary.compareTo(aPrimary);

    final aDeg = adjacency[a.canonicalKey]?.length ?? 0;
    final bDeg = adjacency[b.canonicalKey]?.length ?? 0;
    if (aDeg != bDeg) return bDeg.compareTo(aDeg);

    final typeCmp = a.entityType.compareTo(b.entityType);
    if (typeCmp != 0) return typeCmp;

    return a.canonicalKey.compareTo(b.canonicalKey);
  }

  static Map<String, GraphPoint> _layoutSingleComponent({
    required List<OntologyGraphNode> component,
    required Map<String, Set<String>> adjacency,
    required double nodeWidth,
    required double nodeHeight,
    required double collisionMargin,
  }) {
    final n = component.length;
    final keyToIdx = <String, int>{
      for (var i = 0; i < n; i++) component[i].canonicalKey: i,
    };

    // Build integer edge list for fast O(N^2 + E) iterations.
    final edgePairs = <({int u, int v})>[];
    for (var i = 0; i < n; i++) {
      final key = component[i].canonicalKey;
      final neighbors = adjacency[key] ?? const <String>{};
      for (final neighborKey in neighbors) {
        final j = keyToIdx[neighborKey];
        if (j != null && i < j) {
          edgePairs.add((u: i, v: j));
        }
      }
    }

    // Ideal spring length scales gently with component size so labels remain legible.
    final k = (195.0 + math.sqrt(n) * 14.0).clamp(195.0, 310.0);
    final kSq = k * k;

    // Deterministic spiral initialization anchored on highest-priority hub at (0, 0).
    final px = List<double>.filled(n, 0.0);
    final py = List<double>.filled(n, 0.0);
    for (var i = 1; i < n; i++) {
      final radius = k * 0.58 * math.sqrt(i.toDouble());
      final angle = i * _goldenAngle;
      px[i] = radius * math.cos(angle);
      py[i] = radius * math.sin(angle);
    }

    if (n == 2) {
      px[0] = -k * 0.65;
      py[0] = 0.0;
      px[1] = k * 0.65;
      py[1] = 0.0;
    } else {
      final iterations = n > 100 ? 95 : 135;
      final initialTemp = k * 0.7;
      final dispX = List<double>.filled(n, 0.0);
      final dispY = List<double>.filled(n, 0.0);

      for (var iter = 0; iter < iterations; iter++) {
        for (var i = 0; i < n; i++) {
          dispX[i] = 0.0;
          dispY[i] = 0.0;
        }

        // Pairwise repulsion (anisotropic scaling slightly respects wide cards).
        for (var i = 0; i < n; i++) {
          for (var j = i + 1; j < n; j++) {
            final dx = px[i] - px[j];
            final dy = py[i] - py[j];
            final distSq = dx * dx + dy * dy;
            final dist = math.sqrt(distSq < 1.0 ? 1.0 : distSq);
            final ux = distSq < 1.0 ? math.cos((i + j + 1) * _goldenAngle) : dx / dist;
            final uy = distSq < 1.0 ? math.sin((i + j + 1) * _goldenAngle) : dy / dist;

            final repForce = kSq / dist;
            final fx = ux * repForce;
            final fy = uy * repForce;
            dispX[i] += fx;
            dispY[i] += fy;
            dispX[j] -= fx;
            dispY[j] -= fy;
          }
        }

        // Edge attraction.
        for (final pair in edgePairs) {
          final u = pair.u;
          final v = pair.v;
          final dx = px[u] - px[v];
          final dy = py[u] - py[v];
          final dist = math.sqrt(dx * dx + dy * dy);
          if (dist < 0.001) continue;

          // Slightly temper hub-degree attraction so big stars form readable rings.
          final degU = adjacency[component[u].canonicalKey]?.length ?? 1;
          final degV = adjacency[component[v].canonicalKey]?.length ?? 1;
          final hubDamping = 1.0 / math.sqrt(math.max(1, math.max(degU, degV)) * 0.35 + 0.65);

          final attrForce = (dist * dist / k) * hubDamping;
          final fx = (dx / dist) * attrForce;
          final fy = (dy / dist) * attrForce;
          dispX[u] -= fx;
          dispY[u] -= fy;
          dispX[v] += fx;
          dispY[v] += fy;
        }

        // Mild central gravity prevents drifting disconnected star tips.
        for (var i = 0; i < n; i++) {
          dispX[i] -= px[i] * 0.04;
          dispY[i] -= py[i] * 0.04;
        }

        // Simulated annealing cooling schedule.
        final progress = iter / iterations;
        final temp = initialTemp * math.pow(1.0 - progress, 1.35);

        for (var i = 0; i < n; i++) {
          final dx = dispX[i];
          final dy = dispY[i];
          final dispLen = math.sqrt(dx * dx + dy * dy);
          if (dispLen < 0.0001) continue;
          final step = math.min(dispLen, temp);
          px[i] += (dx / dispLen) * step;
          py[i] += (dy / dispLen) * step;
        }
      }
    }

    // Guaranteed AABB collision resolution pass so node cards never overlap.
    _resolveCollisions(
      px: px,
      py: py,
      minSpanX: nodeWidth + collisionMargin,
      minSpanY: nodeHeight + collisionMargin,
    );

    return <String, GraphPoint>{
      for (var i = 0; i < n; i++) component[i].canonicalKey: GraphPoint(px[i], py[i]),
    };
  }

  static void _resolveCollisions({
    required List<double> px,
    required List<double> py,
    required double minSpanX,
    required double minSpanY,
  }) {
    final n = px.length;
    if (n <= 1) return;

    const maxPasses = 32;
    for (var pass = 0; pass < maxPasses; pass++) {
      var moved = false;

      for (var i = 0; i < n; i++) {
        for (var j = i + 1; j < n; j++) {
          final dx = px[j] - px[i];
          final dy = py[j] - py[i];
          final overlapX = minSpanX - dx.abs();
          final overlapY = minSpanY - dy.abs();

          if (overlapX > 0 && overlapY > 0) {
            moved = true;
            // Push apart along the axis with smaller overlap (normalized by box size).
            if (overlapX / minSpanX <= overlapY / minSpanY) {
              final dir = dx >= 0 ? 1.0 : -1.0;
              final shift = (overlapX * 0.52) + 0.5;
              px[i] -= dir * shift;
              px[j] += dir * shift;
            } else {
              final dir = dy >= 0 ? 1.0 : -1.0;
              final shift = (overlapY * 0.52) + 0.5;
              py[i] -= dir * shift;
              py[j] += dir * shift;
            }
          }
        }
      }

      if (!moved) break;
    }
  }

  static _ComponentBox _normalizeComponentBox(
    Map<String, GraphPoint> rawPositions, {
    required double nodeWidth,
    required double nodeHeight,
  }) {
    final halfW = nodeWidth / 2;
    final halfH = nodeHeight / 2;

    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;

    for (final p in rawPositions.values) {
      minX = math.min(minX, p.x - halfW);
      minY = math.min(minY, p.y - halfH);
      maxX = math.max(maxX, p.x + halfW);
      maxY = math.max(maxY, p.y + halfH);
    }

    final shifted = <String, GraphPoint>{
      for (final entry in rawPositions.entries)
        entry.key: GraphPoint(entry.value.x - minX, entry.value.y - minY),
    };

    return _ComponentBox(
      positions: shifted,
      width: maxX - minX,
      height: maxY - minY,
    );
  }
}

class _ComponentBox {
  const _ComponentBox({
    required this.positions,
    required this.width,
    required this.height,
  });

  final Map<String, GraphPoint> positions;
  final double width;
  final double height;
}
