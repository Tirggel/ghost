// Ghost — Coding route continuity for short follow-up messages.
//
// After a coding turn, users answer with short confirmations ("ja", "yes",
// "mach das"). Those turns must keep the active coding route (local endpoint)
// instead of being skipped as "prompt too short" and falling back to the
// default provider.

/// Helpers deciding whether a short follow-up keeps the coding route.
class CodingFollowUp {
  CodingFollowUp._();

  /// Confirmation-like short answers (German + English).
  static const Set<String> confirmations = {
    'ja',
    'ja bitte',
    'jawohl',
    'yes',
    'yep',
    'yeah',
    'ok',
    'okay',
    'ok bitte',
    'sure',
    'genau',
    'stimmt',
    'richtig',
    'weiter',
    'mach das',
    'mach weiter',
    'go ahead',
    'do it',
    'proceed',
    'bestätige',
    'bestätigt',
    'erlaubt',
    'gerne',
    'klar',
    'passt',
    'bitte',
  };

  /// Maximum length of a message still treated as a short follow-up.
  static const int maxConfirmationLength = 24;

  /// Normalizes a prompt for comparison (`"Ja!"` → `ja`).
  static String normalize(String prompt) => prompt
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[.!?]+'), '')
      .replaceAll(RegExp(r'[,;:]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  /// True when [prompt] is a short confirmation-style answer.
  static bool isShortConfirmation(String prompt) {
    final normalized = normalize(prompt);
    if (normalized.isEmpty) return false;
    if (normalized.length > maxConfirmationLength) return false;
    if (confirmations.contains(normalized)) return true;
    // "ja, mach das" / "yes please" style prefix answers.
    final firstWord = normalized.split(' ').first;
    return confirmations.contains(firstWord) &&
        normalized.split(' ').length <= 3;
  }

  /// Whether a short message should keep the previous coding route.
  ///
  /// [previousTurnUsedCodingRoute] is derived from the last assistant message's
  /// `coding_route_active` metadata. Greetings never keep the route.
  static bool keepsRoute({
    required String prompt,
    required bool previousTurnUsedCodingRoute,
    required bool isShortGreeting,
  }) {
    if (!previousTurnUsedCodingRoute) return false;
    if (isShortGreeting) return false;
    return isShortConfirmation(prompt);
  }
}
