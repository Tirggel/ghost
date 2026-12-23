import 'dart:typed_data';

import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../../engine/agent/attachments/attachment_kind.dart';
import '../../engine/agent/attachments/attachment_limits.dart';
import '../../providers/gateway_provider.dart';
import '../../providers/stt_provider.dart';
import '../utils/image_resize.dart';
import 'app_dialogs.dart';
import 'app_snackbar.dart';

/// What the attach menu currently picks.
enum _AttachMode { document, image, audio, video, any }

class ChatInputField extends ConsumerStatefulWidget {
  const ChatInputField({
    super.key,
    required this.controller,
    required this.onSend,
    required this.onStop,
    required this.isProcessing,
    required this.sessionId,
    this.onImmediateCommand,
  });

  final TextEditingController controller;
  final void Function(String, List<PlatformFile>) onSend;
  final VoidCallback onStop;
  final bool isProcessing;

  /// Chat session whose model capabilities gate the attach menu.
  final String sessionId;
  final void Function(String command)? onImmediateCommand;

  @override
  ConsumerState<ChatInputField> createState() => _ChatInputFieldState();
}

/// A picked attachment with its decoded bytes and classification.
class _PendingAttachment {
  const _PendingAttachment({
    required this.file,
    required this.bytes,
    required this.kind,
    required this.mimeType,
  });

  final PlatformFile file;
  final Uint8List bytes;
  final AttachmentKind kind;
  final String mimeType;

  /// True when the resolved model explicitly cannot process this kind.
  bool blockedFor(ModelCapabilities capabilities) {
    if (!capabilities.isKnown) return false;
    return !capabilities.supportsKind(kind);
  }
}

class _ChatInputFieldState extends ConsumerState<ChatInputField> {
  final List<_PendingAttachment> _attachments = [];
  static const AttachmentProjectionLimits _limits =
      AttachmentProjectionLimits();
  bool _preparing = false;
  bool _showSlashMenu = false;
  String _slashFilter = '';

