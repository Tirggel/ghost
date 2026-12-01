// Ghost — GBNF (llama.cpp grammar) emitter for a restricted JSON-Schema subset.
//
// Used by [ToolSchemaAdapter] to constrain small local models to the Ghost
// tool-call envelope (see GEMINI.md §10). Supported subset: object
// (properties/required), array (items/maxItems), string (+enum),
// number/integer, boolean, null.
//
// llama.cpp requires every rule name to start with a letter (`[a-zA-Z]`) and
// rejects grammars that define the same rule twice. Rule names here are
// therefore sanitized (`_value` -> `value`, `1st` -> `r_1st`) and the shared
// JSON rules (`space`, `string`, `number`, `json_value`, `array`, `object`,
// `pair`) are defined exactly once per grammar.

/// Converts a JSON-Schema subset into a GBNF grammar string.
class GbnfBuilder {
  GbnfBuilder({this.maxDepth = 6});

  final int maxDepth;

  /// Reserved standard rules — never redefined or used for generated rules.
  static const Set<String> standardRuleNames = {
    'space',
    'string',
    'number',
    'json_value',
    'array',
    'object',
    'pair',
  };

  static const String rootRuleName = 'root';

  final Map<String, String> _rules = <String, String>{};

  /// Builds a grammar whose `root` rule matches [schema].
  String build(Map<String, dynamic> schema) {
    _rules.clear();
    _emitStandardRules();
    final ref = _ruleFor(schema, rootRuleName, depth: 0);
    if (ref != rootRuleName) {
      // `root` is reserved, so the generated rule always has a different name.
      _defineRule(rootRuleName, ref);
    }
    _normalizeRules();
    final buffer = StringBuffer();
    for (final entry in _rules.entries) {
      buffer.writeln('${entry.key} ::= ${entry.value}');
    }
    return buffer.toString().trimRight();
  }

  void _emitStandardRules() {
    _defineRule('space', r'( " " | "\t" | "\n" | "\r" )*');
    _defineRule(
      'string',
      r'"\"" ( [^"\\\x00-\x1f] | "\\" ( ["\\/bfnrt] | "u" [0-9a-fA-F]{4} ) )* "\""',
    );
    _defineRule(
      'number',
      r'"-"? ( "0" | [1-9] [0-9]* ) ( "." [0-9]+ )? ( [eE] [+-]? [0-9]+ )?',
    );
    _defineRule(
      'json_value',
      'object | array | string | number | "true" | "false" | "null"',
    );
    _defineRule(
      'array',
      '"[" space ( json_value ( space "," space json_value )* )? space "]"',
    );
    _defineRule(
      'object',
      '"{" space ( pair ( space "," space pair )* )? space "}"',
    );
    _defineRule('pair', 'string space ":" space json_value');
  }

  /// Final safety pass: guarantees llama.cpp-compatible rule names
  /// (`[a-zA-Z][a-zA-Z0-9_]*`) and unique definitions before emitting, even if a
  /// future code path emits an invalid name.
  void _normalizeRules() {
    final renames = <String, String>{};
    final normalized = <String, String>{};
    for (final entry in _rules.entries) {
      final original = entry.key;
      var candidate = _isValidRuleName(original)
          ? original
          : sanitizeRuleName(original);
      if (candidate == rootRuleName && original != rootRuleName) {
        candidate = 'root_rule';
      }
      if (standardRuleNames.contains(candidate) && original != candidate) {
        candidate = '${candidate}_rule';
      }
      var unique = candidate;
      var suffix = 0;
      while (normalized.containsKey(unique)) {
        unique = '${candidate}_${suffix++}';
      }
      renames[original] = unique;
      normalized[unique] = entry.value;
    }

    final rewritten = <String, String>{};
    for (final entry in normalized.entries) {
      var body = entry.value;
      for (final rename in renames.entries) {
        if (rename.key == rename.value) continue;
        body = body.replaceAll(
          RegExp(
            '(?<![A-Za-z0-9_])${RegExp.escape(rename.key)}(?![A-Za-z0-9_])',
          ),
          rename.value,
        );
      }
      rewritten[entry.key] = body;
    }

    _rules
      ..clear()
      ..addAll(rewritten);
  }

  static bool _isValidRuleName(String name) =>
      RegExp(r'^[a-zA-Z][a-zA-Z0-9_]*$').hasMatch(name);

  /// Defines [name] once; existing (standard) rules are never overwritten.
  void _defineRule(String name, String body) {
    _rules.putIfAbsent(name, () => body);
  }

