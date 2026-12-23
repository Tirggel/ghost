// Ghost — Parser and vault-template resolver for plugin `mcp_config.json` files (Pure Dart).
//
// Security rules:
//  * Plugin MCP servers are strictly opt-in (`enabled` defaults to false until
//    explicitly listed in `config.plugins.enabledMcpServers`).
//  * `forwardVaultEnv` is always false for plugin servers — only declared
//    `envKeys` / `${VAULT:KEY}` references are forwarded.
//  * Internal/wallet vault keys (private keys, seeds, auth tokens, Binance
//    secrets) can never be referenced through `${VAULT:...}` templates.
//  * Secret values are never logged.

import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';

import 'mcp_server_config.dart';

final _log = Logger('Ghost.Coding.McpConfigParser');

final RegExp _vaultPlaceholderPattern = RegExp(r'\$\{VAULT:([A-Za-z0-9_.-]+)\}');
final RegExp _serverIdPattern = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$');

/// Vault keys that must never be forwarded to plugin MCP servers.
const Set<String> blockedMcpVaultKeys = {
  'auth_token',
  'client_token',
  'agent_config',
  'custom_agents_config',
  'migration_v1_done',
  'payment_card_transactions',
  'wallet_private_key',
  'wallet_seed',
  'wallet_mnemonic',
  'binance_secret_key',
};

/// Returns true if [vaultKey] is forbidden from being exposed to MCP servers.
bool isBlockedMcpVaultKey(String vaultKey) {
  final lower = vaultKey.trim().toLowerCase();
  return lower.isEmpty ||
      lower.startsWith('_') ||
      lower.startsWith('mcp_oauth_') ||
      blockedMcpVaultKeys.contains(lower);
}

/// Extracts all unique `${VAULT:KEY}` names referenced inside [input].
Set<String> extractVaultRefs(String input) {
  final refs = <String>{};
  for (final match in _vaultPlaceholderPattern.allMatches(input)) {
    final key = match.group(1)?.trim() ?? '';
    if (key.isNotEmpty) refs.add(key);
  }
  return refs;
}

/// Extracts all vault key names referenced by [config]'s `envKeys`,
/// `envTemplates`, and `headerTemplates`.
Set<String> referencedVaultKeys(McpServerConfig config) {
  final refs = <String>{};
  for (final key in config.envKeys) {
    final clean = key.trim();
    if (clean.isNotEmpty) refs.add(clean);
  }
  for (final value in config.envTemplates.values) {
    refs.addAll(extractVaultRefs(value));
  }
  for (final value in config.headerTemplates.values) {
    refs.addAll(extractVaultRefs(value));
  }
  return refs;
}

/// Resolves `${VAULT:KEY}` placeholders using [readVault].
///
/// Returns `null` when a referenced key is blocked, missing, or empty so
/// callers omit the env var / HTTP header instead of sending a literal
/// placeholder string.
Future<String?> resolveVaultTemplate(
  String template,
  Future<String?> Function(String key) readVault,
) async {
  final matches = _vaultPlaceholderPattern.allMatches(template).toList();
  if (matches.isEmpty) return template;

  final buffer = StringBuffer();
  var lastEnd = 0;
  for (final match in matches) {
    buffer.write(template.substring(lastEnd, match.start));
    final key = match.group(1)?.trim() ?? '';
    if (isBlockedMcpVaultKey(key)) {
      _log.warning('Blocked disallowed vault reference in MCP config: $key');
      return null;
    }
    final value = await readVault(key);
    if (value == null || value.isEmpty) {
      return null;
    }
    buffer.write(value);
    lastEnd = match.end;
  }
  buffer.write(template.substring(lastEnd));
  return buffer.toString();
}

/// Parses a plugin `mcp_config.json` file from disk.
Future<List<McpServerConfig>> parsePluginMcpFile({
  required String pluginName,
  required String filePath,
  Set<String> enabledServerKeys = const {},
}) async {
  final file = File(filePath);
  if (!await file.exists()) return const [];
  try {
    final raw = await file.readAsString();
    return parsePluginMcpJson(
      pluginName: pluginName,
      jsonContent: raw,
      enabledServerKeys: enabledServerKeys,
    );
  } catch (e) {
    _log.warning('Failed to read MCP config for plugin "$pluginName": $e');
    return const [];
  }
}

