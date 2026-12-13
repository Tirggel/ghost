// Ghost — Modality capabilities of a model.
//
// A model either accepts a modality (image, audio, video, PDF) natively, or it
// does not. Ghost must never guess silently: [isKnown] distinguishes "we know
// it is text-only" from "nobody told us yet", so the UI can ask the user
// instead of hiding the capability or sending data the model cannot read.
//
// This file is pure Dart (no Flutter imports) so the engine, the headless ACP
// CLI and the Flutter UI share exactly one vocabulary.

import 'thinking_effort.dart';

export 'thinking_effort.dart';

/// Where a capability statement came from.
enum CapabilitySource {
  /// Authoritative metadata from the provider's own API (OpenRouter model
  /// catalogue, Ollama `/api/show`, LM Studio `/api/v0/models`, ...).
  metadata,

  /// Maintained table in Ghost for well-known model families (OpenAI,
  /// Anthropic, Gemini, ...). Providers expose no modality metadata there.
  curated,

  /// Explicit decision made by the user in the model picker / settings.
  override,

  /// Learned from a provider error during a real turn.
  autoLearned,

  /// Could not be determined.
  unknown,
}

extension CapabilitySourceLabel on CapabilitySource {
  /// True when the source reflects a real observation rather than a guess.
  bool get isConfirmed =>
      this == CapabilitySource.metadata ||
      this == CapabilitySource.override ||
      this == CapabilitySource.autoLearned;
}

/// Defines the modalities supported by a model.
class ModelCapabilities {
  const ModelCapabilities({
    this.supportsText = true,
    this.supportsImage = false,
    this.supportsVideo = false,
    this.supportsAudio = false,
    this.supportsPdf = false,
    this.isKnown = true,
  });

  /// Capabilities for a model whose modalities nobody could determine.
  const ModelCapabilities.unknown() : this(supportsText: true, isKnown: false);

  factory ModelCapabilities.textOnly() => const ModelCapabilities();

  factory ModelCapabilities.all() => const ModelCapabilities(
    supportsImage: true,
    supportsVideo: true,
    supportsAudio: true,
    supportsPdf: true,
  );

  factory ModelCapabilities.fromJson(Map<String, dynamic> json) {
    return ModelCapabilities(
      supportsText: json['text'] as bool? ?? true,
      supportsImage: json['image'] as bool? ?? false,
      supportsVideo: json['video'] as bool? ?? false,
      supportsAudio: json['audio'] as bool? ?? false,
      supportsPdf: json['pdf'] as bool? ?? false,
      isKnown: json['known'] as bool? ?? true,
    );
  }

  final bool supportsText;
  final bool supportsImage;
  final bool supportsVideo;
  final bool supportsAudio;
  final bool supportsPdf;

  /// False when no source could determine the modalities.
  final bool isKnown;

  /// True when the model accepts at least one non-text modality.
  bool get supportsAnyAttachment =>
      supportsImage || supportsAudio || supportsVideo || supportsPdf;

  ModelCapabilities copyWith({
    bool? supportsText,
    bool? supportsImage,
    bool? supportsVideo,
    bool? supportsAudio,
    bool? supportsPdf,
    bool? isKnown,
  }) {
    return ModelCapabilities(
      supportsText: supportsText ?? this.supportsText,
      supportsImage: supportsImage ?? this.supportsImage,
      supportsVideo: supportsVideo ?? this.supportsVideo,
      supportsAudio: supportsAudio ?? this.supportsAudio,
      supportsPdf: supportsPdf ?? this.supportsPdf,
      isKnown: isKnown ?? this.isKnown,
    );
  }

  Map<String, dynamic> toJson() => {
    'text': supportsText,
    'image': supportsImage,
    'video': supportsVideo,
    'audio': supportsAudio,
    'pdf': supportsPdf,
    'known': isKnown,
  };

  @override
  String toString() =>
      'ModelCapabilities(text: $supportsText, image: $supportsImage, '
      'audio: $supportsAudio, video: $supportsVideo, pdf: $supportsPdf, '
      'known: $isKnown)';
}

