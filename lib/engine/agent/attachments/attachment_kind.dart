// Ghost — Attachment classification (pure Dart).
//
// One vocabulary for the engine, the Flutter UI and the headless CLI: an
// attachment is an image, audio, video, PDF, plain text or "other". The
// classification uses the declared MIME type, the file extension and — when
// both are missing or generic — the magic bytes.
//
// No Flutter imports here: `bin/ghost_acp.dart` must stay headless.

import 'dart:convert';
import 'dart:typed_data';

import '../../models/model_capabilities.dart';

export '../../models/model_capabilities.dart'
    show AttachmentKind, AttachmentKindInfo, ModelCapabilitiesAttachmentSupport;

/// MIME/kind resolution for attachments.
class AttachmentTypes {
  const AttachmentTypes._();

  static const Map<String, String> _extensionMime = {
    // documents
    'pdf': 'application/pdf',
    'txt': 'text/plain',
    'text': 'text/plain',
    'md': 'text/markdown',
    'markdown': 'text/markdown',
    'rst': 'text/plain',
    'csv': 'text/csv',
    'tsv': 'text/tab-separated-values',
    // images
    'png': 'image/png',
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'gif': 'image/gif',
    'webp': 'image/webp',
    'bmp': 'image/bmp',
    'tif': 'image/tiff',
    'tiff': 'image/tiff',
    'heic': 'image/heic',
    'heif': 'image/heif',
    'avif': 'image/avif',
    'svg': 'image/svg+xml',
    // audio
    'mp3': 'audio/mpeg',
    'wav': 'audio/wav',
    'm4a': 'audio/mp4',
    'aac': 'audio/aac',
    'ogg': 'audio/ogg',
    'oga': 'audio/ogg',
    'opus': 'audio/opus',
    'flac': 'audio/flac',
    'weba': 'audio/webm',
    'mid': 'audio/midi',
    'midi': 'audio/midi',
    // video
    'mp4': 'video/mp4',
    'm4v': 'video/mp4',
    'mov': 'video/quicktime',
    'webm': 'video/webm',
    'mkv': 'video/x-matroska',
    'avi': 'video/x-msvideo',
    'wmv': 'video/x-ms-wmv',
    'flv': 'video/x-flv',
    'mpeg': 'video/mpeg',
    'mpg': 'video/mpeg',
    '3gp': 'video/3gpp',
    // archives / office documents we cannot send
    'zip': 'application/zip',
    'gz': 'application/gzip',
    'tar': 'application/x-tar',
    'doc': 'application/msword',
    'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'xls': 'application/vnd.ms-excel',
    'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'ppt': 'application/vnd.ms-powerpoint',
    'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  };

  /// Extensions that are always treated as readable text.
  static const Set<String> textExtensions = {
    'txt',
    'text',
    'md',
    'markdown',
    'rst',
    'log',
    'csv',
    'tsv',
    'json',
    'jsonl',
    'ndjson',
    'yaml',
    'yml',
    'toml',
    'ini',
    'cfg',
    'conf',
    'properties',
    'env',
    'xml',
    'html',
    'htm',
    'css',
    'scss',
    'less',
    'js',
    'mjs',
    'cjs',
    'jsx',
    'ts',
    'tsx',
    'dart',
    'py',
    'rb',
    'go',
    'rs',
    'java',
    'kt',
    'kts',
    'c',
    'h',
    'cc',
    'cpp',
    'hpp',
    'cs',
    'php',
    'swift',
    'sh',
    'bash',
    'zsh',
    'fish',
    'ps1',
    'bat',
    'cmd',
    'sql',
    'graphql',
    'gql',
    'tex',
    'lua',
    'pl',
    'r',
    'ex',
    'exs',
    'vue',
    'svelte',
    'astro',
    'diff',
    'patch',
    'gradle',
    'svg',
  };

  /// Lowercase extension of [name] (no dot), or an empty string.
  static String extensionOf(String name) {
    final dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length - 1) return '';
    return name.substring(dot + 1).toLowerCase();
  }

  /// Best-effort MIME type from declared value, extension and magic bytes.
  static String resolveMimeType({
    required String name,
    String? declaredMimeType,
    List<int>? bytes,
  }) {
    final declared = _normalizeMime(declaredMimeType);
    if (declared != null) return declared;

    final byExtension = _extensionMime[extensionOf(name)];
    if (byExtension != null) return byExtension;

    final sniffed = sniffMime(bytes);
    if (sniffed != null) return sniffed;

    return 'application/octet-stream';
  }

