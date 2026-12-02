// Ghost — HITL loop guard.
//
// Small local models sometimes retry a HITL-blocked tool (e.g. `bash` with
// `sed -i`) over and over until the iteration cap. After two consecutive
// blocked tool calls in the same user turn the agent stops the tool loop and
// asks the user for approval instead.

/// Tracks consecutive HITL-blocked tool calls within one turn.
class HitlLoopGuard {
  HitlLoopGuard({this.maxConsecutiveBlocks = 2});

  /// Number of consecutive blocks that triggers the guard.
  final int maxConsecutiveBlocks;

  int _consecutiveBlocks = 0;

  /// Current streak of blocked calls.
  int get consecutiveBlocks => _consecutiveBlocks;

  /// True once the streak reached [maxConsecutiveBlocks].
  bool get triggered => _consecutiveBlocks >= maxConsecutiveBlocks;

  /// Records one tool outcome; a successful call resets the streak.
  void record({required bool blocked}) {
    if (blocked) {
      _consecutiveBlocks++;
    } else {
      _consecutiveBlocks = 0;
    }
  }

  /// Resets the streak (e.g. on a new user turn).
  void reset() => _consecutiveBlocks = 0;
}

/// Tracks repeated identical tool failures within one turn.
///
/// A small model that retries the same broken call (e.g. `read_file` without a
/// `path`) would otherwise burn every remaining iteration. When the same failure
/// signature occurs in [maxIdenticalFailures] consecutive iterations, the loop
/// stops.
class ToolFailureLoopGuard {
  ToolFailureLoopGuard({this.maxIdenticalFailures = 2});

  final int maxIdenticalFailures;

  String? _lastSignature;
  int _identicalFailures = 0;
  final Map<String, int> _iterationStreaks = {};

  String? get lastSignature => _lastSignature;
  int get identicalFailures => _identicalFailures;

  /// Records a single failure signature; returns true once the limit is reached.
  bool recordFailure(String signature) {
    if (signature == _lastSignature) {
      _identicalFailures++;
    } else {
      _lastSignature = signature;
      _identicalFailures = 1;
    }
    return _identicalFailures >= maxIdenticalFailures;
  }

  /// Evaluates all distinct failure signatures observed during one LLM
  /// iteration.
  ///
  /// Parallel calls failing with the same signature inside one iteration count
  /// once for that iteration, preventing a single parallel batch from triggering
  /// the guard before the model can inspect the error. An iteration with no
  /// failures resets all streaks. Returns the first signature whose consecutive
  /// iteration streak reached [maxIdenticalFailures], or `null`.
  String? recordIteration(Iterable<String> failureSignatures) {
    final unique = failureSignatures.toSet();
    if (unique.isEmpty) {
      _iterationStreaks.clear();
      _lastSignature = null;
      _identicalFailures = 0;
      return null;
    }

    final nextStreaks = <String, int>{};
    String? triggered;
    for (final sig in unique) {
      final count = (_iterationStreaks[sig] ?? 0) + 1;
      nextStreaks[sig] = count;
      if (triggered == null && count >= maxIdenticalFailures) {
        triggered = sig;
      }
    }

    _iterationStreaks
      ..clear()
      ..addAll(nextStreaks);

    if (triggered != null) {
      _lastSignature = triggered;
      _identicalFailures = _iterationStreaks[triggered]!;
    } else if (unique.length == 1) {
      final only = unique.first;
      _lastSignature = only;
      _identicalFailures = _iterationStreaks[only]!;
    }
    return triggered;
  }

  /// Resets the streak after a successful tool call.
  void recordSuccess() {
    _lastSignature = null;
    _identicalFailures = 0;
    _iterationStreaks.clear();
  }

  void reset() {
    _lastSignature = null;
    _identicalFailures = 0;
    _iterationStreaks.clear();
  }
}

/// Tracks *consecutive* identical tool calls (name + canonical arguments).
///
/// Deduplication handles duplicates inside a single answer; this guard stops the
/// model when it asks for the same call again right after it (i.e. the call
/// repeats in two consecutive iterations). Interleaved work such as
/// `read_file` -> `apply_patch` -> `read_file` is still allowed.
class RepeatedToolCallGuard {
  RepeatedToolCallGuard({this.maxIdenticalCalls = 2});

  final int maxIdenticalCalls;

  String? _lastSignature;
  int _consecutive = 0;

  String? get lastSignature => _lastSignature;
  int get consecutive => _consecutive;

  /// Records [signature]; true once it repeated [maxIdenticalCalls] times in a
  /// row.
  bool record(String signature) {
    if (signature == _lastSignature) {
      _consecutive++;
    } else {
      _lastSignature = signature;
      _consecutive = 1;
    }
    return _consecutive >= maxIdenticalCalls;
  }

  void reset() {
    _lastSignature = null;
    _consecutive = 0;
  }
}