/// Parses a standard `mcp_config.json` string (`{ "mcpServers": { ... } }`).
List<McpServerConfig> parsePluginMcpJson({
  required String pluginName,
  required String jsonContent,
  Set<String> enabledServerKeys = const {},
}) {
  final cleanPlugin = pluginName.trim().toLowerCase();
  if (cleanPlugin.isEmpty) return const [];

  final Object? decoded;
  try {
    decoded = jsonDecode(jsonContent);
  } catch (e) {
    _log.warning('Malformed mcp_config.json in plugin "$cleanPlugin": $e');
    return const [];
  }

  if (decoded is! Map) return const [];
  final rawServers = decoded['mcpServers'];
  if (rawServers is! Map) return const [];

  final configs = <McpServerConfig>[];
  for (final entry in rawServers.entries) {
    final serverId = entry.key.toString().trim();
    if (!_serverIdPattern.hasMatch(serverId) || serverId.contains('..')) {
      _log.warning(
        'Skipping MCP server with invalid id "$serverId" in plugin "$cleanPlugin".',
      );
      continue;
    }
    if (entry.value is! Map) continue;
    final meta = Map<String, dynamic>.from(entry.value as Map);
    final canonicalKey = 'pluginmcp:$cleanPlugin:${serverId.toLowerCase()}';
    final parsed = _parseSingleEntry(
      canonicalKey: canonicalKey,
      pluginName: cleanPlugin,
      serverId: serverId,
      meta: meta,
      enabled: enabledServerKeys.contains(canonicalKey),
    );
    if (parsed != null) configs.add(parsed);
  }

  configs.sort((a, b) => a.canonicalKey.compareTo(b.canonicalKey));
  return configs;
}

