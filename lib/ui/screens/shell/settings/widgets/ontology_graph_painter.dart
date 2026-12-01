import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../../../../core/constants.dart';
import '../../../../../core/models/ontology_graph_models.dart';

/// Renders the Monolith dot-grid, directed edges, arrowheads, transitive/inferred
/// highlights, and monospace predicate pills on the Ontology Graph canvas.
class OntologyGraphEdgePainter extends CustomPainter {
  OntologyGraphEdgePainter({
    required this.edges,
    required this.positions,
    required this.nodeWidth,
    required this.nodeHeight,
    required this.selectedNodeKey,
    required this.hoveredNodeKey,
    required this.showLabels,
    required this.currentScale,
    required this.worldOriginOffset,
  });

  final List<OntologyGraphEdge> edges;
  final Map<String, Offset> positions;
  final double nodeWidth;
  final double nodeHeight;
  final String? selectedNodeKey;
  final String? hoveredNodeKey;
  final bool showLabels;
  final double currentScale;
  final Offset worldOriginOffset;

  static const Color _edgeBaseColor = Color(0xFF52525B);
  static const Color _edgeInferredColor = Color(0xFFFBBF24);

  @override
  void paint(Canvas canvas, Size size) {
    _paintDotGrid(canvas, size);

    final activeFocusKey = selectedNodeKey ?? hoveredNodeKey;
    final hasSelection = selectedNodeKey != null;

    // Paint dimmed / background edges first, then highlighted edges on top.
    final normalEdges = <OntologyGraphEdge>[];
    final priorityEdges = <OntologyGraphEdge>[];

    for (final edge in edges) {
      final isFocusEdge = activeFocusKey != null &&
          (edge.sourceKey == activeFocusKey || edge.targetKey == activeFocusKey);
      if (isFocusEdge || edge.isQueryDirect || edge.isQueryInferred) {
        priorityEdges.add(edge);
      } else {
        normalEdges.add(edge);
      }
    }

    for (final edge in normalEdges) {
      _paintEdge(
        canvas,
        edge,
        isFocused: false,
        isDimmed: hasSelection,
      );
    }

    for (final edge in priorityEdges) {
      final isFocusEdge = activeFocusKey != null &&
          (edge.sourceKey == activeFocusKey || edge.targetKey == activeFocusKey);
      final isDimmed = hasSelection && !isFocusEdge;
      _paintEdge(
        canvas,
        edge,
        isFocused: isFocusEdge,
        isDimmed: isDimmed,
      );
    }
  }

  void _paintDotGrid(Canvas canvas, Size size) {
    const spacing = 24.0;
    final dotPaint = Paint()
      ..color = AppColors.border.withValues(alpha: 0.48)
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.square;

    final startX = (worldOriginOffset.dx % spacing);
    final startY = (worldOriginOffset.dy % spacing);

    final points = <Offset>[];
    for (var x = startX; x < size.width; x += spacing) {
      for (var y = startY; y < size.height; y += spacing) {
        points.add(Offset(x, y));
      }
    }
    if (points.isNotEmpty) {
      canvas.drawPoints(ui.PointMode.points, points, dotPaint);
    }
  }

