// Ghost — Curated MCP Catalog Presets (Pure Dart).
//
// All presets reference verified official upstream servers only — no archived
// or deprecated packages, and no embedded secrets. Installing a preset creates
// a standard reversible plugin bundle under `~/.ghost/plugins/mcp-<id>/` with
// `${VAULT:KEY}` placeholders; the MCP server itself stays disabled until the
// user explicitly opts in under Toolbox → Coding & MCP.

import 'dart:convert';

import '../coding/mcp/mcp_config_parser.dart';

/// Vault secret/config key requested when installing a catalog preset.
class McpCatalogVaultKey {
  const McpCatalogVaultKey({
    required this.key,
    required this.label,
    this.hint = '',
    this.required = false,
    this.secret = true,
  });

  final String key;
  final String label;
  final String hint;
  final bool required;
  final bool secret;

  Map<String, dynamic> toJson() => {
        'key': key,
        'label': label,
        'hint': hint,
        'required': required,
        'secret': secret,
      };
}

/// Curated MCP integration preset installable as a Ghost plugin bundle.
class McpCatalogPreset {
  const McpCatalogPreset({
    required this.id,
    required this.displayName,
    required this.descriptionDe,
    required this.descriptionEn,
    required this.category,
    required this.transport,
    this.command = '',
    this.args = const [],
    this.url = '',
    this.env = const {},
    this.headers = const {},
    this.categories = const [],
    this.readOnlyTools = const [],
    this.vaultKeys = const [],
    this.requiresOAuth = false,
    this.oauthAuthRef,
    this.oauthScopes = const [],
    this.officialSource = '',
  });

  final String id;
  final String displayName;
  final String descriptionDe;
  final String descriptionEn;

  /// Top-level catalog filter bucket: `developer`, `database`, or `comms`.
  final String category;

  /// `stdio` or `http`.
  final String transport;
  final String command;
  final List<String> args;
  final String url;
  final Map<String, String> env;
  final Map<String, String> headers;
  final List<String> categories;
  final List<String> readOnlyTools;
  final List<McpCatalogVaultKey> vaultKeys;

  /// True when the official upstream endpoint requires OAuth 2.1.
  final bool requiresOAuth;
  final String? oauthAuthRef;
  final List<String> oauthScopes;
  final String officialSource;

  String get pluginName => 'mcp-$id';
  String get serverKey => 'pluginmcp:$pluginName:$id';

  Set<String> get allowedVaultKeyNames =>
      vaultKeys.map((k) => k.key).where((k) => !isBlockedMcpVaultKey(k)).toSet();

  /// Generates the reversible plugin bundle files (`plugin.json` +
  /// `mcp_config.json`) containing only `${VAULT:...}` placeholders.
  Map<String, String> toPluginFiles() {
    final serverEntry = <String, dynamic>{
      'label': displayName,
      'transport': transport,
      if (transport == 'stdio') ...{
        'command': command,
        'args': args,
        if (env.isNotEmpty) 'env': env,
      } else ...{
        'url': url,
        if (headers.isNotEmpty) 'headers': headers,
        if (requiresOAuth && oauthAuthRef != null)
          'oauth': {
            'authRef': oauthAuthRef,
            if (oauthScopes.isNotEmpty) 'scopes': oauthScopes,
          },
      },
      if (categories.isNotEmpty) 'categories': categories,
      if (readOnlyTools.isNotEmpty) 'readOnlyTools': readOnlyTools,
    };

    final pluginJson = jsonEncode({
      'name': pluginName,
      'displayName': displayName,
      'description': descriptionEn,
      'version': '1.0.0',
      'author': 'Ghost MCP Catalog',
      if (officialSource.isNotEmpty) 'source': officialSource,
    });

    final mcpConfigJson = jsonEncode({
      'mcpServers': {
        id: serverEntry,
      },
    });

    return {
      'plugin.json': '$pluginJson\n',
      'mcp_config.json': '$mcpConfigJson\n',
    };
  }

  Map<String, dynamic> toJson({
    bool installed = false,
    bool enabled = false,
    List<String> missingVaultKeys = const [],
    Map<String, dynamic>? oauth,
  }) =>
      {
        'id': id,
        'pluginName': pluginName,
        'serverKey': serverKey,
        'displayName': displayName,
        'descriptionDe': descriptionDe,
        'descriptionEn': descriptionEn,
        'category': category,
        'transport': transport,
        'command': command,
        'args': args,
        'url': url,
        'categories': categories,
        'vaultKeys': vaultKeys.map((k) => k.toJson()).toList(),
        'requiresOAuth': requiresOAuth,
        if (oauthAuthRef != null) 'authRef': oauthAuthRef,
        if (oauth != null) 'oauth': oauth,
        'officialSource': officialSource,
        'installed': installed,
        'enabled': enabled,
        'missingVaultKeys': missingVaultKeys,
      };
}

/// Official curated MCP catalog for Ghost.
class McpCatalog {
  McpCatalog._();

