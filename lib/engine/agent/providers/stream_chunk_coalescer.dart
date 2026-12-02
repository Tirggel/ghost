// Ghost — Shared SSE text-chunk coalescer for streaming providers.

import 'dart:async';

/// Batches tiny token deltas into natural word/punctuation boundaries or ~25 ms
/// bursts so downstream gateway/UI listeners receive readable, low-overhead chunks.
class StreamChunkCoalescer {
  StreamChunkCoalescer(
    this._onEmit, {
    this.flushInterval = const Duration(milliseconds: 25),
    this.maxBufferedChars = 25,
  });

  final void Function(String chunk) _onEmit;
  final Duration flushInterval;
  final int maxBufferedChars;

  final StringBuffer _buffer = StringBuffer();
  Timer? _timer;

  /// Appends [delta] and flushes immediately on natural boundaries or once
  /// [maxBufferedChars] is reached; otherwise schedules a short timer.
  void add(String delta) {
    if (delta.isEmpty) return;
    _buffer.write(delta);
    final current = _buffer.toString();
    if (current.length >= maxBufferedChars ||
        current.endsWith('\n') ||
        (current.length >= 6 && _endsOnBoundary(current))) {
      flush();
    } else {
      _timer ??= Timer(flushInterval, flush);
    }
  }

  static bool _endsOnBoundary(String text) {
    final last = text.codeUnitAt(text.length - 1);
    return last == 0x20 /* ' ' */ ||
        last == 0x2E /* '.' */ ||
        last == 0x2C /* ',' */ ||
        last == 0x21 /* '!' */ ||
        last == 0x3F /* '?' */ ||
        last == 0x3A /* ':' */;
  }

  /// Flushes any buffered text immediately and cancels a pending timer.
  void flush() {
    _timer?.cancel();
    _timer = null;
    if (_buffer.isEmpty) return;
    final text = _buffer.toString();
    _buffer.clear();
    _onEmit(text);
  }

  /// Cancels any pending timer and flushes remaining text.
  void close() => flush();
}