McpServerConfig? _parseSingleEntry({
  required String canonicalKey,
  required String pluginName,
  required String serverId,
  required Map<String, dynamic> meta,
  required bool enabled,
}) {
  final url = (meta['url'] as String?)?.trim() ?? '';
  final command = (meta['command'] as String?)?.trim() ?? '';
  final rawTransport = meta['transport']?.toString().trim().toLowerCase() ?? '';
  final isHttp = rawTransport == 'http' ||
      rawTransport == 'streamable_http' ||
      rawTransport == 'streamable-http' ||
      (rawTransport.isEmpty && url.isNotEmpty);

  if (isHttp) {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      _log.warning('Skipping HTTP MCP server "$canonicalKey": invalid URL.');
      return null;
    }
  } else {
    if (command.isEmpty ||
        command.contains('\n') ||
        command.contains('\r') ||
        command.contains('\x00')) {
      _log.warning(
        'Skipping stdio MCP server "$canonicalKey": invalid command.',
      );
      return null;
    }
  }

  final rawCwd = (meta['cwd'] as String?)?.trim();
  if (rawCwd != null &&
      rawCwd.isNotEmpty &&
      rawCwd != 'workspace' &&
      rawCwd.split(RegExp(r'[\\/]')).contains('..')) {
    _log.warning(
      'Skipping MCP server "$canonicalKey": cwd contains path traversal.',
    );
    return null;
  }

  final envTemplates = _asStringMap(meta['env']);
  final headerTemplates = _asStringMap(meta['headers']);
  final envKeys = <String>{
    ..._asStringList(meta['envKeys']),
  };
  for (final val in envTemplates.values) {
    envKeys.addAll(extractVaultRefs(val));
  }
  for (final val in headerTemplates.values) {
    envKeys.addAll(extractVaultRefs(val));
  }

  // Filter disallowed vault keys from envKeys up front.
  final safeEnvKeys =
      envKeys.where((k) => !isBlockedMcpVaultKey(k)).toList()..sort();

  // Standard plugin `mcp_config.json` files omit `allowedTools`. When omitted
  // on an explicitly enabled plugin server, default to `['*']` so `mcp_call`
  // can invoke tools while `readOnlyTools` stays strictly explicit (empty =>
  // every tool requires HITL + System-1).
  final explicitAllowed = _asStringList(meta['allowedTools']);
  final allowedTools =
      meta.containsKey('allowedTools') ? explicitAllowed : const ['*'];

  final label = (meta['label'] as String?)?.trim().isNotEmpty == true
      ? (meta['label'] as String).trim()
      : (meta['name'] as String?)?.trim().isNotEmpty == true
          ? (meta['name'] as String).trim()
          : '$pluginName / $serverId';

  final args = _asStringList(meta['args']).where((arg) {
    return !arg.contains('\x00');
  }).toList();

  final oauthMap = meta['oauth'] is Map
      ? Map<String, dynamic>.from(meta['oauth'] as Map)
      : const <String, dynamic>{};
  final rawAuthRef =
      (oauthMap['authRef'] as String?)?.trim() ??
          (meta['authRef'] as String?)?.trim() ??
          '';
  final oauthClientId = (oauthMap['clientId'] as String?)?.trim();
  final oauthScopes = _asStringList(oauthMap['scopes']);

  return McpServerConfig(
    canonicalKey: canonicalKey,
    label: label,
    transport: isHttp ? McpTransport.http : McpTransport.stdio,
    command: isHttp ? '' : command,
    args: isHttp ? const [] : args,
    cwd: rawCwd == null || rawCwd.isEmpty ? 'workspace' : rawCwd,
    url: isHttp ? url : '',
    envKeys: safeEnvKeys,
    envTemplates: envTemplates,
    headerTemplates: headerTemplates,
    languages: _asStringList(meta['languages'])
        .map((l) => l.toLowerCase())
        .toSet(),
    categories: _asStringList(meta['categories'])
        .map((c) => c.toLowerCase())
        .toList(),
    lookupTools: _asStringList(meta['lookupTools']),
    verifyTools: _asStringList(meta['verifyTools']),
    readOnlyTools: _asStringList(meta['readOnlyTools']),
    allowedTools: allowedTools,
    idleTimeoutSeconds:
        _asInt(meta['idleTimeoutSeconds'], 120, min: 10, max: 3600),
    startupTimeoutMs:
        _asInt(meta['startupTimeoutMs'], 20000, min: 1000, max: 120000),
    callTimeoutMs:
        _asInt(meta['callTimeoutMs'], 60000, min: 1000, max: 900000),
    maxTools: _asInt(meta['maxTools'], 40, min: 1, max: 200),
    enabled: enabled,
    forwardVaultEnv: false,
    source: McpServerSource.plugin,
    pluginName: pluginName,
    authRef: rawAuthRef.isEmpty ? null : rawAuthRef,
    oauthClientId:
        oauthClientId == null || oauthClientId.isEmpty ? null : oauthClientId,
    oauthScopes: oauthScopes,
  );
}

Map<String, String> _asStringMap(Object? raw) {
  if (raw is! Map) return const {};
  final result = <String, String>{};
  for (final entry in raw.entries) {
    final key = entry.key.toString().trim();
    if (key.isEmpty ||
        key.contains('\n') ||
        key.contains('\r') ||
        key.contains('\x00')) {
      continue;
    }
    final value = entry.value?.toString() ?? '';
    if (value.contains('\n') || value.contains('\r') || value.contains('\x00')) {
      continue;
    }
    result[key] = value;
  }
  return result;
}

List<String> _asStringList(Object? raw) {
  if (raw is List) {
    return raw
        .map((e) => e?.toString().trim() ?? '')
        .where((e) => e.isNotEmpty)
        .toList();
  }
  if (raw is String && raw.trim().isNotEmpty) {
    return raw
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }
  return const [];
}

int _asInt(Object? raw, int fallback, {int? min, int? max}) {
  final value = raw is num
      ? raw.toInt()
      : int.tryParse(raw?.toString() ?? '') ?? fallback;
  var result = value;
  if (min != null && result < min) result = min;
  if (max != null && result > max) result = max;
  return result;
}
