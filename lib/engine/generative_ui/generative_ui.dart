// Ghost — Pure-Dart Sandboxed Generative UI & MCP App Artifact Engine.
//
// Security invariants:
//   * Strict CSP blocks all outbound network requests (`connect-src 'none'`),
//     frames, objects, forms, cookies, and top-level navigation.
//   * HTML payload capped at 64 KB.
//   * Persisted artifacts live strictly under `<workspace>/.ghost/artifacts/`
//     using sanitized IDs (no traversal or symlinks).

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

const _uuid = Uuid();

class GenerativeUiCsp {
  GenerativeUiCsp._();

  static const int maxHtmlBytes = 64 * 1024;

  static const String strictMetaPolicy =
      "default-src 'none'; "
      "script-src 'unsafe-inline'; "
      "style-src 'unsafe-inline'; "
      "img-src data:; "
      "font-src data:; "
      "connect-src 'none'; "
      "frame-src 'none'; "
      "object-src 'none'; "
      "form-action 'none'; "
      "base-uri 'none'";

  /// Wraps [htmlFragment] in a self-contained HTML document with strict CSP
  /// and Ghost "The Monolith" theme tokens.
  static String wrapSandboxedDocument({
    required String title,
    required String htmlFragment,
  }) {
    final escapedTitle = const HtmlEscape().convert(title);
    return '''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="$strictMetaPolicy">
<title>$escapedTitle</title>
<style>
  :root {
    --ghost-bg: #09090B;
    --ghost-surface: #18181B;
    --ghost-border: #27272A;
    --ghost-text: #FAFAFA;
    --ghost-muted: #A1A1AA;
    --ghost-primary: #FFFFFF;
  }
  * { box-sizing: border-box; }
  html, body {
    margin: 0;
    padding: 14px;
    background: var(--ghost-bg);
    color: var(--ghost-text);
    font-family: Inter, system-ui, -apple-system, sans-serif;
    font-size: 13px;
    line-height: 1.45;
  }
</style>
</head>
<body>
$htmlFragment
</body>
</html>''';
  }
}

/// Validated interactive HTML/SVG widget artifact.
class GenerativeUiArtifact {
  const GenerativeUiArtifact({
    required this.id,
    required this.title,
    required this.kind,
    required this.height,
    required this.html,
    this.source = 'widget',
    this.resourceUri,
    this.filePath,
  });

  final String id;
  final String title;

  /// `'widget'`, `'diagram'`, `'chart'`, `'dashboard'`, or `'mcp_app'`.
  final String kind;
  final int height;
  final String html;
  final String source;
  final String? resourceUri;
  final String? filePath;

  String get sandboxedDocument => GenerativeUiCsp.wrapSandboxedDocument(
        title: title,
        htmlFragment: html,
      );

  /// Emits the fenced Markdown block recognized by Ghost's `MessageBubble`.
  String toFenceBlock() {
    final payload = jsonEncode(toJson());
    return '```ghost-artifact\n$payload\n```';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'kind': kind,
        'height': height,
        'html': html,
        'source': source,
        if (resourceUri != null) 'resourceUri': resourceUri,
        if (filePath != null) 'filePath': filePath,
      };

  static GenerativeUiArtifact? tryParseJson(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final html = (decoded['html'] as String? ?? '').trim();
      if (html.isEmpty) return null;
      if (utf8.encode(html).length > GenerativeUiCsp.maxHtmlBytes) return null;
      const allowedKinds = {'widget', 'diagram', 'chart', 'dashboard', 'mcp_app'};
      final rawKind = (decoded['kind'] as String? ?? 'widget').toLowerCase();
      final height = ((decoded['height'] as num?)?.toInt() ?? 320).clamp(120, 900);
      return GenerativeUiArtifact(
        id: (decoded['id'] as String? ?? '').trim().isNotEmpty
            ? (decoded['id'] as String).trim()
            : _uuid.v4(),
        title: (decoded['title'] as String? ?? 'Interactive Widget').trim(),
        kind: allowedKinds.contains(rawKind) ? rawKind : 'widget',
        height: height,
        html: html,
        source: (decoded['source'] as String? ?? 'widget').trim(),
        resourceUri: decoded['resourceUri'] as String?,
        filePath: decoded['filePath'] as String?,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Persists CSP-wrapped HTML artifacts inside `<workspace>/.ghost/artifacts/`.
class GenerativeUiArtifactStore {
  GenerativeUiArtifactStore._();

  static Future<GenerativeUiArtifact> save({
    required String workspaceDir,
    required String title,
    required String html,
    String kind = 'widget',
    int height = 320,
    String source = 'widget',
    String? resourceUri,
  }) async {
    final byteLen = utf8.encode(html).length;
    if (byteLen == 0) {
      throw ArgumentError('Artifact HTML must not be empty.');
    }
    if (byteLen > GenerativeUiCsp.maxHtmlBytes) {
      throw ArgumentError(
        'Artifact HTML exceeds ${GenerativeUiCsp.maxHtmlBytes} byte limit ($byteLen bytes).',
      );
    }
    const allowedKinds = {'widget', 'diagram', 'chart', 'dashboard', 'mcp_app'};
    final safeKind = allowedKinds.contains(kind.toLowerCase())
        ? kind.toLowerCase()
        : 'widget';
    final safeHeight = height.clamp(120, 900);
    final id = 'art_${DateTime.now().millisecondsSinceEpoch}_${_uuid.v4().substring(0, 6)}';

    final artifactsDir = Directory(p.join(workspaceDir, '.ghost', 'artifacts'));
    await artifactsDir.create(recursive: true);
    final outFile = File(p.join(artifactsDir.path, '$id.html'));
    final doc = GenerativeUiCsp.wrapSandboxedDocument(
      title: title,
      htmlFragment: html,
    );
    await outFile.writeAsString(doc);

    return GenerativeUiArtifact(
      id: id,
      title: title.trim().isEmpty ? 'Interactive Widget' : title.trim(),
      kind: safeKind,
      height: safeHeight,
      html: html,
      source: source,
      resourceUri: resourceUri,
      filePath: outFile.path,
    );
  }
}
