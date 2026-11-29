import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:easy_localization/easy_localization.dart';
import '../../core/constants.dart';
import '../../providers/gateway_provider.dart';
import '../../providers/stt_provider.dart';

class ChatInputField extends ConsumerStatefulWidget {
  const ChatInputField({
    super.key,
    required this.controller,
    required this.onSend,
    required this.onStop,
    required this.isProcessing,
    this.onImmediateCommand,
  });

  final TextEditingController controller;
  final void Function(String, List<PlatformFile>) onSend;
  final VoidCallback onStop;
  final bool isProcessing;
  final void Function(String command)? onImmediateCommand;

  @override
  ConsumerState<ChatInputField> createState() => _ChatInputFieldState();
}

class _ChatInputFieldState extends ConsumerState<ChatInputField> {
  final List<PlatformFile> _attachments = [];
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

  Future<void> _pickFiles(ModelCapabilities caps) async {
    final List<String> allowedExtensions = [];
    if (caps.supportsPdf) allowedExtensions.add('pdf');
    if (caps.supportsText) {
      allowedExtensions.addAll(['txt', 'md', 'dart', 'py', 'js', 'json']);
    }

    final FileType type =
        (caps.supportsImage || caps.supportsVideo || caps.supportsAudio)
        ? FileType.any
        : FileType.custom;

    try {
      final result = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        type: type,
        allowedExtensions: type == FileType.custom ? allowedExtensions : null,
      );

      if (result != null) {
        setState(() {
          _attachments.addAll(result.files);
        });
      }
    } catch (e) {
      debugPrint('File picker error: $e');
    }
  }

  void _removeAttachment(int index) {
    setState(() {
      _attachments.removeAt(index);
    });
  }

  void _handleSend() {
    if (widget.controller.text.trim().isEmpty && _attachments.isEmpty) return;
    widget.onSend(widget.controller.text, List.from(_attachments));
    setState(() {
      _attachments.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final capsAsync = ref.watch(currentModelCapabilitiesProvider);
    final caps = capsAsync.value ?? ModelCapabilities.textOnly();
    final sttState = ref.watch(sttProvider);

    final filteredCommands = _slashCommands.where((cmd) {
      return _slashFilter.isEmpty ||
          cmd.command.toLowerCase().startsWith(_slashFilter) ||
          _slashFilter == '/';
    }).toList();

    return Container(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_attachments.isNotEmpty)
            Container(
              height: 60,
              padding: const EdgeInsets.only(bottom: 8),
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: _attachments.length,
                itemBuilder: (context, index) {
                  final file = _attachments[index];
                  return Container(
                    margin: const EdgeInsets.only(right: 8),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _getFileIcon(file.extension),
                          size: 16,
                          color: AppColors.textDim,
                        ),
                        const SizedBox(width: 6),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 120),
                          child: Text(
                            file.name,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.white,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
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
                IconButton(
                  onPressed: () => _pickFiles(caps),
                  icon: const Icon(
                    Icons.add_circle_outline_rounded,
                    color: AppColors.textDim,
                  ),
                  tooltip: 'chat.attach_files'.tr(),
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

  IconData _getFileIcon(String? extension) {
    if (extension == null) return Icons.insert_drive_file_outlined;
    switch (extension.toLowerCase()) {
      case 'pdf':
        return Icons.picture_as_pdf_outlined;
      case 'jpg':
      case 'jpeg':
      case 'png':
      case 'gif':
      case 'webp':
        return Icons.image_outlined;
      case 'mp4':
      case 'mov':
      case 'avi':
        return Icons.video_library_outlined;
      case 'mp3':
      case 'wav':
      case 'm4a':
        return Icons.audiotrack_outlined;
      default:
        return Icons.insert_drive_file_outlined;
    }
  }
}