  /// Classifies an attachment for the request pipeline.
  static AttachmentKind classify({
    required String name,
    String? mimeType,
    List<int>? bytes,
  }) {
    final mime = resolveMimeType(
      name: name,
      declaredMimeType: mimeType,
      bytes: bytes,
    );
    final extension = extensionOf(name);

    // SVG is XML text — a text-only model can read it, a vision model usually
    // cannot decode it.
    if (mime == 'image/svg+xml') return AttachmentKind.text;

    if (isTextualMime(mime) || textExtensions.contains(extension)) {
      return AttachmentKind.text;
    }
    if (mime.startsWith('image/')) return AttachmentKind.image;
    if (mime.startsWith('audio/')) return AttachmentKind.audio;
    if (mime.startsWith('video/')) return AttachmentKind.video;
    if (mime == 'application/pdf') return AttachmentKind.pdf;
    return AttachmentKind.other;
  }

  /// True when [mime] can be embedded into a prompt as plain text.
  static bool isTextualMime(String mime) {
    final lower = mime.toLowerCase();
    if (lower.startsWith('text/')) return true;
    switch (lower) {
      case 'application/json':
      case 'application/ld+json':
      case 'application/xml':
      case 'application/xhtml+xml':
      case 'application/yaml':
      case 'application/x-yaml':
      case 'application/toml':
      case 'application/javascript':
      case 'application/x-javascript':
      case 'application/sql':
      case 'application/graphql':
      case 'application/x-sh':
      case 'application/x-httpd-php':
        return true;
    }
    return false;
  }

  /// Detects common binary formats from magic bytes.
  static String? sniffMime(List<int>? bytes) {
    if (bytes == null || bytes.isEmpty) return null;
    final data = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);

    bool matches(int offset, List<int> signature) {
      if (data.length < offset + signature.length) return false;
      for (var i = 0; i < signature.length; i++) {
        if (data[offset + i] != signature[i]) return false;
      }
      return true;
    }

    bool ascii(int offset, String text) => matches(offset, utf8.encode(text));

    if (ascii(0, '%PDF-')) return 'application/pdf';
    if (matches(0, const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) {
      return 'image/png';
    }
    if (matches(0, const [0xFF, 0xD8, 0xFF])) return 'image/jpeg';
    if (ascii(0, 'GIF87a') || ascii(0, 'GIF89a')) return 'image/gif';
    if (matches(0, const [0x42, 0x4D])) return 'image/bmp';
    if (matches(0, const [0x1A, 0x45, 0xDF, 0xA3])) return 'video/x-matroska';

    if (ascii(0, 'RIFF')) {
      if (ascii(8, 'WEBP')) return 'image/webp';
      if (ascii(8, 'WAVE')) return 'audio/wav';
      if (ascii(8, 'AVI ')) return 'video/x-msvideo';
    }

    if (ascii(0, 'ID3')) return 'audio/mpeg';
    if (matches(0, const [0xFF, 0xFB]) ||
        matches(0, const [0xFF, 0xF3]) ||
        matches(0, const [0xFF, 0xF2])) {
      return 'audio/mpeg';
    }
    if (ascii(0, 'fLaC')) return 'audio/flac';
    if (ascii(0, 'OggS')) return 'audio/ogg';
    if (ascii(0, 'MThd')) return 'audio/midi';

    if (data.length >= 12 && ascii(4, 'ftyp')) {
      final brand = String.fromCharCodes(data.sublist(8, 12));
      switch (brand) {
        case 'qt  ':
          return 'video/quicktime';
        case 'M4A ':
        case 'M4B ':
          return 'audio/mp4';
        case 'heic':
        case 'heix':
        case 'mif1':
          return 'image/heic';
        case 'avif':
          return 'image/avif';
        default:
          return 'video/mp4';
      }
    }

    if (matches(0, const [0x50, 0x4B, 0x03, 0x04])) return 'application/zip';
    if (matches(0, const [0x1F, 0x8B])) return 'application/gzip';

    // Small, conservative SVG sniff for files without an extension.
    if (data.length > 8 && data[0] == 0x3C) {
      final head = String.fromCharCodes(
        data.sublist(0, data.length > 512 ? 512 : data.length),
      ).toLowerCase();
      if (head.contains('<svg')) return 'image/svg+xml';
    }

    return null;
  }

  static String? _normalizeMime(String? raw) {
    if (raw == null) return null;
    final clean = raw.split(';').first.trim().toLowerCase();
    if (clean.isEmpty) return null;
    if (clean == 'application/octet-stream') return null;
    if (!clean.contains('/')) return null;
    return clean;
  }
}
