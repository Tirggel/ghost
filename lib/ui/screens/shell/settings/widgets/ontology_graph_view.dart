import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/constants.dart';
import '../../../../../core/models/ontology_graph_layout.dart';
import '../../../../../core/models/ontology_graph_models.dart';
import '../../../../../core/models/ontology_ui_models.dart';
import 'ontology_graph_detail_card.dart';
import 'ontology_graph_node_card.dart';
import 'ontology_graph_painter.dart';
import 'ontology_graph_style.dart';

/// Interactive force-directed node-graph canvas for the Ontology Explorer.
class OntologyGraphView extends StatefulWidget {
  const OntologyGraphView({
    super.key,
    required this.listData,
    required this.onInspectEntity,
    required this.onDeleteNode,
    required this.onDeleteEdge,
    this.queryResult,
    this.height = 480.0,
    this.isFullscreen = false,
  });

  final OntologyListResponseDto listData;
  final OntologyQueryResponseDto? queryResult;
  final ValueChanged<String> onInspectEntity;
  final ValueChanged<OntologyNodeDto> onDeleteNode;
  final ValueChanged<OntologyTripleDto> onDeleteEdge;
  final double height;
  final bool isFullscreen;

  @override
  State<OntologyGraphView> createState() => _OntologyGraphViewState();
}

class _OntologyGraphViewState extends State<OntologyGraphView> {
  static const double _worldMargin = 240.0;
  static const double _minScale = 0.2;
  static const double _maxScale = 3.0;

  late final TransformationController _transformController;
  late OntologyGraphData _graph;
  late OntologyGraphLayoutResult _layout;

  final Map<String, Offset> _manualOffsets = {};
  String? _selectedNodeKey;
  String? _hoveredNodeKey;
  String? _draggingNodeKey;
  bool _showLabels = true;
  bool _pendingFit = true;
  Size _lastViewportSize = Size.zero;

  @override
  void initState() {
    super.initState();
    _transformController = TransformationController();
    _transformController.addListener(_onTransformChanged);
    _rebuildGraph(resetManualOffsets: true, fitViewport: true);
  }

  @override
  void didUpdateWidget(covariant OntologyGraphView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final listChanged = !identical(oldWidget.listData, widget.listData);
    final queryChanged = !identical(oldWidget.queryResult, widget.queryResult);
    if (listChanged || queryChanged) {
      _rebuildGraph(
        resetManualOffsets: listChanged,
        fitViewport: listChanged,
      );
    }
  }

  @override
  void dispose() {
    _transformController.removeListener(_onTransformChanged);
    _transformController.dispose();
    super.dispose();
  }

  void _onTransformChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _rebuildGraph({
    required bool resetManualOffsets,
    required bool fitViewport,
  }) {
    _graph = OntologyGraphBuilder.build(
      listData: widget.listData,
      queryResult: widget.queryResult,
    );
    _layout = OntologyGraphLayoutEngine.compute(_graph);

    if (resetManualOffsets) {
      _manualOffsets.clear();
    } else {
      _manualOffsets.removeWhere(
        (key, _) => !_graph.nodesByKey.containsKey(key),
      );
    }

    if (_selectedNodeKey != null &&
        !_graph.nodesByKey.containsKey(_selectedNodeKey)) {
      _selectedNodeKey = null;
    }

    if (fitViewport) {
      _pendingFit = true;
    }
  }

  Offset _worldOriginOffset() {
    if (_graph.isEmpty) return Offset.zero;
    return Offset(
      -_layout.bounds.left + _worldMargin,
      -_layout.bounds.top + _worldMargin,
    );
  }

  Size _worldCanvasSize() {
    if (_graph.isEmpty) return const Size(800, 480);
    return Size(
      math.max(900, _layout.bounds.width + _worldMargin * 2),
      math.max(600, _layout.bounds.height + _worldMargin * 2),
    );
  }

