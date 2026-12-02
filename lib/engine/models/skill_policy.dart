// Ghost — Per-skill governance policy (HITL / System-1 opt-outs).
//
// Skills can opt out of the two runtime gates that would otherwise intercept
// their tool calls:
//   * HITL     — Human-In-The-Loop confirmation (`security.humanInTheLoop`,
//                `ERFORDERT_HITL` skills and System-1 risk hits).
//   * System-1 — Local ModernBERT decisions (dynamic tool-payload risk scoring
//                and the smart HITL intent check).
//
// The opt-outs are persisted per skill in its own `_meta.json`
// ([SkillPolicyKeys.hitlExempt] / [SkillPolicyKeys.system1Exempt]) so that any
// skill (e.g. weather or market data lookups) can act without pausing for
// confirmation. Sensitive skills (critical, financial, security) show a
// confirmation dialog in the UI before disabling either gate, and mutating
// payment/order tools keep their runtime safety net regardless of opt-outs.

/// Metadata keys persisted in a skill's `_meta.json`.
class SkillPolicyKeys {
  const SkillPolicyKeys._();

  /// `true` disables HITL confirmation for this skill's tool calls.
  static const String hitlExempt = 'hitl_exempt';

  /// `true` disables System-1 checks for this skill's tool calls.
  static const String system1Exempt = 'system1_exempt';
}

/// Shared rules for the per-skill HITL / System-1 toggles.
class SkillPolicy {
  const SkillPolicy._();

  /// Skill categories classified as sensitive (prompts for confirmation before
  /// disabling HITL / System-1 in the UI).
  static const Set<String> sensitiveCategories = {'finance', 'security'};

  /// Security level classified as sensitive.
  static const String sensitiveSecurityLevel = 'critical';

  /// Returns `true` when disabling HITL or System-1 on this skill warrants an
  /// explicit confirmation prompt in the UI.
  static bool isSensitiveSkill({
    required String category,
    required String securityLevel,
  }) {
    final cat = category.trim().toLowerCase();
    final level = securityLevel.trim().toLowerCase();
    return sensitiveCategories.contains(cat) || level == sensitiveSecurityLevel;
  }

  /// Resolves the exemptions that apply to one skill.
  static ({bool hitlExempt, bool system1Exempt, bool sensitive}) forSkill({
    required String category,
    required String securityLevel,
    required bool hitlExempt,
    required bool system1Exempt,
  }) {
    final sensitive = isSensitiveSkill(
      category: category,
      securityLevel: securityLevel,
    );
    return (
      hitlExempt: hitlExempt,
      system1Exempt: system1Exempt,
      sensitive: sensitive,
    );
  }

  /// Lenient boolean parser for metadata coming from hand-written JSON/YAML.
  static bool parseFlag(dynamic raw) {
    if (raw is bool) return raw;
    if (raw is num) return raw != 0;
    if (raw is String) {
      final value = raw.trim().toLowerCase();
      return value == 'true' || value == 'yes' || value == '1';
    }
    return false;
  }
}