  void _paintEdge(
    Canvas canvas,
    OntologyGraphEdge edge, {
    required bool isFocused,
    required bool isDimmed,
  }) {
    final sourcePos = positions[edge.sourceKey];
    final targetPos = positions[edge.targetKey];
    if (sourcePos == null || targetPos == null) return;

    final sourceCenter = sourcePos + worldOriginOffset;
    final targetCenter = targetPos + worldOriginOffset;

    final double opacity = isDimmed ? 0.16 : 1.0;
    final Color lineColor;
    if (edge.isQueryInferred) {
      lineColor = _edgeInferredColor.withValues(alpha: opacity);
    } else if (isFocused || edge.isQueryDirect) {
      lineColor = AppColors.primary.withValues(alpha: opacity);
    } else if (edge.isGovernance) {
      lineColor = const Color(0xFF71717A).withValues(alpha: opacity);
    } else {
      lineColor = _edgeBaseColor.withValues(alpha: opacity);
    }

    final strokeWidth = (isFocused || edge.isQueryDirect || edge.isQueryInferred)
        ? 1.75
        : 1.15;

    final strokePaint = Paint()
      ..color = lineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    final bool dashed = edge.isQueryInferred || edge.isInferredShortcut;

    if (edge.isSelfLoop) {
      _paintSelfLoop(
        canvas,
        edge,
        center: sourceCenter,
        paint: strokePaint,
        lineColor: lineColor,
        isFocused: isFocused,
        isDimmed: isDimmed,
        dashed: dashed,
      );
      return;
    }

    final sourceRect = Rect.fromCenter(
      center: sourceCenter,
      width: nodeWidth + 4,
      height: nodeHeight + 4,
    );
    final targetRect = Rect.fromCenter(
      center: targetCenter,
      width: nodeWidth + 4,
      height: nodeHeight + 4,
    );

    final delta = targetCenter - sourceCenter;
    final dist = delta.distance;
    if (dist < 1.0) return;

    final Offset? controlPoint;
    if (edge.curveIndex == 0) {
      controlPoint = null;
    } else {
      final normal = Offset(-delta.dy / dist, delta.dx / dist);
      final mid = Offset(
        (sourceCenter.dx + targetCenter.dx) / 2,
        (sourceCenter.dy + targetCenter.dy) / 2,
      );
      controlPoint = mid + normal * (edge.curveIndex * 38.0);
    }

    final startPoint = _clipRayToRect(
      sourceCenter,
      controlPoint ?? targetCenter,
      sourceRect,
    );
    final endPoint = _clipRayToRect(
      targetCenter,
      controlPoint ?? sourceCenter,
      targetRect,
    );

    final path = Path()..moveTo(startPoint.dx, startPoint.dy);
    if (controlPoint != null) {
      path.quadraticBezierTo(
        controlPoint.dx,
        controlPoint.dy,
        endPoint.dx,
        endPoint.dy,
      );
    } else {
      path.lineTo(endPoint.dx, endPoint.dy);
    }

    if (dashed) {
      _drawDashedPath(canvas, path, strokePaint);
    } else {
      canvas.drawPath(path, strokePaint);
    }

    // Tangent at arrowhead end.
    final tangentFrom = controlPoint ?? startPoint;
    _drawArrowHead(
      canvas,
      tip: endPoint,
      from: tangentFrom,
      color: lineColor,
      size: isFocused ? 8.5 : 7.0,
    );

    final shouldDrawLabel = showLabels &&
        !isDimmed &&
        (currentScale >= 0.52 ||
            isFocused ||
            edge.isQueryDirect ||
            edge.isQueryInferred);

    if (shouldDrawLabel) {
      final labelAnchor = controlPoint != null
          ? Offset(
              0.25 * startPoint.dx + 0.5 * controlPoint.dx + 0.25 * endPoint.dx,
              0.25 * startPoint.dy + 0.5 * controlPoint.dy + 0.25 * endPoint.dy,
            )
          : Offset(
              (startPoint.dx + endPoint.dx) / 2,
              (startPoint.dy + endPoint.dy) / 2,
            );

      _drawPredicatePill(
        canvas,
        edge,
        center: labelAnchor,
        borderColor: lineColor,
        isHighlighted: isFocused || edge.isQueryDirect || edge.isQueryInferred,
      );
    }
  }

  void _paintSelfLoop(
    Canvas canvas,
    OntologyGraphEdge edge, {
    required Offset center,
    required Paint paint,
    required Color lineColor,
    required bool isFocused,
    required bool isDimmed,
    required bool dashed,
  }) {
    final topY = center.dy - nodeHeight / 2 - 2;
    final start = Offset(center.dx - 24, topY);
    final end = Offset(center.dx + 24, topY);
    final ctrl1 = Offset(center.dx - 44, topY - 56);
    final ctrl2 = Offset(center.dx + 44, topY - 56);

    final path = Path()
      ..moveTo(start.dx, start.dy)
      ..cubicTo(ctrl1.dx, ctrl1.dy, ctrl2.dx, ctrl2.dy, end.dx, end.dy);

    if (dashed) {
      _drawDashedPath(canvas, path, paint);
    } else {
      canvas.drawPath(path, paint);
    }

    _drawArrowHead(
      canvas,
      tip: end,
      from: ctrl2,
      color: lineColor,
      size: isFocused ? 8.0 : 6.8,
    );

    final shouldDrawLabel = showLabels &&
        !isDimmed &&
        (currentScale >= 0.52 || isFocused || edge.isQueryDirect);
    if (shouldDrawLabel) {
      _drawPredicatePill(
        canvas,
        edge,
        center: Offset(center.dx, topY - 42),
        borderColor: lineColor,
        isHighlighted: isFocused || edge.isQueryDirect || edge.isQueryInferred,
      );
    }
  }

