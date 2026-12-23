// Ghost — Skill Data Model

import 'package:json_annotation/json_annotation.dart';

import 'skill_policy.dart';

part 'skill.g.dart';

@JsonSerializable()
class Skill {
  Skill({
    required this.slug,
    required this.name,
    this.description = '',
    this.emoji,
    this.category = 'general',
    this.requiresHitl = false,
    this.hitlExempt = false,
    this.system1Exempt = false,
    this.securityLevel = 'standard',
    this.requiredSkills = const [],
    this.hasPython = false,
    this.hasNode = false,
    this.hasMcp = false,
    this.mcpCommand,
    this.source = 'user',
    this.pluginName,
  });

  factory Skill.fromJson(Map<String, dynamic> json) => _$SkillFromJson(json);

  final String slug;
  final String name;
  final String description;
  final String? emoji;
  final String category;
  final bool requiresHitl;

  /// `true` when the user disabled HITL confirmation for this skill.
  final bool hitlExempt;

  /// `true` when the user disabled System-1 checks for this skill.
  final bool system1Exempt;

  final String securityLevel;
  final List<String> requiredSkills;

  /// Critical / financial / security skills trigger a confirmation prompt
  /// before disabling their gates in the UI.
  bool get isSensitive => SkillPolicy.isSensitiveSkill(
        category: category,
        securityLevel: securityLevel,
      );

  /// Per-skill HITL toggle state (on = HITL checks active).
  bool get hitlEnabled => !hitlExempt;

  /// Per-skill System-1 toggle state (on = checks active).
  bool get system1Enabled => !system1Exempt;

  final bool hasPython;
  final bool hasNode;
  final bool hasMcp;
  final String? mcpCommand;

  /// Origin of this skill: `'user'`, `'builtin'`, or `'plugin'`.
  final String source;

  /// Name of the owning plugin when [source] is `'plugin'`.
  final String? pluginName;

  bool get isBuiltin => source == 'builtin';
  bool get isPlugin => source == 'plugin';
  bool get isUserManaged => source == 'user';

  Map<String, dynamic> toJson() => _$SkillToJson(this);

  Skill copyWith({
    String? slug,
    String? name,
    String? description,
    String? emoji,
    String? category,
    bool? requiresHitl,
    bool? hitlExempt,
    bool? system1Exempt,
    String? securityLevel,
    List<String>? requiredSkills,
    bool? hasPython,
    bool? hasNode,
    bool? hasMcp,
    String? mcpCommand,
    String? source,
    String? pluginName,
  }) {
    return Skill(
      slug: slug ?? this.slug,
      name: name ?? this.name,
      description: description ?? this.description,
      emoji: emoji ?? this.emoji,
      category: category ?? this.category,
      requiresHitl: requiresHitl ?? this.requiresHitl,
      hitlExempt: hitlExempt ?? this.hitlExempt,
      system1Exempt: system1Exempt ?? this.system1Exempt,
      securityLevel: securityLevel ?? this.securityLevel,
      requiredSkills: requiredSkills ?? this.requiredSkills,
      hasPython: hasPython ?? this.hasPython,
      hasNode: hasNode ?? this.hasNode,
      hasMcp: hasMcp ?? this.hasMcp,
      mcpCommand: mcpCommand ?? this.mcpCommand,
      source: source ?? this.source,
      pluginName: pluginName ?? this.pluginName,
    );
  }
}
