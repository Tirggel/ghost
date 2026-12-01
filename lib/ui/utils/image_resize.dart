// Ghost — Client-side image downscaling for attachments.
//
// Vision models charge by pixels, and base64 images are stored in the session
// history, so a 12 MP phone photo should not travel at full resolution. The
// codec comes from `dart:ui` (works on desktop and web, no new dependency).
//
// Only oversized, non-animated raster inputs are re-encoded; the result is
// returned only when it is actually smaller than the original.

import 'dart:typed_data';
import 'dart:ui' as ui;

/// Images below this size are sent unchanged.
const int _downscaleThresholdBytes = 2 * 1024 * 1024;

/// Long edge target for uploads (Anthropic's recommended maximum is 1568 px).
const int defaultMaxLongEdge = 1568;

/// Returns possibly downscaled bytes and the matching MIME type.
///
/// Animated GIF/WebP and everything else is returned untouched: re-encoding
/// would silently drop animation or fail on unsupported formats.
Future<(Uint8List, String)> prepareImageForUpload(
  Uint8List bytes,
  String mimeType, {
  int maxLongEdge = defaultMaxLongEdge,
}) async {
  switch (mimeType) {
    case 'image/jpeg':
    case 'image/png':
    case 'image/bmp':
      break;
    default:
      return (bytes, mimeType);
  }
  if (bytes.length <= _downscaleThresholdBytes) return (bytes, mimeType);

  try {
    final result = await _downscale(bytes, maxLongEdge);
    if (result == null || result.length >= bytes.length) {
      return (bytes, mimeType);
    }
    // dart:ui always encodes PNG.
    return (result, 'image/png');
  } catch (_) {
    return (bytes, mimeType);
  }
}

Future<Uint8List?> _downscale(Uint8List bytes, int maxLongEdge) async {
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    final frame = await codec.getNextFrame();
    final image = frame.image;
    try {
      final width = image.width;
      final height = image.height;
      final longEdge = width > height ? width : height;
      if (longEdge <= maxLongEdge) return null;

      final scale = maxLongEdge / longEdge;
      final targetWidth = (width * scale).round().clamp(1, maxLongEdge);
      final targetHeight = (height * scale).round().clamp(1, maxLongEdge);

      final resizedCodec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: targetWidth,
        targetHeight: targetHeight,
        allowUpscaling: false,
      );
      try {
        final resizedFrame = await resizedCodec.getNextFrame();
        try {
          final data = await resizedFrame.image.toByteData(
            format: ui.ImageByteFormat.png,
          );
          return data?.buffer.asUint8List();
        } finally {
          resizedFrame.image.dispose();
        }
      } finally {
        resizedCodec.dispose();
      }
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}
