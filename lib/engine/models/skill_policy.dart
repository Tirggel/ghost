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
// ([SkillPolicyKeys.hitlExempt] / [SkillPolicyKeys.system1Exempt]) so that a
// deactivated skill (e.g. a simple weather lookup) can act without pausing for
// confirmation. Critical, financial and security skills are locked and can
// never opt out.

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

  /// Skill categories that must always keep both gates active.
  static const Set<String> lockedCategories = {'finance', 'security'};

  /// Security level that must always keep both gates active.
  static const String lockedSecurityLevel = 'critical';

  /// Critical, financial and security skills may not opt out of the runtime
  /// gates — the UI disables their toggles and the agent ignores flags that
  /// were written directly into `_meta.json`.
  static bool isGovernanceLocked({
    required String category,
    required String securityLevel,
  }) {
    final cat = category.trim().toLowerCase();
    final level = securityLevel.trim().toLowerCase();
    return lockedCategories.contains(cat) || level == lockedSecurityLevel;
  }

  /// Resolves the exemptions that actually apply to one skill.
  ///
  /// Locked skills always return `false` for both exemptions, regardless of
  /// what their metadata claims.
  static ({bool hitlExempt, bool system1Exempt, bool locked}) forSkill({
    required String category,
    required String securityLevel,
    required bool hitlExempt,
    required bool system1Exempt,
  }) {
    final locked = isGovernanceLocked(
      category: category,
      securityLevel: securityLevel,
    );
    return (
      hitlExempt: !locked && hitlExempt,
      system1Exempt: !locked && system1Exempt,
      locked: locked,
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
