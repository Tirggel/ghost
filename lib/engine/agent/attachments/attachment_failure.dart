// Ghost — Provider errors that mean "this model cannot accept that modality".
//
// When a model was "unknown" at projection time, Ghost sends the attachment and
// learns from the provider's rejection instead of guessing. This inspector
// recognizes those rejections so the agent can degrade gracefully (drop the
// modality, tell the user, remember the demotion) instead of pruning history.

import '../../models/message.dart';
import 'attachment_kind.dart';

/// Detects modality-related provider errors and matching attachments.
class AttachmentFailureInspector {
  const AttachmentFailureInspector._();

  /// Phrases that indicate "unsupported content", as opposed to a generic
  /// request error (rate limit, auth, invalid JSON, ...).
  static const List<String> _unsupportedHints = [
    'not support',
    'unsupported',
    'does not support',
    'invalid content',
    'only support',
    'cannot process',
    'cannot handle',
    'invalid_value',
    'unknown variant',
    'content type',
  ];

  /// Returns the modality the provider rejected, or null.
  static AttachmentKind? modalityFromError(String rawError) {
    final error = rawError.toLowerCase();
    if (!_unsupportedHints.any(error.contains)) return null;

    if (error.contains('pdf')) return AttachmentKind.pdf;
    if (error.contains('audio')) return AttachmentKind.audio;
    if (error.contains('video')) return AttachmentKind.video;
    if (error.contains('image') ||
        error.contains('vision') ||
        error.contains('multimodal')) {
      return AttachmentKind.image;
    }
    return null;
  }

  /// True when [messages] carry at least one attachment of [kind].
  static bool hasAttachmentOfKind(List<Message> messages, AttachmentKind kind) {
    for (final message in messages) {
      for (final attachment in message.attachments) {
        final attachmentKind = AttachmentTypes.classify(
          name: attachment.name,
          mimeType: attachment.mimeType,
        );
        if (attachmentKind == kind) return true;
      }
    }
    return false;
  }
}
