import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/constants.dart';
import '../../../../../core/models/ontology_graph_models.dart';
import '../../../../../core/models/ontology_ui_models.dart';
import 'ontology_graph_style.dart';

/// Compact "The Monolith" inspector card shown when a node is selected in the graph.
class OntologyGraphDetailCard extends StatelessWidget {
  const OntologyGraphDetailCard({
    super.key,
    required this.node,
    required this.graph,
    required this.onClose,
    required this.onSelectNode,
    required this.onInspectEntity,
    required this.onDeleteNode,
    required this.onDeleteEdge,
    this.compact = false,
  });

  final OntologyGraphNode node;
  final OntologyGraphData graph;
  final VoidCallback onClose;
  final ValueChanged<String> onSelectNode;
  final ValueChanged<String> onInspectEntity;
  final ValueChanged<OntologyNodeDto> onDeleteNode;
  final ValueChanged<OntologyTripleDto> onDeleteEdge;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    context.locale;
    final style = OntologyGraphNodeStyle.of(node.entityType);
    final outgoing = graph.outgoingEdgesFor(node.canonicalKey);
    final incoming = graph.incomingEdgesFor(node.canonicalKey);

    return Container(
      width: compact ? double.infinity : 290,
      constraints: BoxConstraints(
        maxHeight: compact ? 230 : 420,
      ),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.96),
        border: Border.all(color: AppColors.border, width: 0.8),
        boxShadow: [
          BoxShadow(
            color: AppColors.black.withValues(alpha: 0.55),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
            decoration: const BoxDecoration(
              border: Border(
                bottom: BorderSide(color: AppColors.border, width: 0.5),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(style.icon, size: 15, color: style.accentColor),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        node.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textMain,
                        ),
                      ),
                    ),
                    IconButton(
                      constraints: const BoxConstraints.tightFor(
                        width: 26,
                        height: 26,
                      ),
                      padding: EdgeInsets.zero,
                      tooltip: 'common.close'.tr(),
                      icon: const Icon(
                        Icons.close,
                        size: 15,
                        color: AppColors.textDim,
                      ),
                      onPressed: onClose,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.background,
                        border: Border.all(
                          color: style.accentColor.withValues(alpha: 0.55),
                          width: 0.5,
                        ),
                      ),
                      child: Text(
                        node.entityType.toUpperCase(),
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w900,
                          color: style.accentColor,
                        ),
                      ),
                    ),
                    if (node.isGovernance)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.background,
                          border: Border.all(
                            color: AppColors.warning.withValues(alpha: 0.5),
                            width: 0.5,
                          ),
                        ),
                        child: const Text(
                          'GOVERNANCE',
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w900,
                            color: AppColors.warning,
                          ),
                        ),
                      ),
                    Text(
                      node.canonicalKey,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 10.5,
                        color: AppColors.textDim,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Scrollable Facts (Outgoing + Incoming)
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (outgoing.isEmpty && incoming.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        'settings.memory.ontology_graph_no_edges'.tr(),
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textDim,
                        ),
                      ),
                    ),
                  if (outgoing.isNotEmpty) ...[
                    _SectionCaption(
                      'settings.memory.ontology_graph_outgoing'
                          .tr(namedArgs: {'count': '${outgoing.length}'}),
                    ),
                    const SizedBox(height: 5),
                    for (final edge in outgoing)
                      _DetailEdgeRow(
                        predicate: edge.predicate,
                        peerLabel:
                            graph.nodesByKey[edge.targetKey]?.label ??
                            edge.triple.object,
                        peerKey: edge.targetKey,
                        isOutgoing: true,
                        isInferred: edge.isQueryInferred,
                        onSelectPeer: () => onSelectNode(edge.targetKey),
                        onDelete: (!edge.isInferredShortcut &&
                                edge.triple.edgeId != null)
                            ? () => onDeleteEdge(edge.triple)
                            : null,
                      ),
                  ],
                  if (outgoing.isNotEmpty && incoming.isNotEmpty)
                    const SizedBox(height: 10),
                  if (incoming.isNotEmpty) ...[
                    _SectionCaption(
                      'settings.memory.ontology_graph_incoming'
                          .tr(namedArgs: {'count': '${incoming.length}'}),
                    ),
                    const SizedBox(height: 5),
                    for (final edge in incoming)
                      _DetailEdgeRow(
                        predicate: edge.predicate,
                        peerLabel:
                            graph.nodesByKey[edge.sourceKey]?.label ??
                            edge.triple.subject,
                        peerKey: edge.sourceKey,
                        isOutgoing: false,
                        isInferred: edge.isQueryInferred,
                        onSelectPeer: () => onSelectNode(edge.sourceKey),
                        onDelete: (!edge.isInferredShortcut &&
                                edge.triple.edgeId != null)
                            ? () => onDeleteEdge(edge.triple)
                            : null,
                      ),
                  ],
                ],
              ),
            ),
          ),

          // Action Bar
          Container(
            padding: const EdgeInsets.all(10),
            decoration: const BoxDecoration(
              border: Border(
                top: BorderSide(color: AppColors.border, width: 0.5),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () => onInspectEntity(node.canonicalKey),
                    icon: const Icon(Icons.manage_search, size: 15),
                    label: Text(
                      'settings.memory.ontology_graph_inspect'
                          .tr()
                          .toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.4,
                      ),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: AppColors.background,
                      shape: const RoundedRectangleBorder(
                        borderRadius: BorderRadius.zero,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 10,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Tooltip(
                  message: 'settings.memory.ontology_graph_delete_node'.tr(),
                  child: InkWell(
                    onTap: () => onDeleteNode(node.toNodeDto()),
                    child: Container(
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        color: AppColors.background,
                        border: Border.all(
                          color: AppColors.error.withValues(alpha: 0.45),
                          width: 0.6,
                        ),
                      ),
                      child: const Icon(
                        Icons.delete_outline,
                        size: 16,
                        color: AppColors.error,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionCaption extends StatelessWidget {
  const _SectionCaption(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text.toUpperCase(),
      style: const TextStyle(
        fontSize: 10,
        fontWeight: FontWeight.w900,
        letterSpacing: 0.5,
        color: AppColors.textDim,
      ),
    );
  }
}

class _DetailEdgeRow extends StatelessWidget {
  const _DetailEdgeRow({
    required this.predicate,
    required this.peerLabel,
    required this.peerKey,
    required this.isOutgoing,
    required this.isInferred,
    required this.onSelectPeer,
    this.onDelete,
  });

  final String predicate;
  final String peerLabel;
  final String peerKey;
  final bool isOutgoing;
  final bool isInferred;
  final VoidCallback onSelectPeer;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final predWidget = Text(
      isOutgoing ? '[$predicate] →' : '→ [$predicate]',
      style: TextStyle(
        fontFamily: 'monospace',
        fontSize: 10.5,
        fontWeight: FontWeight.w700,
        color: isInferred ? const Color(0xFFFBBF24) : AppColors.primary,
      ),
    );

    final peerWidget = InkWell(
      onTap: onSelectPeer,
      child: Text(
        peerLabel,
        style: const TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: AppColors.textMain,
          decoration: TextDecoration.underline,
          decorationColor: AppColors.border,
        ),
      ),
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.background,
        border: Border.all(color: AppColors.border, width: 0.5),
      ),
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              spacing: 5,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: isOutgoing
                  ? [predWidget, peerWidget]
                  : [peerWidget, predWidget],
            ),
          ),
          if (onDelete != null)
            InkWell(
              onTap: onDelete,
              child: const Padding(
                padding: EdgeInsets.only(left: 6),
                child: Icon(
                  Icons.close,
                  size: 13,
                  color: AppColors.textDim,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