  Offset _clipRayToRect(Offset insideCenter, Offset toward, Rect rect) {
    final dx = toward.dx - insideCenter.dx;
    final dy = toward.dy - insideCenter.dy;
    if (dx.abs() < 0.0001 && dy.abs() < 0.0001) return insideCenter;

    final halfW = rect.width / 2;
    final halfH = rect.height / 2;

    final tx = dx.abs() > 0.0001 ? halfW / dx.abs() : double.infinity;
    final ty = dy.abs() > 0.0001 ? halfH / dy.abs() : double.infinity;
    final t = math.min(tx, ty);

    return Offset(
      insideCenter.dx + dx * t,
      insideCenter.dy + dy * t,
    );
  }

  void _drawDashedPath(Canvas canvas, Path path, Paint paint) {
    const dashLength = 6.0;
    const gapLength = 4.5;
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final next = math.min(distance + dashLength, metric.length);
        final extract = metric.extractPath(distance, next);
        canvas.drawPath(extract, paint);
        distance = next + gapLength;
      }
    }
  }

  void _drawArrowHead(
    Canvas canvas, {
    required Offset tip,
    required Offset from,
    required Color color,
    required double size,
  }) {
    final dx = tip.dx - from.dx;
    final dy = tip.dy - from.dy;
    final len = math.sqrt(dx * dx + dy * dy);
    if (len < 0.001) return;

    final ux = dx / len;
    final uy = dy / len;
    final px = -uy;
    final py = ux;

    final base = Offset(tip.dx - ux * size, tip.dy - uy * size);
    final left = Offset(base.dx + px * (size * 0.52), base.dy + py * (size * 0.52));
    final right = Offset(base.dx - px * (size * 0.52), base.dy - py * (size * 0.52));

    final arrow = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(left.dx, left.dy)
      ..lineTo(right.dx, right.dy)
      ..close();

    canvas.drawPath(
      arrow,
      Paint()
        ..color = color
        ..style = PaintingStyle.fill,
    );
  }

  void _drawPredicatePill(
    Canvas canvas,
    OntologyGraphEdge edge, {
    required Offset center,
    required Color borderColor,
    required bool isHighlighted,
  }) {
    final labelText = edge.isQueryInferred
        ? '${edge.predicate} · ${edge.hopDepth}H'
        : (edge.isTransitiveRelation ? '∞ ${edge.predicate}' : edge.predicate);

    final textColor = edge.isQueryInferred
        ? _edgeInferredColor
        : (isHighlighted ? AppColors.primary : AppColors.textDim);

    final painter = TextPainter(
      text: TextSpan(
        text: labelText,
        style: TextStyle(
          fontFamily: 'monospace',
          fontSize: 9.5,
          fontWeight: isHighlighted ? FontWeight.w800 : FontWeight.w600,
          color: textColor,
          letterSpacing: 0.2,
        ),
      ),
      textDirection: ui.TextDirection.ltr,
      maxLines: 1,
    )..layout(maxWidth: 160);

    final pillRect = Rect.fromCenter(
      center: center,
      width: painter.width + 10,
      height: painter.height + 4,
    );

    canvas.drawRect(
      pillRect,
      Paint()
        ..color = AppColors.background.withValues(alpha: 0.94)
        ..style = PaintingStyle.fill,
    );
    canvas.drawRect(
      pillRect,
      Paint()
        ..color = borderColor.withValues(alpha: isHighlighted ? 0.75 : 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.6,
    );

    painter.paint(
      canvas,
      Offset(
        pillRect.left + 5,
        pillRect.top + 2,
      ),
    );
  }

  @override
  bool shouldRepaint(covariant OntologyGraphEdgePainter oldDelegate) {
    return oldDelegate.edges != edges ||
        oldDelegate.positions != positions ||
        oldDelegate.selectedNodeKey != selectedNodeKey ||
        oldDelegate.hoveredNodeKey != hoveredNodeKey ||
        oldDelegate.showLabels != showLabels ||
        oldDelegate.currentScale != currentScale ||
        oldDelegate.worldOriginOffset != worldOriginOffset;
  }
}
