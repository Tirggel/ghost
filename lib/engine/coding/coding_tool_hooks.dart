// Ghost — Interface between coding-aware tools and the coding runtime.
//
// Tools receive a [CodingToolHooks] instance through `ToolContext.coding` so
// `apply_patch`/`edit_file` can trigger post-edit verification and respect the
// per-file correction budget without importing the whole runtime (keeps the
// dependency direction `tools -> coding` and avoids cycles).

import 'coding_verifier.dart';

/// Per-file verification/correction budget.
///
/// [maxAttempts] counts *failed* verifications: with the default of 2 a model
/// gets the initial patch plus at most two automatic correction attempts.
class VerifyAttemptTracker {
  VerifyAttemptTracker({this.maxAttempts = 2});

  final int maxAttempts;

  final Map<String, int> _attempts = {};

  String _key(String sessionId, String path) => '$sessionId|$path';

  int attemptsFor(String sessionId, String path) =>
      _attempts[_key(sessionId, path)] ?? 0;

  bool canAttempt(String sessionId, String path) =>
      attemptsFor(sessionId, path) < maxAttempts;

  int record(String sessionId, String path) {
    final key = _key(sessionId, path);
    final next = (_attempts[key] ?? 0) + 1;
    _attempts[key] = next;
    return next;
  }

  void reset(String sessionId, String path) {
    _attempts.remove(_key(sessionId, path));
  }

  void resetSession(String sessionId) {
    _attempts.removeWhere((key, _) => key.startsWith('$sessionId|'));
  }
}

/// Hooks used by file tools to verify edits and enforce the correction budget.
abstract class CodingToolHooks {
  /// Whether edits should be verified automatically.
  bool get verifyAfterEdit;

  /// Maximum automatic correction attempts per file (after failed verifies).
  int get maxVerifyAttempts;

  /// Runs verification for [relativePath] inside [workspaceDir].
  ///
  /// Returns null when no verifier is available.
  Future<VerificationReport?> verifyEdit({
    required String sessionId,
    required String workspaceDir,
    required String relativePath,
  });

  /// False once the correction budget for this file is exhausted.
  bool canApplyPatch(String sessionId, String relativePath);

  /// Records a verification outcome (passing verification resets the budget).
  void recordPatchVerification(
    String sessionId,
    String relativePath, {
    required bool ok,
  });
}