  static const _slashCommands = [
    (
      command: '/plan',
      titleKey: 'chat.slash_commands.plan_title',
      descKey: 'chat.slash_commands.plan_desc',
      icon: Icons.playlist_add_check_rounded,
      color: Colors.lightBlueAccent,
      badgeKey: '',
      isImmediate: false,
    ),
    (
      command: '/goal',
      titleKey: 'chat.slash_commands.goal_title',
      descKey: 'chat.slash_commands.goal_desc',
      icon: Icons.track_changes_rounded,
      color: Colors.amber,
      badgeKey: '',
      isImmediate: false,
    ),
    (
      command: '/boost',
      titleKey: 'chat.slash_commands.boost_title',
      descKey: 'chat.slash_commands.boost_desc',
      icon: Icons.bolt_rounded,
      color: Colors.amberAccent,
      badgeKey: '',
      isImmediate: false,
    ),
    (
      command: '/grill-me',
      titleKey: 'chat.slash_commands.grill_me_title',
      descKey: 'chat.slash_commands.grill_me_desc',
      icon: Icons.question_answer_outlined,
      color: Colors.cyanAccent,
      badgeKey: 'chat.slash_commands.read_only_badge',
      isImmediate: false,
    ),
    (
      command: '/swarm',
      titleKey: 'chat.slash_commands.swarm_title',
      descKey: 'chat.slash_commands.swarm_desc',
      icon: Icons.hub_outlined,
      color: Colors.tealAccent,
      badgeKey: '',
      isImmediate: false,
    ),
    (
      command: '/swarm board',
      titleKey: 'chat.slash_commands.swarm_board_title',
      descKey: 'chat.slash_commands.swarm_board_desc',
      icon: Icons.dashboard_customize_outlined,
      color: Colors.tealAccent,
      badgeKey: 'chat.slash_commands.swarm_board_badge',
      isImmediate: true,
    ),
    (
      command: '/teamwork',
      titleKey: 'chat.slash_commands.teamwork_title',
      descKey: 'chat.slash_commands.teamwork_desc',
      icon: Icons.groups_outlined,
      color: Colors.indigoAccent,
      badgeKey: '',
      isImmediate: false,
    ),
    (
      command: '/agents',
      titleKey: 'chat.slash_commands.agents_title',
      descKey: 'chat.slash_commands.agents_desc',
      icon: Icons.smart_toy_outlined,
      color: AppColors.textMain,
      badgeKey: 'chat.slash_commands.ui_badge',
      isImmediate: true,
    ),
    (
      command: '/browser',
      titleKey: 'chat.slash_commands.browser_title',
      descKey: 'chat.slash_commands.browser_desc',
      icon: Icons.language_rounded,
      color: Colors.lightGreenAccent,
      badgeKey: '',
      isImmediate: false,
    ),
    (
      command: '/automation',
      titleKey: 'chat.slash_commands.automation_title',
      descKey: 'chat.slash_commands.automation_desc',
      icon: Icons.schedule_outlined,
      color: Colors.orangeAccent,
      badgeKey: '',
      isImmediate: false,
    ),
    (
      command: '/review',
      titleKey: 'chat.slash_commands.review_title',
      descKey: 'chat.slash_commands.review_desc',
      icon: Icons.fact_check_outlined,
      color: AppColors.success,
      badgeKey: 'chat.slash_commands.read_only_badge',
      isImmediate: false,
    ),
    (
      command: '/fix',
      titleKey: 'chat.slash_commands.fix_title',
      descKey: 'chat.slash_commands.fix_desc',
      icon: Icons.build_circle_outlined,
      color: AppColors.warning,
      badgeKey: '',
      isImmediate: false,
    ),
    (
      command: '/think',
      titleKey: 'chat.slash_commands.think_title',
      descKey: 'chat.slash_commands.think_desc',
      icon: Icons.psychology_outlined,
      color: AppColors.textMain,
      badgeKey: 'chat.slash_commands.read_only_badge',
      isImmediate: false,
    ),
  ];

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onTextChanged);
  }

  @override
  void didUpdateWidget(covariant ChatInputField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onTextChanged);
      widget.controller.addListener(_onTextChanged);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onTextChanged);
    super.dispose();
  }

  void _onTextChanged() {
    final text = widget.controller.text;
    final lower = text.toLowerCase();
    final allowSpaceForSubcommand =
        lower.startsWith('/swarm ') && !lower.startsWith('/swarm board ');
    if (text.startsWith('/') &&
        !text.contains('\n') &&
        (!text.contains(' ') || allowSpaceForSubcommand)) {
      if (!_showSlashMenu || _slashFilter != lower) {
        setState(() {
          _showSlashMenu = true;
          _slashFilter = lower;
        });
      }
    } else {
      if (_showSlashMenu) {
        setState(() {
          _showSlashMenu = false;
          _slashFilter = '';
        });
      }
    }
  }

  void _selectSlashCommand(String cmd, {bool isImmediate = false}) {
    if (isImmediate && widget.onImmediateCommand != null) {
      widget.controller.clear();
      setState(() {
        _showSlashMenu = false;
        _slashFilter = '';
      });
      widget.onImmediateCommand!(cmd);
      return;
    }
    widget.controller.text = '$cmd ';
    widget.controller.selection = TextSelection.fromPosition(
      TextPosition(offset: widget.controller.text.length),
    );
    setState(() {
      _showSlashMenu = false;
    });
  }

  void _toggleListening() {
    final sttState = ref.read(sttProvider);
    if (!sttState.isRecording &&
        !sttState.isDownloading &&
        !sttState.isTranscribing) {
      widget.controller.clear();
    }

    ref.read(sttProvider.notifier).toggleRecording((text) {
      if (text.isNotEmpty) {
        final currentText = widget.controller.text;
        widget.controller.text = currentText.isEmpty
            ? text
            : '$currentText $text';
      }
    });
  }

  /// Extensions offered by the "document" picker: everything Ghost can turn
  /// into prompt text, plus PDF.
  static List<String> get _documentExtensions {
    final extensions = <String>{'pdf', ...AttachmentTypes.textExtensions};
    final list = extensions.toList()..sort();
    return list;
  }

  Future<Uint8List?> _bytesOf(PlatformFile file) async {
    if (file.bytes != null) return file.bytes;
    if (kIsWeb) return null;
    try {
      return await file.xFile.readAsBytes();
    } catch (e) {
      debugPrint('Could not read attachment bytes: $e');
      return null;
    }
  }

  Future<void> _pickAttachments(
    _AttachMode mode,
    ModelCapabilityInfo capabilities,
  ) async {
    try {
      final result = await FilePicker.pickFiles(
        allowMultiple: true,
        // Desktop pickers return only a path, so the bytes are read through
        // PlatformFile.xFile after a size pre-check (see _addPickedFiles). On
        // web the blob has to be materialized by the picker itself.
        withData: kIsWeb,
        type: switch (mode) {
          _AttachMode.document => FileType.custom,
          _AttachMode.image => FileType.image,
          _AttachMode.audio => FileType.audio,
          _AttachMode.video => FileType.video,
          _AttachMode.any => FileType.any,
        },
        allowedExtensions:
            mode == _AttachMode.document ? _documentExtensions : null,
      );
      if (result == null) return;
      await _addPickedFiles(result.files, capabilities);
    } catch (e) {
      debugPrint('File picker error: $e');
      if (mounted) {
        AppSnackBar.showError(
          context,
          'chat.attachments.pick_failed'.tr(namedArgs: {'error': '$e'}),
        );
      }
    }
  }

  Future<void> _addPickedFiles(
    List<PlatformFile> files,
    ModelCapabilityInfo capabilities,
  ) async {
    setState(() => _preparing = true);
    final added = <_PendingAttachment>[];
    final rejected = <String>[];

    for (final file in files) {
      // Never read a huge file into memory just to reject it afterwards.
      final preliminaryKind = AttachmentTypes.classify(name: file.name);
      final preliminaryLimit = preliminaryKind == AttachmentKind.image
          ? _limits.maxImageBytes
          : _limits.maxBinaryBytes;
      if (file.size > preliminaryLimit) {
        rejected.add(
          '${file.name} (${AttachmentProjectionLimits.formatBytes(file.size)}'
          ' > ${AttachmentProjectionLimits.formatBytes(preliminaryLimit)})',
        );
        continue;
      }
      final bytes = await _bytesOf(file);
      if (bytes == null || bytes.isEmpty) {
        rejected.add('${file.name} (${'chat.attachments.unreadable'.tr()})');
        continue;
      }
      var preparedBytes = bytes;
      var kind = AttachmentTypes.classify(
        name: file.name,
        bytes: bytes,
      );
      var mimeType = AttachmentTypes.resolveMimeType(
        name: file.name,
        bytes: bytes,
      );
      if (kind == AttachmentKind.image) {
        // Large raster images are downscaled before they enter the session
        // history (base64) or the provider request.
        final prepared = await prepareImageForUpload(preparedBytes, mimeType);
        preparedBytes = prepared.$1;
        mimeType = prepared.$2;
        kind = AttachmentTypes.classify(
          name: file.name,
          mimeType: mimeType,
          bytes: preparedBytes,
        );
      }
      final limit = kind == AttachmentKind.image
          ? _limits.maxImageBytes
          : _limits.maxBinaryBytes;
      if (preparedBytes.length > limit) {
        rejected.add(
          '${file.name} (${AttachmentProjectionLimits.formatBytes(preparedBytes.length)}'
          ' > ${AttachmentProjectionLimits.formatBytes(limit)})',
        );
        continue;
      }
      added.add(
        _PendingAttachment(
          file: PlatformFile(
            name: file.name,
            size: preparedBytes.length,
            bytes: preparedBytes,
            path: file.path,
          ),
          bytes: preparedBytes,
          kind: kind,
          mimeType: mimeType,
        ),
      );
    }

    if (!mounted) return;
    setState(() {
      _preparing = false;
      _attachments.addAll(added);
    });

    if (rejected.isNotEmpty && mounted) {
      AppSnackBar.showError(
        context,
        'chat.attachments.skipped'.tr(namedArgs: {'files': rejected.join('\n')}),
      );
    }

    // Known-unsupported modalities may be attached (the user might want to
    // switch models), but say so immediately instead of at send time.
    final blocked = added.where((a) => a.blockedFor(capabilities.capabilities));
    if (blocked.isNotEmpty && mounted) {
      AppSnackBar.showError(
        context,
        'chat.attachments.blocked_hint'.tr(
          namedArgs: {
            'files': blocked.map((a) => a.file.name).join(', '),
            'model': _modelLabel(),
          },
        ),
      );
    }
  }

  void _removeAttachment(int index) {
    setState(() {
      _attachments.removeAt(index);
    });
  }

  String _modelLabel() {
    final target = ref.read(sessionTargetProvider(widget.sessionId));
    return target.model ?? '?';
  }

  Future<void> _handleSend() async {
    if (widget.controller.text.trim().isEmpty && _attachments.isEmpty) return;

    // Wait for the (cached) capability lookup instead of treating a pending
    // lookup as "unknown" and asking for confirmation on every first send.
    final capabilityInfo = await ref
        .read(sessionModelCapabilitiesProvider(widget.sessionId).future);
    final capabilities = capabilityInfo.capabilities;
    if (!mounted) return;

    var attachments = List<_PendingAttachment>.from(_attachments);

    final totalBytes =
        attachments.fold<int>(0, (sum, attachment) => sum + attachment.bytes.length);
    if (totalBytes > _limits.maxMessageBytes) {
      AppSnackBar.showError(
        context,
        'chat.attachments.total_too_large'.tr(
          namedArgs: {
            'limit': AttachmentProjectionLimits.formatBytes(
              _limits.maxMessageBytes,
            ),
          },
        ),
      );
      return;
    }

    final imageCount = attachments
        .where((attachment) => attachment.kind == AttachmentKind.image)
        .length;
    if (imageCount > _limits.maxImagesPerMessage) {
      AppSnackBar.showError(
        context,
        'chat.attachments.too_many_images'.tr(
          namedArgs: {'limit': '${_limits.maxImagesPerMessage}'},
        ),
      );
      return;
    }

    if (!capabilities.isKnown && attachments.isNotEmpty) {
      final proceed = await AppAlertDialog.showConfirmation(
        context: context,
        title: 'chat.attachments.unknown_title'.tr(),
        content: 'chat.attachments.unknown_body'.tr(
          namedArgs: {
            'model': _modelLabel(),
            'files': attachments.map((a) => '• ${a.file.name}').join('\n'),
          },
        ),
        confirmLabel: 'chat.attachments.send_anyway'.tr(),
        cancelLabel: 'common.cancel'.tr(),
      );
      if (proceed != true) return;
    }

    final blocked =
        attachments.where((a) => a.blockedFor(capabilities)).toList();
    if (blocked.isNotEmpty) {
      final proceed = await AppAlertDialog.showConfirmation(
        context: context,
        title: 'chat.attachments.unsupported_title'.tr(),
        content: 'chat.attachments.unsupported_body'.tr(
          namedArgs: {
            'model': _modelLabel(),
            'files': blocked.map((a) => '• ${a.file.name}').join('\n'),
          },
        ),
        confirmLabel: 'chat.attachments.remove_and_send'.tr(),
        cancelLabel: 'common.cancel'.tr(),
        isDestructive: true,
      );
      if (proceed != true) return;
      attachments = attachments
          .where((a) => !a.blockedFor(capabilities))
          .toList();
    }

    final text = widget.controller.text;
    if (attachments.isEmpty && text.trim().isEmpty) {
      setState(() => _attachments.clear());
      return;
    }

    final files = attachments
        .map(
          (a) => PlatformFile(
            name: a.file.name,
            size: a.bytes.length,
            bytes: a.bytes,
            path: a.file.path,
          ),
        )
        .toList();

    setState(() => _attachments.clear());
    widget.onSend(text, files);
  }

  List<PopupMenuEntry<_AttachMode>> _attachMenuItems(
    ModelCapabilityInfo capabilityInfo,
  ) {
    final capabilities = capabilityInfo.capabilities;
    final model = _modelLabel();

    PopupMenuItem<_AttachMode> item({
      required _AttachMode mode,
      required IconData icon,
      required String labelKey,
      required bool supported,
    }) {
      final enabled = supported || !capabilities.isKnown;
      final hintKey = enabled && !supported
          ? 'chat.attachments.menu_unknown'
          : (!enabled ? 'chat.attachments.menu_unsupported' : null);
      return PopupMenuItem<_AttachMode>(
        value: mode,
        enabled: enabled,
        height: hintKey == null ? 44 : 58,
        child: Row(
          children: [
            Icon(
              icon,
              size: 18,
              color: enabled ? AppColors.textMain : AppColors.textDim,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    labelKey.tr(),
                    style: TextStyle(
                      fontSize: 13,
                      color: enabled ? AppColors.white : AppColors.textDim,
                    ),
                  ),
                  if (hintKey != null)
                    Text(
                      hintKey.tr(namedArgs: {'model': model}),
                      style: const TextStyle(
                        fontSize: 10.5,
                        color: AppColors.textDim,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return [
      item(
        mode: _AttachMode.document,
        icon: Icons.description_outlined,
        labelKey: 'chat.attachments.menu_document',
        supported: true,
      ),
      item(
        mode: _AttachMode.image,
        icon: Icons.image_outlined,
        labelKey: 'chat.attachments.menu_image',
        supported: capabilities.supportsImage,
      ),
      item(
        mode: _AttachMode.audio,
        icon: Icons.audiotrack_outlined,
        labelKey: 'chat.attachments.menu_audio',
        supported: capabilities.supportsAudio,
      ),
      item(
        mode: _AttachMode.video,
        icon: Icons.video_library_outlined,
        labelKey: 'chat.attachments.menu_video',
        supported: capabilities.supportsVideo,
      ),
      const PopupMenuDivider(),
      item(
        mode: _AttachMode.any,
        icon: Icons.attach_file_rounded,
        labelKey: 'chat.attachments.menu_any',
        supported: true,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final capsAsync = ref.watch(sessionModelCapabilitiesProvider(widget.sessionId));
    final capabilityInfo =
        capsAsync.value ?? ModelCapabilityInfo.unknown('capabilities loading');
    final capabilities = capabilityInfo.capabilities;
    final modelLabel =
        ref.watch(sessionTargetProvider(widget.sessionId)).model ?? '?';
    final sttState = ref.watch(sttProvider);

    final filteredCommands = _slashCommands.where((cmd) {
      return _slashFilter.isEmpty ||
          cmd.command.toLowerCase().startsWith(_slashFilter) ||
          _slashFilter == '/';
    }).toList();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_attachments.isNotEmpty)
            Container(
              height: 72,
              padding: const EdgeInsets.only(bottom: 8),
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: _attachments.length,
                itemBuilder: (context, index) {
                  final attachment = _attachments[index];
                  final blocked = attachment.blockedFor(capabilities);
                  return Container(
                    margin: const EdgeInsets.only(right: 8),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: blocked
                            ? AppConstants.iconColorError
                            : AppColors.border,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _AttachmentThumb(attachment: attachment),
                        const SizedBox(width: 8),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 140),
                              child: Text(
                                attachment.file.name,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppColors.white,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Text(
                              AttachmentProjectionLimits.formatBytes(
                                attachment.bytes.length,
                              ),
                              style: const TextStyle(
                                fontSize: 10,
                                color: AppColors.textDim,
                              ),
                            ),
                          ],
                        ),
                        if (blocked) ...[
                          const SizedBox(width: 6),
                          Tooltip(
                            message: 'chat.attachments.blocked_chip'.tr(
                              namedArgs: {'model': modelLabel},
                            ),
                            child: const Icon(
                              Icons.warning_amber_rounded,
                              size: 16,
                              color: AppConstants.iconColorError,
                            ),
                          ),
                        ],
                        const SizedBox(width: 4),
                        InkWell(
                          onTap: () => _removeAttachment(index),
                          child: const Icon(
                            Icons.close,
                            size: 14,
                            color: AppColors.textDim,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          if (_showSlashMenu && filteredCommands.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppConstants.borderRadiusLarge),
                border: Border.all(color: AppColors.border),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.3),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppConstants.borderRadiusLarge),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 320),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
                          child: Text(
                            'chat.slash_commands.section_header'.tr().toUpperCase(),
                            style: const TextStyle(
                              color: AppColors.textDim,
                              fontSize: AppConstants.fontSizeLabelTiny,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.8,
                            ),
                          ),
                        ),
                        ...filteredCommands.map((cmd) {
                          return InkWell(
                            onTap: () => _selectSlashCommand(
                              cmd.command,
                              isImmediate: cmd.isImmediate,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(6),
                                    decoration: BoxDecoration(
                                      color: cmd.color.withValues(alpha: 0.15),
                                      borderRadius: BorderRadius.circular(
                                        AppConstants.borderRadiusLarge,
                                      ),
                                    ),
                                    child: Icon(cmd.icon, size: 18, color: cmd.color),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                cmd.titleKey.tr(),
                                                style: const TextStyle(
                                                  color: AppColors.white,
                                                  fontWeight: FontWeight.w600,
                                                  fontSize: AppConstants.fontSizeBody,
                                                ),
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            if (cmd.badgeKey.isNotEmpty) ...[
                                              const SizedBox(width: 8),
                                              Container(
                                                padding: const EdgeInsets.symmetric(
                                                  horizontal: 6,
                                                  vertical: 2,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: AppColors.surfaceLight,
                                                  border: Border.all(
                                                    color: AppColors.border,
                                                    width: 0.5,
                                                  ),
                                                ),
                                                child: Text(
                                                  cmd.badgeKey.tr(),
                                                  style: const TextStyle(
                                                    color: AppColors.textDim,
                                                    fontSize: 9,
                                                    fontWeight: FontWeight.w900,
                                                    letterSpacing: 0.6,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          cmd.descKey.tr(),
                                          style: const TextStyle(
                                            color: AppColors.textDim,
                                            fontSize: 11,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(
                AppConstants.buttonBorderRadius,
              ),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              children: [
                if (_preparing)
                  const Padding(
                    padding: EdgeInsets.all(12.0),
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppConstants.iconColorPrimary,
                      ),
                    ),
                  )
                else
                  PopupMenuButton<_AttachMode>(
                    tooltip: 'chat.attach_files'.tr(),
                    icon: const Icon(
                      Icons.add_circle_outline_rounded,
                      color: AppColors.textDim,
                    ),
                    onSelected: (mode) =>
                        _pickAttachments(mode, capabilityInfo),
                    itemBuilder: (context) => _attachMenuItems(capabilityInfo),
                  ),
                Expanded(
                  child: TextField(
                    controller: widget.controller,
                    style: const TextStyle(color: AppColors.white),
                    decoration: InputDecoration(
                      hintText: 'chat.type_message'.tr(),
                      hintStyle: const TextStyle(color: AppColors.textDim),
                      border: InputBorder.none,
                    ),
                    onSubmitted: (_) => _handleSend(),
                  ),
                ),
                if (sttState.isDownloading)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12.0),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          sttState.downloadProgress >= 1.0
                              ? 'Entpacke Modell...'
                              : 'Lade Modell... ${(sttState.downloadProgress * 100).toInt()}%',
                          style: const TextStyle(
                            color: AppConstants.iconColorPrimary,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(width: 12),
                        SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            value:
                                sttState.downloadProgress > 0 &&
                                    sttState.downloadProgress < 1.0
                                ? sttState.downloadProgress
                                : null,
                            strokeWidth: 2,
                            color: AppConstants.iconColorPrimary,
                          ),
                        ),
                      ],
                    ),
                  )
                else if (sttState.isTranscribing)
                  const Padding(
                    padding: EdgeInsets.all(12.0),
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppConstants.iconColorPrimary,
                      ),
                    ),
                  )
                else
                  IconButton(
                    onPressed: _toggleListening,
                    icon: Icon(
                      sttState.isRecording ? Icons.mic : Icons.mic_none,
                      color: sttState.isRecording
                          ? AppConstants.iconColorError
                          : AppColors.textDim,
                    ),
                    tooltip: 'Mic',
                  ),
                if (widget.isProcessing)
                  IconButton(
                    onPressed: widget.onStop,
                    icon: const Icon(
                      Icons.stop_circle_rounded,
                      color: AppConstants.iconColorError,
                      size: AppConstants.iconSizeExtraLarge,
                    ),
                    tooltip: 'common.stop'.tr(),
                  )
                else
                  IconButton(
                    onPressed: _handleSend,
                    icon: const Icon(
                      Icons.send_rounded,
                      color: AppConstants.iconColorPrimary,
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

/// Small preview of a pending attachment: image thumbnail or kind icon.
class _AttachmentThumb extends StatelessWidget {
  const _AttachmentThumb({required this.attachment});

  final _PendingAttachment attachment;

  @override
  Widget build(BuildContext context) {
    if (attachment.kind == AttachmentKind.image) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Image.memory(
          attachment.bytes,
          width: 40,
          height: 40,
          fit: BoxFit.cover,
          errorBuilder: (context, error, stackTrace) => Icon(
            _iconForKind(attachment.kind),
            size: 18,
            color: AppColors.textDim,
          ),
        ),
      );
    }
    return Icon(
      _iconForKind(attachment.kind),
      size: 18,
      color: AppColors.textDim,
    );
  }
}

IconData _iconForKind(AttachmentKind kind) {
  switch (kind) {
    case AttachmentKind.image:
      return Icons.image_outlined;
    case AttachmentKind.audio:
      return Icons.audiotrack_outlined;
    case AttachmentKind.video:
      return Icons.video_library_outlined;
    case AttachmentKind.pdf:
      return Icons.picture_as_pdf_outlined;
    case AttachmentKind.text:
      return Icons.description_outlined;
    case AttachmentKind.other:
      return Icons.insert_drive_file_outlined;
  }
}