  /// Returns a unique, llama.cpp-safe rule name derived from [prefix].
  ///
  /// Leading underscores/digits are stripped or prefixed so the result always
  /// matches `[a-zA-Z][a-zA-Z0-9_]*`.
  String _nextName(String prefix) {
    final base = sanitizeRuleName(prefix);
    var name = base;
    var suffix = 0;
    while (_rules.containsKey(name) ||
        name == rootRuleName ||
        standardRuleNames.contains(name)) {
      name = '${base}_${suffix++}';
    }
    return name;
  }

  /// Normalizes [raw] into a valid GBNF rule name.
  static String sanitizeRuleName(String raw) {
    var name = raw
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    if (name.isEmpty) return 'r';
    if (!RegExp(r'^[a-z]').hasMatch(name)) {
      name = 'r_$name';
    }
    return name;
  }

  /// Emits (or reuses) a rule for [schema] and references it.
  String _ruleFor(
    Map<String, dynamic> schema,
    String prefix, {
    required int depth,
  }) {
    if (depth > maxDepth) return 'json_value';

    final enumValues = schema['enum'];
    if (enumValues is List && enumValues.isNotEmpty) {
      final name = _nextName(prefix);
      _defineRule(name, enumValues.map(_jsonLiteral).join(' | '));
      return name;
    }

    switch (_schemaType(schema)) {
      case 'object':
        return _objectRule(schema, prefix, depth);
      case 'array':
        final items = schema['items'] is Map
            ? Map<String, dynamic>.from(schema['items'] as Map)
            : <String, dynamic>{'type': 'string'};
        final itemRef = _ruleFor(items, '${prefix}_item', depth: depth + 1);
        final maxItems = schema['maxItems'] is num
            ? (schema['maxItems'] as num).toInt()
            : null;
        final name = _nextName(prefix);
        final repeat = maxItems == null ? '*' : '{0,$maxItems}';
        _defineRule(
          name,
          '"[" space ( $itemRef ( space "," space $itemRef )$repeat )? space "]"',
        );
        return name;
      case 'boolean':
        return '"true" | "false"';
      case 'null':
        return '"null"';
      case 'number':
      case 'integer':
        return 'number';
      case 'string':
      default:
        return 'string';
    }
  }

  String _objectRule(
    Map<String, dynamic> schema,
    String prefix,
    int depth,
  ) {
    final properties = schema['properties'];
    if (properties is! Map || properties.isEmpty) return 'object';

    final required = (schema['required'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .toSet();

    final requiredMembers = <String>[];
    final optionalMembers = <String>[];

    for (final entry in properties.entries) {
      final key = entry.key.toString();
      final value = entry.value is Map
          ? Map<String, dynamic>.from(entry.value as Map)
          : <String, dynamic>{};
      final ref =
          _ruleFor(value, '${prefix}_${_sanitize(key)}', depth: depth + 1);
      final member = '"\\"${_escape(key)}\\"" space ":" space $ref';
      if (required.contains(key)) {
        requiredMembers.add(member);
      } else {
        optionalMembers.add(member);
      }
    }

    final parts = <String>[];
    for (var i = 0; i < requiredMembers.length; i++) {
      if (i > 0) parts.add('space "," space');
      parts.add(requiredMembers[i]);
    }
    if (optionalMembers.isNotEmpty) {
      parts.add(
        '( space "," space ( ${optionalMembers.join(' | ')} ) )*',
      );
    }

    final name = _nextName(prefix);
    final body = parts.isEmpty ? 'space' : '${parts.join(' ')} space';
    _defineRule(name, '"{" space $body "}"');
    return name;
  }

  String _schemaType(Map<String, dynamic> schema) {
    final raw = schema['type'];
    if (raw is String) return raw;
    if (raw is List) {
      for (final candidate in raw) {
        final value = candidate?.toString();
        if (value != null && value != 'null') return value;
      }
    }
    if (schema['properties'] is Map) return 'object';
    if (schema['items'] is Map) return 'array';
    if (schema['enum'] is List) return 'string';
    return 'string';
  }

  String _jsonLiteral(Object? value) {
    if (value is String) return '"\\"${_escape(value)}\\""';
    if (value is num || value is bool) return '"${value.toString()}"';
    if (value == null) return '"null"';
    return '"\\"${_escape(value.toString())}\\""';
  }

  String _sanitize(String raw) =>
      raw.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_');

  String _escape(String raw) => raw
      .replaceAll('\\', '\\\\')
      .replaceAll('"', '\\"')
      .replaceAll('\n', '\\n')
      .replaceAll('\r', '\\r')
      .replaceAll('\t', '\\t');
}
