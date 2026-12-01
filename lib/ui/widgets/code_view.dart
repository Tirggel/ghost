// Ghost — in-app code rendering/editing widgets.
//
// Why this exists instead of `flutter_code_editor`:
// Ghost's UI is built on `package:material_ui` (the current home of the
// Material library). `flutter_code_editor` still imports
// `package:flutter/material.dart`, which is a *separate copy* of the library:
// its `Material`, `Theme` and `TextField` classes are different types than the
// ones from `material_ui`. The CodeField's TextField therefore never found a
// `Material` ancestor and threw "No Material widget found".
//
// These widgets cover the two capabilities we actually used: a read-only,
// syntax-highlighted code block (chat) and a monospace markdown editor
// (skill / design-system dialogs) — implemented natively on material_ui.

import 'package:material_ui/material_ui.dart';
import 'package:flutter_highlight/themes/dracula.dart';
import 'package:highlight/highlight.dart' show Node, highlight;

import '../../core/constants.dart';

/// Dracula's root background — also what the chat code block painted before.
const Color codeBackground = Color(0xFF282A36);

/// Dracula's root foreground, used as the base style for all code.
const Color codeForeground = Color(0xFFF8F8F2);

const TextStyle codeTextStyle = TextStyle(
  fontFamily: 'monospace',
  fontSize: 13,
  height: 1.5,
  color: codeForeground,
);

/// Maps a Markdown fence label (`py`, `sh`, `c++`, …) to a language name
/// registered by `package:highlight`. Unknown labels fall back to plaintext.
const Map<String, String> _languageAliases = {
  'py': 'python',
  'python3': 'python',
  'js': 'javascript',
  'node': 'javascript',
  'ts': 'typescript',
  'tsx': 'typescript',
  'jsx': 'javascript',
  'sh': 'bash',
  'shell': 'bash',
  'zsh': 'bash',
  'console': 'bash',
  'html': 'xml',
  'svg': 'xml',
  'yml': 'yaml',
  'md': 'markdown',
  'rs': 'rust',
  'c++': 'cpp',
  'c': 'cpp',
  'cs': 'csharp',
  'c#': 'csharp',
  'kt': 'kotlin',
  'rb': 'ruby',
  'ps1': 'powershell',
  'ps': 'powershell',
  'objc': 'objectivec',
  'toml': 'ini',
  'conf': 'ini',
  'dockerfile': 'dockerfile',
  'text': 'plaintext',
  'txt': 'plaintext',
  'plain': 'plaintext',
  'plaintext': 'plaintext',
};

/// Resolves the language name passed to `highlight.parse`.
String codeLanguageFor(String? label) {
  final key = (label ?? '').trim().toLowerCase();
  if (key.isEmpty) return 'plaintext';
  return _languageAliases[key] ?? key;
}

/// Builds the highlighted spans for [code].
List<InlineSpan> _highlightSpans(String code, String language) {
  // `Text` renders tabs unpredictably; expand them like most editors do.
  final source = code.replaceAll('\t', '    ');
  final List<Node> nodes;
  try {
    nodes = highlight.parse(source, language: language).nodes ?? const [];
  } catch (_) {
    // Never let a malformed snippet take down a chat message.
    return [TextSpan(text: source)];
  }

  void append(List<Node> input, List<InlineSpan> target) {
    for (final node in input) {
      final style = node.className == null
          ? null
          : draculaTheme[node.className!];
      if (node.value != null) {
        target.add(TextSpan(text: node.value, style: style));
      } else if (node.children != null) {
        final children = <InlineSpan>[];
        append(node.children!, children);
        target.add(TextSpan(style: style, children: children));
      }
    }
  }

  final spans = <InlineSpan>[];
  append(nodes, spans);
  return spans;
}

/// Read-only, syntax-highlighted code block.
///
/// The text is a plain [Text] (not a [TextField]), so it lays out at its
/// natural width and scrolls horizontally instead of wrapping. Selection is
/// handled by the enclosing [SelectionArea] of the chat list.
class GhostCodeView extends StatefulWidget {
  const GhostCodeView({
    super.key,
    required this.code,
    this.language,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
  });

  final String code;
  final String? language;
  final EdgeInsets padding;

  @override
  State<GhostCodeView> createState() => _GhostCodeViewState();
}

class _GhostCodeViewState extends State<GhostCodeView> {
  late List<InlineSpan> _spans;

  @override
  void initState() {
    super.initState();
    _rebuildSpans();
  }

  @override
  void didUpdateWidget(GhostCodeView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.code != widget.code ||
        oldWidget.language != widget.language) {
      _rebuildSpans();
    }
  }

  void _rebuildSpans() {
    final code = widget.code.trimRight();
    _spans = _highlightSpans(code, codeLanguageFor(widget.language));
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: codeBackground,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: widget.padding,
        child: Text.rich(TextSpan(style: codeTextStyle, children: _spans)),
      ),
    );
  }
}

/// Monospace text editor used for markdown/skill/design-system content.
class GhostCodeEditor extends StatelessWidget {
  const GhostCodeEditor({
    super.key,
    required this.controller,
    this.expands = false,
    this.readOnly = false,
    this.focusNode,
    this.onChanged,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
  });

  final TextEditingController controller;
  final bool expands;
  final bool readOnly;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: codeBackground,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(AppConstants.borderRadiusSmall),
      ),
      padding: padding,
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        readOnly: readOnly,
        expands: expands,
        minLines: expands ? null : 10,
        maxLines: null,
        textAlignVertical: TextAlignVertical.top,
        keyboardType: TextInputType.multiline,
        cursorColor: codeForeground,
        style: codeTextStyle,
        onChanged: onChanged,
        scrollPadding: EdgeInsets.zero,
        decoration: const InputDecoration(
          isCollapsed: true,
          border: InputBorder.none,
          contentPadding: EdgeInsets.zero,
        ),
      ),
    );
  }
}