/// What kind of content an attachment carries.
enum AttachmentKind {
  image,
  audio,
  video,
  pdf,

  /// Anything a model can consume as plain text (code, markdown, JSON, ...).
  text,

  /// Binary formats Ghost cannot send to any model today (zip, docx, ...).
  other,
}

extension AttachmentKindInfo on AttachmentKind {
  /// True for kinds that a model must accept natively (binary/reference data).
  bool get isNativeModality =>
      this == AttachmentKind.image ||
      this == AttachmentKind.audio ||
      this == AttachmentKind.video ||
      this == AttachmentKind.pdf;

  /// Stable identifier used in prompts and logs.
  String get id => name;
}

/// Maps a kind onto the [ModelCapabilities] flags.
extension ModelCapabilitiesAttachmentSupport on ModelCapabilities {
  bool supportsKind(AttachmentKind kind) {
    switch (kind) {
      case AttachmentKind.image:
        return supportsImage;
      case AttachmentKind.audio:
        return supportsAudio;
      case AttachmentKind.video:
        return supportsVideo;
      case AttachmentKind.pdf:
        return supportsPdf;
      case AttachmentKind.text:
        return supportsText;
      case AttachmentKind.other:
        return false;
    }
  }
}

/// A capability statement together with its provenance.
class ModelCapabilityInfo {
  const ModelCapabilityInfo({
    required this.capabilities,
    required this.source,
    this.thinking = const ThinkingSupport.unsupported(),
    this.detail,
    this.resolvedAt,
  });

  factory ModelCapabilityInfo.unknown([
    String? detail,
    ThinkingSupport thinking = const ThinkingSupport.unsupported(),
  ]) {
    return ModelCapabilityInfo(
      capabilities: const ModelCapabilities.unknown(),
      source: CapabilitySource.unknown,
      thinking: thinking,
      detail: detail,
    );
  }

  factory ModelCapabilityInfo.fromJson(Map<String, dynamic> json) {
    final rawSource = json['source'] as String?;
    var source = CapabilitySource.unknown;
    for (final candidate in CapabilitySource.values) {
      if (candidate.name == rawSource) {
        source = candidate;
        break;
      }
    }
    final rawCaps = json['capabilities'];
    final capabilities = rawCaps is Map
        ? ModelCapabilities.fromJson(Map<String, dynamic>.from(rawCaps))
        : const ModelCapabilities.unknown();
    final rawThinking = json['thinking'];
    final thinking = rawThinking is Map
        ? ThinkingSupport.fromJson(Map<String, dynamic>.from(rawThinking))
        : const ThinkingSupport.unsupported();
    return ModelCapabilityInfo(
      capabilities: capabilities,
      source: source,
      thinking: thinking,
      detail: json['detail'] as String?,
    );
  }

  final ModelCapabilities capabilities;
  final CapabilitySource source;
  final ThinkingSupport thinking;

  /// Short human-readable explanation (e.g. "openrouter model catalogue").
  final String? detail;

  final DateTime? resolvedAt;

  bool get isKnown => capabilities.isKnown;

  Map<String, dynamic> toJson() => {
    'capabilities': capabilities.toJson(),
    'source': source.name,
    'known': capabilities.isKnown,
    'thinking': thinking.toJson(),
    if (detail != null) 'detail': detail,
  };

  ModelCapabilityInfo copyWith({
    ModelCapabilities? capabilities,
    CapabilitySource? source,
    ThinkingSupport? thinking,
    String? detail,
    DateTime? resolvedAt,
  }) {
    return ModelCapabilityInfo(
      capabilities: capabilities ?? this.capabilities,
      source: source ?? this.source,
      thinking: thinking ?? this.thinking,
      detail: detail ?? this.detail,
      resolvedAt: resolvedAt ?? this.resolvedAt,
    );
  }

  @override
  String toString() =>
      'ModelCapabilityInfo(${source.name}, ${capabilities.isKnown ? capabilities : "unknown"})';
}