  Map<String, Offset> _effectivePositions() {
    final result = <String, Offset>{};
    for (final entry in _layout.positions.entries) {
      final manual = _manualOffsets[entry.key];
      result[entry.key] = manual ?? Offset(entry.value.x, entry.value.y);
    }
    return result;
  }

  double get _currentScale =>
      _transformController.value.getMaxScaleOnAxis().clamp(_minScale, _maxScale);

  void _fitToScreen([Size? viewportOverride]) {
    final viewport = viewportOverride ?? _lastViewportSize;
    if (viewport.isEmpty || _graph.isEmpty) return;

    final effective = _effectivePositions();
    final currentBounds = OntologyGraphLayoutEngine.computeBounds(
      {
        for (final e in effective.entries)
          e.key: GraphPoint(e.value.dx, e.value.dy),
      },
      nodeWidth: _layout.nodeWidth,
      nodeHeight: _layout.nodeHeight,
      padding: 40,
    );

    final origin = _worldOriginOffset();
    final contentLeft = origin.dx + currentBounds.left;
    final contentTop = origin.dy + currentBounds.top;
    final contentWidth = math.max(1.0, currentBounds.width);
    final contentHeight = math.max(1.0, currentBounds.height);

    final scaleX = (viewport.width - 24) / contentWidth;
    final scaleY = (viewport.height - 24) / contentHeight;
    final targetScale = math.min(scaleX, scaleY).clamp(_minScale, 1.15);

    final tx = (viewport.width - contentWidth * targetScale) / 2 -
        contentLeft * targetScale;
    final ty = (viewport.height - contentHeight * targetScale) / 2 -
        contentTop * targetScale;

    _applyTransform(scale: targetScale, tx: tx, ty: ty);
  }

  void _zoomBy(double factor) {
    if (_lastViewportSize.isEmpty) return;
    final matrix = _transformController.value;
    final oldScale = _currentScale;
    final newScale = (oldScale * factor).clamp(_minScale, _maxScale);
    if ((newScale - oldScale).abs() < 0.001) return;

    final center = Offset(
      _lastViewportSize.width / 2,
      _lastViewportSize.height / 2,
    );
    final oldTx = matrix.storage[12];
    final oldTy = matrix.storage[13];
    final worldCenter = Offset(
      (center.dx - oldTx) / oldScale,
      (center.dy - oldTy) / oldScale,
    );

    final newTx = center.dx - worldCenter.dx * newScale;
    final newTy = center.dy - worldCenter.dy * newScale;
    _applyTransform(scale: newScale, tx: newTx, ty: newTy);
  }

  void _applyTransform({
    required double scale,
    required double tx,
    required double ty,
  }) {
    final matrix = Matrix4.identity()
      ..setEntry(0, 0, scale)
      ..setEntry(1, 1, scale)
      ..setEntry(0, 3, tx)
      ..setEntry(1, 3, ty);
    _transformController.value = matrix;
  }

  void _resetLayout() {
    setState(() {
      _manualOffsets.clear();
      _fitToScreen();
    });
  }

