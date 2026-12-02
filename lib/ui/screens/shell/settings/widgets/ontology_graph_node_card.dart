import 'package:material_ui/material_ui.dart';

import '../../../../../core/constants.dart';
import '../../../../../core/models/ontology_graph_models.dart';
import 'ontology_graph_style.dart';

/// Compact "The Monolith" node card rendered on the interactive graph canvas.
class OntologyGraphNodeCard extends StatefulWidget {
  const OntologyGraphNodeCard({
    super.key,
    required this.node,
    required this.width,
    required this.height,
    required this.isSelected,
    required this.isNeighbor,
    required this.isDimmed,
    required this.onTap,
    required this.onHoverChanged,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  final OntologyGraphNode node;
  final double width;
  final double height;
  final bool isSelected;
  final bool isNeighbor;
  final bool isDimmed;
  final VoidCallback onTap;
  final ValueChanged<bool> onHoverChanged;
  final VoidCallback onDragStart;
  final ValueChanged<Offset> onDragUpdate;
  final VoidCallback onDragEnd;

  @override
  State<OntologyGraphNodeCard> createState() => _OntologyGraphNodeCardState();
}

class _OntologyGraphNodeCardState extends State<OntologyGraphNodeCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final style = OntologyGraphNodeStyle.of(widget.node.entityType);
    final isHighlighted =
        widget.isSelected || widget.isNeighbor || widget.node.isQueryRoot;

    final Color borderColor;
    final double borderWidth;
    if (widget.isSelected) {
      borderColor = AppColors.primary;
      borderWidth = 1.4;
    } else if (widget.node.isQueryRoot) {
      borderColor = const Color(0xFFFBBF24);
      borderWidth = 1.1;
    } else if (widget.isNeighbor || _hovered) {
      borderColor = style.accentColor.withValues(alpha: 0.75);
      borderWidth = 0.9;
    } else {
      borderColor = AppColors.border;
      borderWidth = 0.6;
    }

    final backgroundColor = (_hovered || widget.isSelected)
        ? AppColors.surfaceLight
        : AppColors.surface;

    return AnimatedOpacity(
      duration: const Duration(milliseconds: 150),
      opacity: widget.isDimmed ? 0.22 : 1.0,
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        onEnter: (_) {
          setState(() => _hovered = true);
          widget.onHoverChanged(true);
        },
        onExit: (_) {
          setState(() => _hovered = false);
          widget.onHoverChanged(false);
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onPanStart: (_) => widget.onDragStart(),
          onPanUpdate: (details) => widget.onDragUpdate(details.delta),
          onPanEnd: (_) => widget.onDragEnd(),
          onPanCancel: widget.onDragEnd,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: widget.width,
            height: widget.height,
            decoration: BoxDecoration(
              color: backgroundColor,
              borderRadius: BorderRadius.circular(AppConstants.borderRadiusSmall),
              border: Border.all(color: borderColor, width: borderWidth),
              boxShadow: isHighlighted
                  ? [
                      BoxShadow(
                        color: AppColors.black.withValues(alpha: 0.45),
                        blurRadius: 10,
                        offset: const Offset(0, 3),
                      ),
                    ]
                  : null,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(
                AppConstants.borderRadiusSmall - 0.5,
              ),
              child: Row(
                children: [
                  Container(
                    width: 3,
                    height: double.infinity,
                    color: style.accentColor,
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 5,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                style.icon,
                                size: 13,
                                color: style.accentColor,
                              ),
                              const SizedBox(width: 5),
                              Expanded(
                                child: Text(
                                  widget.node.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.textMain,
                                    height: 1.15,
                                  ),
                                ),
                              ),
                              if (widget.node.isPrimaryUser)
                                Container(
                                  width: 6,
                                  height: 6,
                                  margin: const EdgeInsets.only(left: 4),
                                  decoration: const BoxDecoration(
                                    color: AppColors.primary,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 3),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  widget.node.entityType.toUpperCase(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 9,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: 0.4,
                                    color: style.accentColor.withValues(
                                      alpha: 0.85,
                                    ),
                                  ),
                                ),
                              ),
                              Text(
                                '${widget.node.visibleDegree}',
                                style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textDim,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
