// Ghost — Attachment limits shared by the engine projection and the UI.
//
// The UI enforces these before sending so oversized files never travel through
// the JSON-RPC gateway; the engine enforces them again as the authoritative
// boundary (other clients may talk to the gateway directly).

class AttachmentProjectionLimits {
  const AttachmentProjectionLimits({
    this.maxImageBytes = 10 * 1024 * 1024,
    this.maxBinaryBytes = 20 * 1024 * 1024,
    this.maxImagesPerMessage = 6,
    this.maxCharsPerFile = 30000,
    this.maxCharsTotal = 60000,
  });

  /// Per-image byte limit (before base64 encoding).
  final int maxImageBytes;

  /// Per-file byte limit for PDF/audio/video.
  final int maxBinaryBytes;

  /// Images per single user message.
  final int maxImagesPerMessage;

  /// Characters of one extracted file embedded into the prompt.
  final int maxCharsPerFile;

  /// Characters of all extracted files embedded into one turn.
  final int maxCharsTotal;

  /// Whole-message raw byte budget (all attachments together).
  int get maxMessageBytes => maxBinaryBytes + maxImageBytes;

  /// Human-readable helper for UI messages.
  static String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}