  static const List<McpCatalogPreset> presets = [
    McpCatalogPreset(
      id: 'context7',
      displayName: 'Context7',
      descriptionDe:
          'Aktuelle, versionsgenaue Bibliotheks-Doku und Code-Beispiele on demand (Upstash @upstash/context7-mcp). API-Key optional für höhere Limits.',
      descriptionEn:
          'Up-to-date, version-specific library docs and code examples on demand (Upstash @upstash/context7-mcp). API key optional for higher rate limits.',
      category: 'developer',
      transport: 'stdio',
      command: 'npx',
      args: ['-y', '@upstash/context7-mcp@latest'],
      env: {
        'CONTEXT7_API_KEY': r'${VAULT:CONTEXT7_API_KEY}',
      },
      categories: ['developer', 'docs', 'coding'],
      vaultKeys: [
        McpCatalogVaultKey(
          key: 'CONTEXT7_API_KEY',
          label: 'Context7 API Key (optional)',
          hint: 'ctx7sk-...',
          required: false,
        ),
      ],
      officialSource: 'https://github.com/upstash/context7',
    ),
    McpCatalogPreset(
      id: 'playwright',
      displayName: 'Playwright',
      descriptionDe:
          'Browser-Automatisierung und E2E-Tests über Accessibility-Snapshots (Microsoft @playwright/mcp, isoliert & headless). Kein API-Key nötig.',
      descriptionEn:
          'Browser automation and E2E testing via accessibility snapshots (Microsoft @playwright/mcp, isolated & headless). No API key required.',
      category: 'developer',
      transport: 'stdio',
      command: 'npx',
      args: ['-y', '@playwright/mcp@latest', '--isolated', '--headless'],
      categories: ['developer', 'browser', 'testing'],
      officialSource: 'https://github.com/microsoft/playwright-mcp',
    ),
    McpCatalogPreset(
      id: 'github',
      displayName: 'GitHub (Remote MCP)',
      descriptionDe:
          'Offizieller gehosteter GitHub-MCP-Server (Issues, PRs, Repos) als Ergänzung zum lokalen gh-CLI. Benötigt einen GitHub PAT im Vault.',
      descriptionEn:
          'Official hosted GitHub MCP server (issues, PRs, repos) complementing the local gh CLI. Requires a GitHub PAT stored in the Vault.',
      category: 'developer',
      transport: 'http',
      url: 'https://api.githubcopilot.com/mcp/',
      headers: {
        'Authorization': r'Bearer ${VAULT:GITHUB_PERSONAL_ACCESS_TOKEN}',
      },
      categories: ['developer', 'git'],
      vaultKeys: [
        McpCatalogVaultKey(
          key: 'GITHUB_PERSONAL_ACCESS_TOKEN',
          label: 'GitHub Personal Access Token',
          hint: 'ghp_... / github_pat_...',
          required: true,
        ),
      ],
      officialSource: 'https://github.com/github/github-mcp-server',
    ),
    McpCatalogPreset(
      id: 'postgres',
      displayName: 'PostgreSQL (Microsoft MCP)',
      descriptionDe:
          'Offizieller @microsoft/postgres-mcp Server (ersetzt das archivierte Referenz-Paket). Nutze zwingend eine dedizierte Read-Only-DB-Rolle bzw. ein --access-mode ro Profil.',
      descriptionEn:
          'Official @microsoft/postgres-mcp server (replaces the archived reference package). Always use a dedicated read-only database role or an --access-mode ro profile.',
      category: 'database',
      transport: 'stdio',
      command: 'npx',
      args: ['-y', '@microsoft/postgres-mcp', 'run'],
      env: {
        'DATABASE_URL': r'${VAULT:POSTGRES_DATABASE_URL}',
      },
      categories: ['database', 'sql'],
      vaultKeys: [
        McpCatalogVaultKey(
          key: 'POSTGRES_DATABASE_URL',
          label: 'DATABASE_URL (optional bei OS-Keyring-Profil)',
          hint: 'postgresql://readonly:pass@localhost:5432/db',
          required: false,
        ),
      ],
      officialSource: 'https://github.com/microsoft/postgres-mcp',
    ),
    McpCatalogPreset(
      id: 'supabase',
      displayName: 'Supabase (Remote MCP)',
      descriptionDe:
          'Offizieller gehosteter Supabase-MCP-Server mit OAuth 2.1 (PKCE). Installieren und per Browser verbinden.',
      descriptionEn:
          'Official hosted Supabase MCP server using OAuth 2.1 (PKCE). Install and connect via your browser.',
      category: 'database',
      transport: 'http',
      url: 'https://mcp.supabase.com/mcp',
      categories: ['database', 'backend'],
      requiresOAuth: true,
      oauthAuthRef: 'supabase',
      officialSource: 'https://supabase.com/docs/guides/getting-started/mcp',
    ),
    McpCatalogPreset(
      id: 'slack',
      displayName: 'Slack (Remote MCP)',
      descriptionDe:
          'Offizieller gehosteter Slack-MCP-Server (ersetzt das archivierte @modelcontextprotocol/server-slack). Nutzt OAuth 2.1 (PKCE).',
      descriptionEn:
          'Official hosted Slack MCP server (replaces archived @modelcontextprotocol/server-slack). Uses OAuth 2.1 (PKCE).',
      category: 'comms',
      transport: 'http',
      url: 'https://mcp.slack.com/mcp',
      categories: ['comms', 'work'],
      requiresOAuth: true,
      oauthAuthRef: 'slack',
      officialSource: 'https://mcp.slack.com/mcp',
    ),
  ];

  static McpCatalogPreset? findById(String id) {
    final clean = id.trim().toLowerCase();
    for (final preset in presets) {
      if (preset.id == clean) return preset;
    }
    return null;
  }
}
