// Ghost — Helpers for batching tool calls of one model answer.
//
// Local 3B models sometimes emit the same call multiple times in one
// `tool_calls` array. Ghost deduplicates those calls (identical name +
// canonical arguments) before execution and can cap the batch size for local
// coding turns.

import 'dart:convert';

import '../models/provider.dart';

/// Deduplication/capping helpers for one `tool_calls` batch.
class ToolCallBatch {
  ToolCallBatch._();

  /// Stable signature of a call: tool name + canonical (key-sorted) arguments.
  static String signature(ToolCall call) =>
      '${call.name}|${canonicalJson(call.arguments)}';

  /// JSON encoding with sorted object keys so equal argument maps produce the
  /// same string regardless of insertion order.
  static String canonicalJson(Object? value) {
    if (value is Map) {
      final entries = value.entries.toList()
        ..sort((a, b) => a.key.toString().compareTo(b.key.toString()));
      final body = entries
          .map(
            (entry) =>
                '${jsonEncode(entry.key.toString())}:'
                '${canonicalJson(entry.value)}',
          )
          .join(',');
      return '{$body}';
    }
    if (value is List) {
      return '[${value.map(canonicalJson).join(',')}]';
    }
    return jsonEncode(value);
  }

  /// Splits [calls] into unique calls (first occurrence) and duplicates.
  static ({List<ToolCall> unique, List<ToolCall> duplicates}) dedupe(
    List<ToolCall> calls,
  ) {
    final unique = <ToolCall>[];
    final duplicates = <ToolCall>[];
    final seen = <String>{};
    for (final call in calls) {
      if (seen.add(signature(call))) {
        unique.add(call);
      } else {
        duplicates.add(call);
      }
    }
    return (unique: unique, duplicates: duplicates);
  }

  /// Keeps at most [maxCalls] calls; the rest is returned as [skipped].
  static ({List<ToolCall> kept, List<ToolCall> skipped}) cap(
    List<ToolCall> calls,
    int maxCalls,
  ) {
    if (maxCalls <= 0 || calls.length <= maxCalls) {
      return (kept: List<ToolCall>.of(calls), skipped: const <ToolCall>[]);
    }
    return (
      kept: calls.sublist(0, maxCalls),
      skipped: calls.sublist(maxCalls),
    );
  }
}
