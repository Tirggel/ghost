// Ghost — Shared constants for the coding subsystem (GEMINI.md §10).
//
// All coding infrastructure is modelled in the ObjectBox ontology as generic
// [OntologyNode]s (entity types below) plus edges. No new ObjectBox entities
// are required, so `build_runner`/`objectbox.g.dart` stay untouched.

/// Entity types used by the coding infrastructure.
class CodingEntityTypes {
  CodingEntityTypes._();

  static const String codingAgent = 'CodingAgent';
  static const String endpoint = 'InferenzEndpunkt';
  static const String capability = 'CodingFaehigkeit';
  static const String mcpServer = 'McpServer';
  static const String mcpCapability = 'McpFaehigkeit';
  static const String language = 'ProgrammingLanguage';
}

/// Canonical capability ids (`HAT_KOMPETENZ` targets, System-1 choice options).
class CodingCapability {
  CodingCapability._();

  static const String inlineFim = 'inline_fim';
  static const String singleFilePatch = 'single_file_patch';
  static const String unitTestGen = 'unit_test_gen';
  static const String multiFileArchitecture = 'multi_file_architecture';

  static const List<String> all = [
    inlineFim,
    singleFilePatch,
    unitTestGen,
    multiFileArchitecture,
  ];

  /// Capabilities that mutate the workspace (require HITL/verification).
  static const Set<String> mutating = {
    singleFilePatch,
    unitTestGen,
    multiFileArchitecture,
  };

  static bool isKnown(String value) => all.contains(value.trim());
}

/// Canonical keys of the seeded infrastructure nodes.
class CodingKeys {
  CodingKeys._();

  static String capability(String id) => 'capability:${id.trim()}';

  static const String fimEndpoint = 'endpoint:fim_1_5b';
  static const String codingEndpoint = 'endpoint:coding_3b';
  static const String onlineFallbackEndpoint = 'endpoint:fallback_online';

  static const String inlineAgent = 'codingagent:inline';
  static const String localAgent = 'codingagent:local';
  static const String architectAgent = 'codingagent:architect';

  static const String dartMcp = 'mcpserver:dart';
  static const String pythonMcp = 'mcpserver:python';
  static const String typescriptMcp = 'mcpserver:typescript';

  static String language(String id) => 'language:${id.trim().toLowerCase()}';

  static String mcpCapability(String id) => 'mcp:${id.trim()}';

  static const List<String> protectedPrefixes = [
    'capability:',
    'endpoint:',
    'codingagent:',
    'mcpserver:',
    'language:',
    'mcp:',
    'policy:',
  ];
}

/// Language identifiers used across detection, MCP routing and verification.
class CodingLanguage {
  CodingLanguage._();

  static const String dart = 'dart';
  static const String flutter = 'flutter';
  static const String python = 'python';
  static const String typescript = 'typescript';
  static const String javascript = 'javascript';
  static const String rust = 'rust';
  static const String go = 'go';

  static const Set<String> all = {
    dart,
    flutter,
    python,
    typescript,
    javascript,
    rust,
    go,
  };

  /// Maps a file extension (with or without leading dot) to a language id.
  static String? fromExtension(String extension) {
    switch (extension.replaceFirst('.', '').toLowerCase()) {
      case 'dart':
        return dart;
      case 'py':
      case 'pyi':
        return python;
      case 'ts':
      case 'tsx':
        return typescript;
      case 'js':
      case 'jsx':
      case 'mjs':
      case 'cjs':
        return javascript;
      case 'rs':
        return rust;
      case 'go':
        return go;
      default:
        return null;
    }
  }

  /// Languages that share a language server / MCP server with [language].
  static String family(String language) {
    switch (language) {
      case flutter:
        return dart;
      case javascript:
        return typescript;
      default:
        return language;
    }
  }
}
