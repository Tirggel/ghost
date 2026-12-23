// Ghost — Monolith-styled Sandboxed Generative UI Artifact Card.
//
// Desktop (Linux/macOS/Windows): renders a safe native card with source toggle,
// metadata chips, CSP badge, and an explicit "Open sandboxed HTML" launcher
// (zero native WebKit/GTK dependencies required).

import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../../core/constants.dart';
import '../../engine/generative_ui/generative_ui.dart';
import 'app_styles.dart';
import 'code_view.dart';

class GenerativeUiCard extends StatefulWidget {
  const GenerativeUiCard({super.key, required this.artifact});

  final GenerativeUiArtifact artifact;

  @override
  State<GenerativeUiCard> createState() => _GenerativeUiCardState();
}

class _GenerativeUiCardState extends State<GenerativeUiCard> {
  bool _showSource = false;

  Future<void> _openSandboxed() async {
    if (kIsWeb) return;
    try {
      String? targetPath = widget.artifact.filePath;
      if (targetPath == null || !File(targetPath).existsSync()) {
        final tempFile = File(
          p.join(Directory.systemTemp.path, '${widget.artifact.id}.html'),
        );
        await tempFile.writeAsString(widget.artifact.sandboxedDocument);
        targetPath = tempFile.path;
      }
      await launchUrl(
        Uri.file(targetPath),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final art = widget.artifact;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border, width: 0.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: const BoxDecoration(
              border: Border(
                bottom: BorderSide(color: AppColors.border, width: 0.5),
              ),
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 10,
              runSpacing: 6,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.widgets_outlined,
                      size: 14,
                      color: AppColors.primary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      art.title,
                      style: const TextStyle(
                        color: AppColors.textMain,
                        fontSize: AppConstants.fontSizeBody,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 8),
                    _Tag(label: art.kind.toUpperCase()),
                    const SizedBox(width: 6),
                    const _Tag(label: 'CSP SANDBOX'),
                  ],
                ),
                Wrap(
                  spacing: 6,
                  children: [
                    AppActionButton(
                      label: _showSource
                          ? 'generative_ui.hide_source'
                          : 'generative_ui.show_source',
                      icon: Icons.code_rounded,
                      onPressed: () =>
                          setState(() => _showSource = !_showSource),
                    ),
                    if (!kIsWeb)
                      AppActionButton(
                        label: 'generative_ui.open_sandbox',
                        icon: Icons.open_in_new_rounded,
                        onPressed: _openSandboxed,
                      ),
                    IconButton(
                      icon: const Icon(Icons.copy_rounded, size: 14),
                      color: AppColors.textDim,
                      tooltip: 'common.copy'.tr(),
                      onPressed: () {
                        Clipboard.setData(
                          ClipboardData(text: art.sandboxedDocument),
                        );
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
          // Body
          if (_showSource)
            Container(
              constraints: BoxConstraints(
                maxHeight: art.height.toDouble().clamp(160, 420),
              ),
              padding: const EdgeInsets.all(12),
              child: SingleChildScrollView(
                child: GhostCodeView(
                  code: art.sandboxedDocument,
                  language: 'html',
                ),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.verified_user_outlined,
                        size: 14,
                        color: AppColors.success,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'generative_ui.sandbox_summary'.tr(
                            namedArgs: {
                              'kb': (art.html.length / 1024).toStringAsFixed(1),
                            },
                          ),
                          style: const TextStyle(
                            color: AppColors.textDim,
                            fontSize: AppConstants.fontSizeSmall,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (art.resourceUri != null && art.resourceUri!.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      'MCP Resource: ${art.resourceUri}',
                      style: const TextStyle(
                        color: AppColors.textDim,
                        fontSize: AppConstants.fontSizeCaption,
                      ),
                    ),
                  ],
                  if (art.filePath != null && art.filePath!.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      art.filePath!,
                      style: const TextStyle(
                        color: AppColors.textDim,
                        fontSize: AppConstants.fontSizeCaption,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.08),
        border: Border.all(color: AppColors.border, width: 0.5),
        borderRadius: BorderRadius.circular(2),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: AppColors.textDim,
          fontSize: 9.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.5,
        ),
      ),
    );
  }
}