  Future<void> _openFullscreen() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        final screen = MediaQuery.sizeOf(ctx);
        return Dialog(
          backgroundColor: AppColors.surface,
          insetPadding: const EdgeInsets.all(24),
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.zero,
            side: BorderSide(color: AppColors.border, width: 1),
          ),
          child: SizedBox(
            width: math.min(1280, screen.width - 48),
            height: math.min(820, screen.height - 48),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  decoration: const BoxDecoration(
                    border: Border(
                      bottom: BorderSide(color: AppColors.border, width: 0.5),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.hub_outlined,
                        size: 18,
                        color: AppColors.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'settings.memory.ontology_graph_fullscreen_title'
                              .tr()
                              .toUpperCase(),
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.6,
                            color: AppColors.textMain,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'common.close'.tr(),
                        icon: const Icon(
                          Icons.close,
                          size: 18,
                          color: AppColors.textDim,
                        ),
                        onPressed: () => Navigator.of(ctx).pop(),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: OntologyGraphView(
                    listData: widget.listData,
                    queryResult: widget.queryResult,
                    isFullscreen: true,
                    onInspectEntity: (entity) {
                      Navigator.of(ctx).pop();
                      widget.onInspectEntity(entity);
                    },
                    onDeleteNode: (node) {
                      Navigator.of(ctx).pop();
                      widget.onDeleteNode(node);
                    },
                    onDeleteEdge: widget.onDeleteEdge,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    context.locale;

    if (_graph.isEmpty) {
      return Container(
        width: double.infinity,
        height: widget.isFullscreen ? null : 240,
        padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
        decoration: BoxDecoration(
          color: AppColors.background,
          border: Border.all(color: AppColors.border, width: 0.5),
        ),
        child: Center(
          child: Text(
            'settings.memory.ontology_graph_empty'.tr(),
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.textDim, fontSize: 12),
          ),
        ),
      );
    }

    final effectivePositions = _effectivePositions();
    final origin = _worldOriginOffset();
    final canvasSize = _worldCanvasSize();
    final selectedNode =
        _selectedNodeKey != null ? _graph.nodesByKey[_selectedNodeKey] : null;
    final neighborKeys = selectedNode != null
        ? _graph.neighborsFor(selectedNode.canonicalKey)
        : const <String>{};

    return Container(
      height: widget.isFullscreen ? null : widget.height,
      decoration: BoxDecoration(
        color: AppColors.background,
        border: Border.all(color: AppColors.border, width: 0.5),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final viewportSize = Size(constraints.maxWidth, constraints.maxHeight);
          if (viewportSize != _lastViewportSize) {
            _lastViewportSize = viewportSize;
          }
          if (_pendingFit && viewportSize.width > 0 && viewportSize.height > 0) {
            _pendingFit = false;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                _fitToScreen(viewportSize);
              }
            });
          }

          final isNarrow = constraints.maxWidth < 620;

          return Stack(
            children: [
              // Interactive pan/zoom canvas
              Positioned.fill(
                child: InteractiveViewer(
                  transformationController: _transformController,
                  constrained: false,
                  boundaryMargin: const EdgeInsets.all(600),
                  minScale: _minScale,
                  maxScale: _maxScale,
                  panEnabled: _draggingNodeKey == null,
                  scaleEnabled: _draggingNodeKey == null,
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: () {
                      if (_selectedNodeKey != null) {
                        setState(() => _selectedNodeKey = null);
                      }
                    },
                    child: SizedBox(
                      width: canvasSize.width,
                      height: canvasSize.height,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned.fill(
                            child: CustomPaint(
                              painter: OntologyGraphEdgePainter(
                                edges: _graph.edges,
                                positions: effectivePositions,
                                nodeWidth: _layout.nodeWidth,
                                nodeHeight: _layout.nodeHeight,
                                selectedNodeKey: _selectedNodeKey,
                                hoveredNodeKey: _hoveredNodeKey,
                                showLabels: _showLabels,
                                currentScale: _currentScale,
                                worldOriginOffset: origin,
                              ),
                            ),
                          ),
                          for (final node in _graph.nodes)
                            if (effectivePositions[node.canonicalKey]
                                case final pos?)
                              Positioned(
                                left: origin.dx + pos.dx - _layout.nodeWidth / 2,
                                top: origin.dy + pos.dy - _layout.nodeHeight / 2,
                                child: OntologyGraphNodeCard(
                                  key: ValueKey('graph_node_${node.canonicalKey}'),
                                  node: node,
                                  width: _layout.nodeWidth,
                                  height: _layout.nodeHeight,
                                  isSelected:
                                      _selectedNodeKey == node.canonicalKey,
                                  isNeighbor:
                                      neighborKeys.contains(node.canonicalKey),
                                  isDimmed: _selectedNodeKey != null &&
                                      _selectedNodeKey != node.canonicalKey &&
                                      !neighborKeys.contains(node.canonicalKey),
                                  onTap: () {
                                    setState(() {
                                      _selectedNodeKey =
                                          _selectedNodeKey == node.canonicalKey
                                              ? null
                                              : node.canonicalKey;
                                    });
                                  },
                                  onHoverChanged: (hovered) {
                                    setState(() {
                                      _hoveredNodeKey = hovered
                                          ? node.canonicalKey
                                          : (_hoveredNodeKey ==
                                                  node.canonicalKey
                                              ? null
                                              : _hoveredNodeKey);
                                    });
                                  },
                                  onDragStart: () {
                                    setState(
                                      () => _draggingNodeKey = node.canonicalKey,
                                    );
                                  },
                                  onDragUpdate: (delta) {
                                    setState(() {
                                      final current =
                                          _manualOffsets[node.canonicalKey] ??
                                              Offset(
                                                _layout.positions[
                                                        node.canonicalKey]!
                                                    .x,
                                                _layout.positions[
                                                        node.canonicalKey]!
                                                    .y,
                                              );
                                      _manualOffsets[node.canonicalKey] =
                                          current + delta;
                                    });
                                  },
                                  onDragEnd: () {
                                    if (_draggingNodeKey == node.canonicalKey) {
                                      setState(() => _draggingNodeKey = null);
                                    }
                                  },
                                ),
                              ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              // Top-left stats & truncation notice
              Positioned(
                top: 10,
                left: 10,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.surface.withValues(alpha: 0.92),
                        border: Border.all(color: AppColors.border, width: 0.5),
                      ),
                      child: Text(
                        'settings.memory.ontology_graph_summary'.tr(
                          namedArgs: {
                            'nodes': '${_graph.nodes.length}',
                            'edges': '${_graph.edges.length}',
                          },
                        ),
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textDim,
                        ),
                      ),
                    ),
                    if (_graph.isTruncated) ...[
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.surface.withValues(alpha: 0.94),
                          border: Border.all(
                            color: AppColors.warning.withValues(alpha: 0.45),
                            width: 0.5,
                          ),
                        ),
                        child: Text(
                          'settings.memory.ontology_graph_truncated'.tr(
                            namedArgs: {
                              'shown': '${_graph.nodes.length}',
                              'total': '${_graph.totalNodeCount}',
                            },
                          ),
                          style: const TextStyle(
                            fontSize: 10.5,
                            color: AppColors.warning,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),

              // Top-right floating Monolith toolbar
              Positioned(
                top: 10,
                right: 10,
                child: _GraphToolbar(
                  scalePercent: (_currentScale * 100).round(),
                  showLabels: _showLabels,
                  hasManualOffsets: _manualOffsets.isNotEmpty,
                  isFullscreen: widget.isFullscreen,
                  onZoomIn: () => _zoomBy(1.25),
                  onZoomOut: () => _zoomBy(0.8),
                  onFit: () => _fitToScreen(),
                  onToggleLabels: () =>
                      setState(() => _showLabels = !_showLabels),
                  onResetLayout: _resetLayout,
                  onOpenFullscreen: _openFullscreen,
                ),
              ),

              // Bottom-left compact entity-type legend
              if (selectedNode == null || !isNarrow)
                Positioned(
                  bottom: 10,
                  left: 10,
                  child: _GraphLegend(
                    hasQueryOverlay: _graph.hasQueryOverlay,
                  ),
                ),

              // Selected node detail card overlay
              if (selectedNode != null)
                Positioned(
                  right: 10,
                  left: isNarrow ? 10 : null,
                  bottom: 10,
                  child: OntologyGraphDetailCard(
                    node: selectedNode,
                    graph: _graph,
                    compact: isNarrow,
                    onClose: () => setState(() => _selectedNodeKey = null),
                    onSelectNode: (targetKey) {
                      if (_graph.nodesByKey.containsKey(targetKey)) {
                        setState(() => _selectedNodeKey = targetKey);
                      }
                    },
                    onInspectEntity: widget.onInspectEntity,
                    onDeleteNode: widget.onDeleteNode,
                    onDeleteEdge: widget.onDeleteEdge,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _GraphToolbar extends StatelessWidget {
  const _GraphToolbar({
    required this.scalePercent,
    required this.showLabels,
    required this.hasManualOffsets,
    required this.isFullscreen,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onFit,
    required this.onToggleLabels,
    required this.onResetLayout,
    required this.onOpenFullscreen,
  });

  final int scalePercent;
  final bool showLabels;
  final bool hasManualOffsets;
  final bool isFullscreen;
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onFit;
  final VoidCallback onToggleLabels;
  final VoidCallback onResetLayout;
  final VoidCallback onOpenFullscreen;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.94),
        border: Border.all(color: AppColors.border, width: 0.6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ToolbarButton(
            key: const ValueKey('graph_zoom_out_btn'),
            icon: Icons.remove,
            tooltip: 'settings.memory.ontology_graph_zoom_out'.tr(),
            onTap: onZoomOut,
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
            decoration: const BoxDecoration(
              border: Border.symmetric(
                vertical: BorderSide(color: AppColors.border, width: 0.5),
              ),
            ),
            child: Text(
              '$scalePercent%',
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: AppColors.textDim,
              ),
            ),
          ),
          _ToolbarButton(
            key: const ValueKey('graph_zoom_in_btn'),
            icon: Icons.add,
            tooltip: 'settings.memory.ontology_graph_zoom_in'.tr(),
            onTap: onZoomIn,
          ),
          _ToolbarDivider(),
          _ToolbarButton(
            key: const ValueKey('graph_fit_btn'),
            icon: Icons.fit_screen_outlined,
            tooltip: 'settings.memory.ontology_graph_fit'.tr(),
            onTap: onFit,
          ),
          _ToolbarDivider(),
          _ToolbarButton(
            key: const ValueKey('graph_labels_btn'),
            icon: Icons.label_outline,
            tooltip: 'settings.memory.ontology_graph_toggle_labels'.tr(),
            active: showLabels,
            onTap: onToggleLabels,
          ),
          if (hasManualOffsets) ...[
            _ToolbarDivider(),
            _ToolbarButton(
              key: const ValueKey('graph_reset_layout_btn'),
              icon: Icons.restart_alt,
              tooltip: 'settings.memory.ontology_graph_reset_layout'.tr(),
              onTap: onResetLayout,
            ),
          ],
          if (!isFullscreen) ...[
            _ToolbarDivider(),
            _ToolbarButton(
              key: const ValueKey('graph_fullscreen_btn'),
              icon: Icons.open_in_full,
              tooltip: 'settings.memory.ontology_graph_fullscreen'.tr(),
              onTap: onOpenFullscreen,
            ),
          ],
        ],
      ),
    );
  }
}

class _ToolbarDivider extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(width: 0.5, height: 28, color: AppColors.border);
  }
}

class _ToolbarButton extends StatelessWidget {
  const _ToolbarButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          color: active ? AppColors.surfaceLight : Colors.transparent,
          child: Icon(
            icon,
            size: 16,
            color: active ? AppColors.primary : AppColors.textDim,
          ),
        ),
      ),
    );
  }
}

class _GraphLegend extends StatelessWidget {
  const _GraphLegend({required this.hasQueryOverlay});
  final bool hasQueryOverlay;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 480),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.9),
        border: Border.all(color: AppColors.border, width: 0.5),
      ),
      child: Wrap(
        spacing: 10,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final item in OntologyGraphNodeStyle.legendTypes)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 7,
                  height: 7,
                  color: item.accentColor,
                ),
                const SizedBox(width: 4),
                Text(
                  item.entityType,
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textDim,
                  ),
                ),
              ],
            ),
          if (hasQueryOverlay)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 12,
                  height: 2,
                  color: const Color(0xFFFBBF24),
                ),
                const SizedBox(width: 4),
                Text(
                  'settings.memory.ontology_graph_inferred_legend'.tr(),
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFFBBF24),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
