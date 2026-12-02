// Ghost — Incremental JSON envelope `"content"` stream extractor.
//
// Constrained local models emit JSON of the shape:
//   {"tool_calls":[...],"content":"..."}
// This lexer extracts and unescapes only the top-level `"content"` string
// value incrementally as token fragments arrive, ignoring nested keys such as
// `tool_calls[*].arguments.content`.

/// Incrementally extracts decoded text from the top-level `"content"` string
/// of a streaming JSON envelope.
class EnvelopeContentStreamExtractor {
  int _depth = 0;
  bool _inString = false;
  bool _escaped = false;
  bool _expectTopKey = false;
  bool _readingTopKey = false;
  bool _sawColonForContent = false;
  bool _pendingContentValue = false;
  bool _streamingContentValue = false;
  bool _finishedContent = false;

  final StringBuffer _keyBuffer = StringBuffer();
  StringBuffer? _unicodeBuffer;
  int? _pendingHighSurrogate;

  /// Feeds the next raw JSON token fragment [chunk] and returns any newly
  /// decoded characters belonging to the top-level `"content"` field.
  String addChunk(String chunk) {
    if (chunk.isEmpty || _finishedContent) return '';
    final out = StringBuffer();

    for (int i = 0; i < chunk.length; i++) {
      if (_finishedContent) break;
      final code = chunk.codeUnitAt(i);
      final ch = String.fromCharCode(code);

      if (_streamingContentValue) {
        if (_unicodeBuffer != null) {
          _unicodeBuffer!.write(ch);
          if (_unicodeBuffer!.length == 4) {
            final hex = _unicodeBuffer.toString();
            _unicodeBuffer = null;
            final unit = int.tryParse(hex, radix: 16);
            if (unit != null) {
              _emitCodeUnit(unit, out);
            }
          }
          continue;
        }

        if (_escaped) {
          _escaped = false;
          switch (ch) {
            case '"':
            case r'\':
            case '/':
              _flushPendingSurrogate(out);
              out.write(ch);
              break;
            case 'n':
              _flushPendingSurrogate(out);
              out.write('\n');
              break;
            case 'r':
              _flushPendingSurrogate(out);
              out.write('\r');
              break;
            case 't':
              _flushPendingSurrogate(out);
              out.write('\t');
              break;
            case 'b':
              _flushPendingSurrogate(out);
              out.write('\b');
              break;
            case 'f':
              _flushPendingSurrogate(out);
              out.write('\f');
              break;
            case 'u':
              _unicodeBuffer = StringBuffer();
              break;
            default:
              _flushPendingSurrogate(out);
              out.write(ch);
          }
          continue;
        }

        if (code == 0x5C /* '\' */) {
          _escaped = true;
          continue;
        }
        if (code == 0x22 /* '"' */) {
          _flushPendingSurrogate(out);
          _streamingContentValue = false;
          _finishedContent = true;
          _inString = false;
          continue;
        }
        _flushPendingSurrogate(out);
        out.write(ch);
        continue;
      }

      if (_inString) {
        if (_escaped) {
          _escaped = false;
          if (_readingTopKey) _keyBuffer.write(ch);
          continue;
        }
        if (code == 0x5C /* '\' */) {
          _escaped = true;
          continue;
        }
        if (code == 0x22 /* '"' */) {
          _inString = false;
          if (_readingTopKey) {
            _readingTopKey = false;
            final key = _keyBuffer.toString();
            _keyBuffer.clear();
            _pendingContentValue = (key == 'content');
            _sawColonForContent = false;
          }
          continue;
        }
        if (_readingTopKey) {
          _keyBuffer.write(ch);
        }
        continue;
      }

      // Outside any JSON string.
      if (_isWhitespace(code)) continue;

      if (_pendingContentValue) {
        if (!_sawColonForContent) {
          if (code == 0x3A /* ':' */) {
            _sawColonForContent = true;
            continue;
          }
          _pendingContentValue = false;
        } else {
          if (code == 0x22 /* '"' */) {
            _pendingContentValue = false;
            _sawColonForContent = false;
            _inString = true;
            _streamingContentValue = true;
            continue;
          }
          // e.g. `"content": null` -> not a string value, reset.
          _pendingContentValue = false;
          _sawColonForContent = false;
        }
      }

      if (code == 0x22 /* '"' */) {
        _inString = true;
        if (_depth == 1 && _expectTopKey) {
          _readingTopKey = true;
          _keyBuffer.clear();
          _expectTopKey = false;
        }
        continue;
      }

      if (code == 0x7B /* '{' */) {
        _depth++;
        _expectTopKey = (_depth == 1);
      } else if (code == 0x7D /* '}' */) {
        _depth = _depth > 0 ? _depth - 1 : 0;
        _expectTopKey = false;
      } else if (code == 0x5B /* '[' */) {
        _depth++;
        _expectTopKey = false;
      } else if (code == 0x5D /* ']' */) {
        _depth = _depth > 0 ? _depth - 1 : 0;
        _expectTopKey = false;
      } else if (code == 0x2C /* ',' */ && _depth == 1) {
        _expectTopKey = true;
      }
    }

    return out.toString();
  }

  void _emitCodeUnit(int unit, StringBuffer out) {
    if (unit >= 0xD800 && unit <= 0xDBFF) {
      _flushPendingSurrogate(out);
      _pendingHighSurrogate = unit;
      return;
    }
    if (unit >= 0xDC00 && unit <= 0xDFFF && _pendingHighSurrogate != null) {
      out.write(String.fromCharCodes([_pendingHighSurrogate!, unit]));
      _pendingHighSurrogate = null;
      return;
    }
    _flushPendingSurrogate(out);
    out.writeCharCode(unit);
  }

  void _flushPendingSurrogate(StringBuffer out) {
    if (_pendingHighSurrogate != null) {
      out.writeCharCode(_pendingHighSurrogate!);
      _pendingHighSurrogate = null;
    }
  }

  static bool _isWhitespace(int code) =>
      code == 0x20 || code == 0x0A || code == 0x0D || code == 0x09;
}
