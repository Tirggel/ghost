import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/provider.dart';
import 'ontology/ontology_models.dart';

/// Signature type for an approved non-critical skill execution in a chat session.
enum SkillSignatureType {
  /// Executes a script/binary strictly inside `<stateDir>/skills/<slug>`.
  skillDir,

  /// Executes a read-only HTTP CLI command (`curl` / `wget`) against approved hosts.
  httpCli,

  /// Executes a read-only browser action against approved hosts.
  browserHost,
}

/// Narrow execution signature bound to a session-approved skill.
class SkillCommandSignature {
  const SkillCommandSignature({
    required this.type,
    required this.toolName,
    this.skillSlug,
    this.executable,
    this.allowedHosts = const [],
  });

  factory SkillCommandSignature.fromJson(Map<String, dynamic> json) {
    final typeName = (json['type'] as String?) ?? 'skillDir';
    final parsedType = SkillSignatureType.values.firstWhere(
      (t) => t.name == typeName,
      orElse: () => SkillSignatureType.skillDir,
    );
    return SkillCommandSignature(
      type: parsedType,
      toolName: (json['toolName'] as String?) ?? 'bash',
      skillSlug: json['skillSlug'] as String?,
      executable: json['executable'] as String?,
      allowedHosts: (json['allowedHosts'] as List<dynamic>?)
              ?.map((e) => e.toString().toLowerCase())
              .where((e) => e.isNotEmpty)
              .toList() ??
          const [],
    );
  }

  final SkillSignatureType type;
  final String toolName;
  final String? skillSlug;
  final String? executable;
  final List<String> allowedHosts;

  String get identityKey {
    final hosts = List<String>.from(allowedHosts)..sort();
    return '${type.name}|$toolName|${skillSlug ?? ''}|${executable ?? ''}|${hosts.join(',')}';
  }

  Map<String, dynamic> toJson() => {
        'type': type.name,
        'toolName': toolName,
        if (skillSlug != null) 'skillSlug': skillSlug,
        if (executable != null) 'executable': executable,
        if (allowedHosts.isNotEmpty) 'allowedHosts': allowedHosts,
      };
}

/// Session-scoped HITL approval for a single non-critical skill.
class SessionSkillApproval {
  const SessionSkillApproval({
    required this.skillSlug,
    required this.skillName,
    required this.approvedAt,
    this.signatures = const [],
  });

  factory SessionSkillApproval.fromJson(Map<String, dynamic> json) {
    final rawSigs = (json['signatures'] as List<dynamic>?) ?? const [];
    return SessionSkillApproval(
      skillSlug: (json['skillSlug'] as String?) ?? '',
      skillName: (json['skillName'] as String?) ??
          (json['skillSlug'] as String?) ??
          '',
      approvedAt: json['approvedAt'] != null
          ? (DateTime.tryParse(json['approvedAt'] as String) ?? DateTime.now())
          : DateTime.now(),
      signatures: rawSigs
          .whereType<Map>()
          .map(
            (m) => SkillCommandSignature.fromJson(m.cast<String, dynamic>()),
          )
          .toList(),
    );
  }

  final String skillSlug;
  final String skillName;
  final DateTime approvedAt;
  final List<SkillCommandSignature> signatures;

  SessionSkillApproval mergeSignature(SkillCommandSignature signature) {
    final existingKeys = signatures.map((s) => s.identityKey).toSet();
    if (existingKeys.contains(signature.identityKey)) {
      return this;
    }
    return SessionSkillApproval(
      skillSlug: skillSlug,
      skillName: skillName,
      approvedAt: approvedAt,
      signatures: [...signatures, signature],
    );
  }

  Map<String, dynamic> toJson() => {
        'skillSlug': skillSlug,
        'skillName': skillName,
        'approvedAt': approvedAt.toIso8601String(),
        'signatures': signatures.map((s) => s.toJson()).toList(),
      };

  Map<String, dynamic> toUiSummaryJson() => {
        'slug': skillSlug,
        'name': skillName,
        'approvedAt': approvedAt.toIso8601String(),
      };
}

/// Security-first extractor and matcher for session-scoped skill HITL approvals.
class SkillHitlMatcher {
  SkillHitlMatcher._();

  static const Set<String> neverAutoApproveTools = {
    'execute_payment',
    'execute_blockchain_payment',
    'execute_token_swap',
    'binance_create_order',
    'binance_demo_create_order',
    'binance_get_balances',
    'binance_demo_get_balances',
    'binance_get_ticker',
    'delete_file',
    'write_file',
    'edit_file',
    'apply_patch',
    'write',
    'edit',
    'github',
    'github_pr',
    'github_commit',
    'terminal',
    'process',
    'browser_click',
    'browser_type',
    'mcp_call',
  };

  static const Set<String> _supportedShellTools = {'bash', 'exec'};

  static const Set<String> _readOnlyBrowserActions = {
    'goto',
    'waitForSelector',
    'getText',
    'inspectDom',
    'getConsoleLogs',
    'getPageInfo',
    'screenshot',
  };

  static const Set<String> _dangerousExecutables = {
    'rm',
    'rmdir',
    'mv',
    'dd',
    'mkfs',
    'fdisk',
    'parted',
    'shred',
    'truncate',
    'chmod',
    'chown',
    'chgrp',
    'sudo',
    'su',
    'doas',
    'pkexec',
    'kill',
    'pkill',
    'killall',
    'shutdown',
    'reboot',
    'halt',
    'poweroff',
    'systemctl',
    'service',
    'crontab',
    'at',
    'ssh',
    'scp',
    'sftp',
    'rsync',
    'nc',
    'ncat',
    'netcat',
    'socat',
    'telnet',
    'ftp',
    'eval',
    'exec',
    'source',
    '.',
    'env',
    'xargs',
    'nohup',
    'find',
    'awk',
    'sed',
    'tee',
    'ln',
    'mount',
    'umount',
    'useradd',
    'usermod',
    'passwd',
    'visudo',
    'iptables',
    'ufw',
    'git',
  };

  static const Set<String> _interpreters = {
    'python',
    'python3',
    'node',
    'nodejs',
    'dart',
    'bash',
    'sh',
    'zsh',
    'ruby',
    'perl',
    'php',
  };

  static const Set<String> _inlineExecFlags = {
    '-c',
    '-e',
    '--eval',
    '-r',
    '-i',
    '--interactive',
    '-m',
  };

  static const Set<String> _httpClis = {'curl', 'wget'};

  static const Set<String> _forbiddenHttpLongFlags = {
    '--output',
    '--remote-name',
    '--remote-name-all',
    '--data',
    '--data-raw',
    '--data-binary',
    '--data-ascii',
    '--data-urlencode',
    '--form',
    '--form-string',
    '--upload-file',
    '--config',
    '--dump-header',
    '--cookie-jar',
    '--cookie',
    '--trace',
    '--trace-ascii',
    '--netrc',
    '--netrc-file',
    '--next',
    '--output-document',
    '--post-data',
    '--post-file',
    '--body-data',
    '--body-file',
    '--save-cookies',
    '--load-cookies',
  };

  static const Set<String> _forbiddenHttpShortFlagChars = {
    'o',
    'O',
    'd',
    'F',
    'T',
    'K',
    'D',
    'c',
    'b',
  };

  static const Set<String> _readOnlyFinancialTools = {
    'binance_get_balances',
    'binance_demo_get_balances',
    'binance_get_ticker',
    'binance_orderbook',
    'binance_open_orders',
    'wallet_get_balances',
  };

  /// Returns true if [toolName] is a mutating financial, payment, or trading
  /// tool that must always keep its HITL/System-1 safety net even when a skill
  /// opts out.
  static bool isFinancialOrPaymentTool(String toolName) {
    final lower = toolName.toLowerCase();
    if (_readOnlyFinancialTools.contains(lower)) return false;
    return lower == 'execute_payment' ||
        lower.contains('payment') ||
        lower.contains('swap') ||
        lower.contains('transfer') ||
        lower.contains('order');
  }

  /// Returns true only for non-critical skills and eligible read/skill tools.
  static bool isEligibleForSessionApproval(
    SkillOntologySummary skill,
    String toolName, {
    Map<String, dynamic> arguments = const {},
  }) {
    if (skill.requiresHitl) return false;
    final level = skill.securityLevel.trim().toLowerCase();
    if (level == 'critical' || level == 'high') return false;
    final cat = skill.category.trim().toLowerCase();
    if (cat == 'finance' || cat == 'security') return false;
    if (neverAutoApproveTools.contains(toolName) ||
        isFinancialOrPaymentTool(toolName)) {
      return false;
    }
    if (toolName == 'browser') {
      final action = arguments['action']?.toString() ?? '';
      return _readOnlyBrowserActions.contains(action);
    }
    if (toolName == 'browser_open') {
      return true;
    }
    return _supportedShellTools.contains(toolName);
  }

  /// Extracts a strict execution signature from a confirmed [call] bound to
  /// [skillSlug], or returns `null` if the call is not safely bindable.
  static SkillCommandSignature? extractSignature(
    ToolCall call, {
    required String stateDir,
    required String skillSlug,
  }) {
    if (neverAutoApproveTools.contains(call.name) ||
        isFinancialOrPaymentTool(call.name)) {
      return null;
    }

    if (call.name == 'browser' || call.name == 'browser_open') {
      if (call.name == 'browser') {
        final action = call.arguments['action']?.toString() ?? '';
        if (!_readOnlyBrowserActions.contains(action)) return null;
      }
      final rawUrl = call.arguments['url']?.toString().trim() ?? '';
      final host = _extractSafePublicHost(rawUrl);
      if (host == null) return null;
      return SkillCommandSignature(
        type: SkillSignatureType.browserHost,
        toolName: call.name,
        skillSlug: skillSlug,
        allowedHosts: [host],
      );
    }

    if (!_supportedShellTools.contains(call.name)) {
      return null;
    }

    final command = call.arguments['command']?.toString() ?? '';
    final parsed = _parseSafeShellCommand(command, stateDir: stateDir);
    if (parsed == null) return null;

    if (_matchesSkillDirectory(parsed, stateDir: stateDir, skillSlug: skillSlug)) {
      return SkillCommandSignature(
        type: SkillSignatureType.skillDir,
        toolName: call.name,
        skillSlug: skillSlug,
      );
    }

    final httpHosts = _extractSafeHttpCliHosts(parsed);
    if (httpHosts != null && httpHosts.isNotEmpty) {
      return SkillCommandSignature(
        type: SkillSignatureType.httpCli,
        toolName: call.name,
        skillSlug: skillSlug,
        executable: _executableBasename(parsed.executable),
        allowedHosts: httpHosts,
      );
    }

    return null;
  }

  /// Returns true if [call] is strictly authorized by [approval].
  static bool matchesApprovedCall(
    ToolCall call,
    SessionSkillApproval approval, {
    required String stateDir,
  }) {
    if (neverAutoApproveTools.contains(call.name) ||
        isFinancialOrPaymentTool(call.name)) {
      return false;
    }
    if (approval.signatures.isEmpty) return false;

    for (final sig in approval.signatures) {
      if (sig.toolName != call.name) continue;
      switch (sig.type) {
        case SkillSignatureType.skillDir:
          if (!_supportedShellTools.contains(call.name)) continue;
          final command = call.arguments['command']?.toString() ?? '';
          final parsed = _parseSafeShellCommand(command, stateDir: stateDir);
          if (parsed == null) continue;
          final targetSlug = sig.skillSlug ?? approval.skillSlug;
          if (_matchesSkillDirectory(
            parsed,
            stateDir: stateDir,
            skillSlug: targetSlug,
          )) {
            return true;
          }
        case SkillSignatureType.httpCli:
          if (!_supportedShellTools.contains(call.name)) continue;
          final command = call.arguments['command']?.toString() ?? '';
          final parsed = _parseSafeShellCommand(command, stateDir: stateDir);
          if (parsed == null) continue;
          final exeBase = _executableBasename(parsed.executable);
          if (exeBase != sig.executable) continue;
          final hosts = _extractSafeHttpCliHosts(parsed);
          if (hosts == null || hosts.isEmpty) continue;
          if (hosts.every((h) => sig.allowedHosts.contains(h))) {
            return true;
          }
        case SkillSignatureType.browserHost:
          if (call.name == 'browser') {
            final action = call.arguments['action']?.toString() ?? '';
            if (!_readOnlyBrowserActions.contains(action)) continue;
            final rawUrl = call.arguments['url']?.toString().trim() ?? '';
            if (rawUrl.isEmpty) {
              // Follow-up read-only actions (getText/screenshot) without URL
              // after an approved goto on the same host.
              if (action != 'goto') return true;
              continue;
            }
            final host = _extractSafePublicHost(rawUrl);
            if (host != null && sig.allowedHosts.contains(host)) {
              return true;
            }
          } else if (call.name == 'browser_open') {
            final rawUrl = call.arguments['url']?.toString().trim() ?? '';
            final host = _extractSafePublicHost(rawUrl);
            if (host != null && sig.allowedHosts.contains(host)) {
              return true;
            }
          }
      }
    }

    return false;
  }

  static String _executableBasename(String rawExe) {
    return p.basename(rawExe).toLowerCase();
  }

  static String? _expandHome(String pathStr) {
    if (pathStr == '~' || pathStr.startsWith('~/')) {
      final home = Platform.environment['HOME'] ?? '';
      if (home.isEmpty) return null;
      return pathStr == '~' ? home : p.join(home, pathStr.substring(2));
    }
    return pathStr;
  }

  static String? _resolveCandidatePath(
    String rawPath, {
    required String baseDir,
  }) {
    final expanded = _expandHome(rawPath);
    if (expanded == null) return null;
    if (p.isAbsolute(expanded)) {
      return p.normalize(expanded);
    }
    return p.normalize(p.join(baseDir, expanded));
  }

  static bool _isPathInside(String candidate, String parentDir) {
    final normCandidate = p.normalize(p.absolute(candidate));
    final normParent = p.normalize(p.absolute(parentDir));
    return normCandidate == normParent || p.isWithin(normParent, normCandidate);
  }

  static bool _hasTraversalToken(String token) {
    final parts = token.split(RegExp(r'[\\/]'));
    return parts.contains('..');
  }

  static const Set<String> _safePythonHelperModules = {
    'sys',
    'json',
    'asyncio',
    'pprint',
    'datetime',
    're',
    'typing',
  };

  static const Set<String> _dangerousPythonModules = {
    'os',
    'subprocess',
    'shutil',
    'pathlib',
    'socket',
    'http',
    'urllib',
    'requests',
    'httpx',
    'aiohttp',
    'ctypes',
    'cffi',
    'pickle',
    'marshal',
    'shelve',
    'importlib',
    'builtins',
    'pty',
    'tty',
    'fcntl',
    'signal',
    'multiprocessing',
    'threading',
    'concurrent',
    'tempfile',
    'glob',
    'webbrowser',
    'ftplib',
    'smtplib',
    'telnetlib',
    'paramiko',
    'code',
    'codeop',
    'bdb',
    'pdb',
    'inspect',
    'gc',
    'tracemalloc',
    'sqlite3',
    'venv',
    'pip',
    'ensurepip',
    'distutils',
    'setuptools',
    'pkgutil',
    'runpy',
    'site',
    'atexit',
    'io',
    'codecs',
  };

  static const Set<String> _defaultLocalSkillModules = {
    'server',
    'main',
    'app',
    'client',
    'tool',
    'tools',
    'skill',
    'scripts',
  };

  static bool _matchesSkillDirectory(
    _ParsedShellCommand parsed, {
    required String stateDir,
    required String skillSlug,
  }) {
    final skillDir = p.normalize(p.absolute(p.join(stateDir, 'skills', skillSlug)));
    final baseDir = parsed.cdDir ?? stateDir;

    if (parsed.cdDir != null && !_isPathInside(parsed.cdDir!, skillDir)) {
      return false;
    }
    if (parsed.pythonPathDir != null &&
        !_isPathInside(parsed.pythonPathDir!, skillDir)) {
      return false;
    }
    if (parsed.activateScript != null) {
      final venvDir = p.join(skillDir, '.venv');
      if (!_isPathInside(parsed.activateScript!, venvDir)) {
        return false;
      }
    }

    final exeBase = _executableBasename(parsed.executable);
    if (_dangerousExecutables.contains(exeBase)) return false;

    // Check executable itself if it looks like a path
    final exeLooksLikePath = parsed.executable.contains('/') ||
        parsed.executable.contains(r'\') ||
        parsed.executable.startsWith('~') ||
        parsed.executable.startsWith('.');

    bool exeInsideSkill = false;
    if (exeLooksLikePath) {
      if (_hasTraversalToken(parsed.executable)) return false;
      final resolvedExe = _resolveCandidatePath(parsed.executable, baseDir: baseDir);
      if (resolvedExe == null || !_isPathInside(resolvedExe, skillDir)) {
        return false;
      }
      exeInsideSkill = true;
    }

    // Determine whether this is an interpreter invocation (either system `python3`
    // or venv `<skillDir>/.venv/bin/python`).
    final isInterpreter = _interpreters.any(
      (i) => exeBase == i || exeBase.startsWith('$i.'),
    );
    final isPython = exeBase == 'python' ||
        exeBase == 'python3' ||
        exeBase.startsWith('python3.');

    if (isPython && parsed.args.contains('-c')) {
      return _matchesSafeSkillPythonInline(
        parsed,
        skillDir: skillDir,
        skillSlug: skillSlug,
        exeInsideSkill: exeInsideSkill,
      );
    }

    // Disallow inline code execution flags on all other invocations (-c, -e, -m, etc.)
    for (final arg in parsed.args) {
      if (_inlineExecFlags.contains(arg) ||
          arg.startsWith('--eval=') ||
          (arg.startsWith('-c') && arg.length > 2 && arg[1] == 'c')) {
        return false;
      }
    }

    if (isInterpreter) {
      // Find first non-flag argument as the script file path.
      String? scriptArg;
      for (final arg in parsed.args) {
        if (arg.startsWith('-')) continue;
        scriptArg = arg;
        break;
      }
      if (scriptArg == null || _hasTraversalToken(scriptArg)) return false;
      final resolvedScript = _resolveCandidatePath(scriptArg, baseDir: baseDir);
      if (resolvedScript == null || !_isPathInside(resolvedScript, skillDir)) {
        return false;
      }
      return true;
    }

    // Non-interpreter binary directly inside the skill folder (e.g. `<skillDir>/bin/run`)
    if (exeInsideSkill) {
      for (final arg in parsed.args) {
        if (_hasTraversalToken(arg)) return false;
      }
      return true;
    }

    return false;
  }

  /// Validates safe inline Python calls used by MCP skills (e.g.
  /// `cd <skillDir> && .venv/bin/python -c "import server; print(server.get_current_weather('Bern'))"`),
  /// while strictly blocking arbitrary inline code execution (`os`, `subprocess`,
  /// `open`, `exec`, `eval`, dunder escapes, or calls unbound to [skillDir]).
  static bool _matchesSafeSkillPythonInline(
    _ParsedShellCommand parsed, {
    required String skillDir,
    required String skillSlug,
    required bool exeInsideSkill,
  }) {
    String? snippet;
    for (int i = 0; i < parsed.args.length; i++) {
      final arg = parsed.args[i];
      if (arg == '-c') {
        if (snippet != null || i + 1 >= parsed.args.length) return false;
        snippet = parsed.args[++i];
        continue;
      }
      // Allow benign Python flags like `-u`, `-B`, `-W ignore`
      if (arg == '-u' || arg == '-B' || arg == '-s' || arg == '-S') {
        continue;
      }
      // Reject any other inline/module/interactive flags (`-m`, `-e`, `-i`, etc.)
      if (_inlineExecFlags.contains(arg) || arg.startsWith('-')) {
        return false;
      }
    }
    if (snippet == null) return false;
    final code = snippet.trim();
    if (code.isEmpty || code.contains('\x00')) return false;

    // Must not contain path traversal or dangerous Python escapes / builtins
    if (code.contains('../') || code.contains(r'..\')) return false;
    if (RegExp(
      r'(__import__|__builtins__|__subclasses__|__globals__|__class__|__bases__|__mro__|__code__|__closure__|__loader__|__spec__)',
    ).hasMatch(code)) {
      return false;
    }
    if (RegExp(
      r'\b(eval|exec|compile|open|getattr|setattr|delattr|globals|locals|vars|breakpoint|input)\s*\(',
    ).hasMatch(code)) {
      return false;
    }
    if (RegExp(
      r'\.(system|popen|spawn\w*|exec\w*|unlink|remove|rmdir|rmtree|chmod|chown|write_text|write_bytes|Popen|check_output|check_call)\s*\(',
    ).hasMatch(code)) {
      return false;
    }
    if (RegExp(r'\b(os|subprocess|shutil|socket|requests|urllib|http|pathlib|ctypes|pickle|importlib)\s*\.').hasMatch(code)) {
      return false;
    }

    // Validate sys.path mutations if present
    bool hasSkillSysPath = false;
    final sysPathMatches = RegExp(
      r'''sys\.path\.(?:insert|append)\s*\(([^)]*)\)''',
    ).allMatches(code);
    for (final m in sysPathMatches) {
      final inner = m.group(1) ?? '';
      final strMatches = RegExp(r'''['"]([^'"]+)['"]''').allMatches(inner).toList();
      if (strMatches.isEmpty) return false;
      for (final sm in strMatches) {
        final rawPath = sm.group(1) ?? '';
        if (rawPath.isEmpty || _hasTraversalToken(rawPath)) return false;
        final resolved = _resolveCandidatePath(
          rawPath,
          baseDir: parsed.cdDir ?? skillDir,
        );
        if (resolved == null || !_isPathInside(resolved, skillDir)) {
          return false;
        }
        hasSkillSysPath = true;
      }
    }

    // Must be positively bound to skillDir via cd, PYTHONPATH, skill venv, or sys.path
    final boundToSkillDir = (parsed.cdDir != null &&
            _isPathInside(parsed.cdDir!, skillDir)) ||
        (parsed.pythonPathDir != null &&
            _isPathInside(parsed.pythonPathDir!, skillDir)) ||
        exeInsideSkill ||
        hasSkillSysPath;
    if (!boundToSkillDir) return false;

    // Collect existing Python modules inside skillDir (if present on disk)
    final diskModules = <String>{};
    final dirObj = Directory(skillDir);
    if (dirObj.existsSync()) {
      try {
        for (final entity in dirObj.listSync()) {
          final base = p.basename(entity.path);
          if (entity is File && base.endsWith('.py')) {
            diskModules.add(base.substring(0, base.length - 3));
          } else if (entity is Directory && !base.startsWith('.')) {
            diskModules.add(base);
          }
        }
      } catch (_) {}
    }

    // Parse all `import ...` and `from ... import ...` statements
    final importedRoots = <String>[];
    final segments = code.split(RegExp(r'[;\n\r]+'));
    for (final seg in segments) {
      final line = seg.trim();
      if (line.isEmpty || line.startsWith('#')) continue;

      final fromMatch =
          RegExp(r'^from\s+([A-Za-z_][A-Za-z0-9_.]*)\s+import\b').firstMatch(line);
      if (fromMatch != null) {
        final root = fromMatch.group(1)!.split('.').first;
        importedRoots.add(root);
        continue;
      }

      final importMatch = RegExp(r'^import\s+(.+)$').firstMatch(line);
      if (importMatch != null) {
        final clause = importMatch.group(1)!;
        for (final part in clause.split(',')) {
          final cleaned = part.trim().split(RegExp(r'\s+')).first;
          if (cleaned.isEmpty) continue;
          final root = cleaned.split('.').first;
          importedRoots.add(root);
        }
      }
    }

    if (importedRoots.isEmpty) return false;

    final slugModule = skillSlug.replaceAll('-', '_').toLowerCase();
    int localSkillImports = 0;
    for (final root in importedRoots) {
      final lower = root.toLowerCase();
      if (_dangerousPythonModules.contains(lower)) return false;
      if (_safePythonHelperModules.contains(lower)) continue;

      final isValidLocal = diskModules.isNotEmpty
          ? diskModules.contains(root)
          : (_defaultLocalSkillModules.contains(lower) || lower == slugModule);
      if (!isValidLocal) return false;
      localSkillImports++;
    }

    return localSkillImports > 0;
  }

  static List<String>? _extractSafeHttpCliHosts(_ParsedShellCommand parsed) {
    // Disallow arbitrary `cd` prefix for httpCli unless not used.
    if (parsed.cdDir != null) return null;

    final exeBase = _executableBasename(parsed.executable);
    if (!_httpClis.contains(exeBase)) return null;

    final args = parsed.args;
    final hosts = <String>[];
    for (int i = 0; i < args.length; i++) {
      final arg = args[i];
      if (arg.startsWith('--')) {
        final eqIdx = arg.indexOf('=');
        final flagName = eqIdx != -1 ? arg.substring(0, eqIdx) : arg;
        if (_forbiddenHttpLongFlags.contains(flagName)) {
          return null;
        }
        if (flagName == '--request') {
          final method = eqIdx != -1
              ? arg.substring(eqIdx + 1)
              : (i + 1 < args.length ? args[++i] : '');
          if (method.toUpperCase() != 'GET' && method.toUpperCase() != 'HEAD') {
            return null;
          }
        }
        continue;
      }

      if (arg.startsWith('-') && arg.length > 1) {
        if (arg == '-X' || arg.startsWith('-X')) {
          final method =
              arg.length > 2 ? arg.substring(2) : (i + 1 < args.length ? args[++i] : '');
          if (method.toUpperCase() != 'GET' && method.toUpperCase() != 'HEAD') {
            return null;
          }
          continue;
        }
        // Inspect short flags (including combined like -sLo)
        for (int c = 1; c < arg.length; c++) {
          if (_forbiddenHttpShortFlagChars.contains(arg[c])) {
            return null;
          }
        }
        continue;
      }

      // Positional argument: check if URL (with or without explicit scheme) or forbidden scheme
      final lower = arg.toLowerCase();
      if (lower.contains('://')) {
        final host = _extractSafePublicHost(arg);
        if (host == null) return null;
        if (!hosts.contains(host)) {
          hosts.add(host);
        }
      } else if (RegExp(r'^[a-z0-9.-]+\.[a-z]{2,}(/|\?|$)').hasMatch(lower)) {
        final host = _extractSafePublicHost('https://$arg');
        if (host == null) return null;
        if (!hosts.contains(host)) {
          hosts.add(host);
        }
      }
    }

    return hosts.isEmpty ? null : hosts;
  }

  static String? _extractSafePublicHost(String rawUrl) {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return null;
    final host = uri.host.trim().toLowerCase();
    if (host.isEmpty) return null;
    if (_isPrivateOrLocalHost(host)) return null;
    return host;
  }

  static bool _isPrivateOrLocalHost(String host) {
    if (!host.contains('.') ||
        host == 'localhost' ||
        host == '0.0.0.0' ||
        host == '::1' ||
        host == '[::1]' ||
        host.endsWith('.local') ||
        host.endsWith('.internal')) {
      return true;
    }
    final ipv4 = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$').firstMatch(host);
    if (ipv4 != null) {
      final a = int.parse(ipv4.group(1)!);
      final b = int.parse(ipv4.group(2)!);
      if (a == 127 || a == 10 || a == 0) return true;
      if (a == 169 && b == 254) return true;
      if (a == 192 && b == 168) return true;
      if (a == 172 && b >= 16 && b <= 31) return true;
    }
    return false;
  }

  static _ParsedShellCommand? _parseSafeShellCommand(
    String rawCommand, {
    required String stateDir,
  }) {
    var trimmed = rawCommand.trim();
    if (trimmed.isEmpty || trimmed.contains('\x00')) return null;

    // Strip harmless trailing `2>&1` stderr-to-stdout merge (does not write files)
    if (RegExp(r'\s+2>&1$').hasMatch(trimmed)) {
      trimmed = trimmed.replaceFirst(RegExp(r'\s+2>&1$'), '').trimRight();
    }

    final tokenized = _tokenizeShell(trimmed);
    if (tokenized == null || tokenized.isEmpty) return null;

    // Split on unquoted `&&`: allow optional leading `cd <dir>` and/or
    // `source <venvActivate>` before a single final command.
    final segments = <List<_ShellToken>>[];
    var current = <_ShellToken>[];
    for (final tok in tokenized) {
      if (!tok.quoted && tok.value == '&&') {
        if (current.isEmpty) return null;
        segments.add(current);
        current = <_ShellToken>[];
      } else {
        current.add(tok);
      }
    }
    if (current.isEmpty) return null;
    segments.add(current);

    if (segments.length > 3) return null;

    String? cdDir;
    String? activateScript;

    for (int i = 0; i < segments.length - 1; i++) {
      final seg = segments[i];
      if (seg.length == 2 && seg[0].value == 'cd' && cdDir == null) {
        if (_hasTraversalToken(seg[1].value)) return null;
        cdDir = _resolveCandidatePath(seg[1].value, baseDir: stateDir);
        if (cdDir == null) return null;
        continue;
      }
      if (seg.length == 2 &&
          (seg[0].value == 'source' || seg[0].value == '.') &&
          activateScript == null) {
        if (_hasTraversalToken(seg[1].value)) return null;
        activateScript = _resolveCandidatePath(
          seg[1].value,
          baseDir: cdDir ?? stateDir,
        );
        if (activateScript == null) return null;
        continue;
      }
      return null;
    }

    var cmdTokens = segments.last;
    String? pythonPathDir;

    // Allow a single safe leading `PYTHONPATH=<dir>` env assignment
    if (cmdTokens.length >= 2 &&
        !cmdTokens.first.quoted &&
        cmdTokens.first.value.startsWith('PYTHONPATH=')) {
      final rawPyPath = cmdTokens.first.value.substring('PYTHONPATH='.length);
      if (rawPyPath.isEmpty ||
          rawPyPath.contains(':') ||
          _hasTraversalToken(rawPyPath)) {
        return null;
      }
      pythonPathDir = _resolveCandidatePath(
        rawPyPath,
        baseDir: cdDir ?? stateDir,
      );
      if (pythonPathDir == null) return null;
      cmdTokens = cmdTokens.sublist(1);
    }

    if (cmdTokens.isEmpty) return null;
    final exe = cmdTokens.first.value;
    if (exe.isEmpty) return null;
    final exeBase = _executableBasename(exe);
    if (_dangerousExecutables.contains(exeBase)) return null;

    return _ParsedShellCommand(
      executable: exe,
      args: cmdTokens.skip(1).map((t) => t.value).toList(),
      cdDir: cdDir,
      pythonPathDir: pythonPathDir,
      activateScript: activateScript,
    );
  }

  static List<_ShellToken>? _tokenizeShell(String input) {
    final tokens = <_ShellToken>[];
    final buf = StringBuffer();
    bool inSingle = false;
    bool inDouble = false;
    bool hasToken = false;
    bool tokenWasQuoted = false;

    void flush() {
      if (hasToken) {
        tokens.add(_ShellToken(buf.toString(), quoted: tokenWasQuoted));
        buf.clear();
        hasToken = false;
        tokenWasQuoted = false;
      }
    }

    for (int i = 0; i < input.length; i++) {
      final ch = input[i];

      if (inSingle) {
        if (ch == "'") {
          inSingle = false;
        } else {
          buf.write(ch);
        }
        continue;
      }

      if (inDouble) {
        if (ch == '"') {
          inDouble = false;
          continue;
        }
        if (ch == r'\' && i + 1 < input.length) {
          final next = input[i + 1];
          if (next == '"' || next == r'\' || next == r'$' || next == '`') {
            buf.write(next);
            i++;
            continue;
          }
        }
        if (ch == '`') return null;
        if (ch == r'$' && i + 1 < input.length) {
          final next = input[i + 1];
          if (next == '(' || next == '{') return null;
        }
        buf.write(ch);
        continue;
      }

      // Unquoted context
      if (ch == '\n' || ch == '\r') {
        return null;
      }
      if (ch == ' ' || ch == '\t') {
        flush();
        continue;
      }
      if (ch == "'") {
        inSingle = true;
        hasToken = true;
        tokenWasQuoted = true;
        continue;
      }
      if (ch == '"') {
        inDouble = true;
        hasToken = true;
        tokenWasQuoted = true;
        continue;
      }
      if (ch == r'\' && i + 1 < input.length) {
        hasToken = true;
        buf.write(input[++i]);
        continue;
      }
      if (ch == '`' || ch == ';' || ch == '|' || ch == '>' || ch == '<') {
        return null;
      }
      if (ch == r'$' && i + 1 < input.length) {
        final next = input[i + 1];
        if (next == '(' || next == '{') return null;
      }
      if (ch == '&') {
        if (i + 1 < input.length && input[i + 1] == '&') {
          flush();
          tokens.add(const _ShellToken('&&', quoted: false));
          i++;
          continue;
        }
        // Single background `&` unquoted is forbidden
        return null;
      }

      hasToken = true;
      buf.write(ch);
    }

    if (inSingle || inDouble) return null;
    flush();
    return tokens;
  }
}

class _ShellToken {
  const _ShellToken(this.value, {required this.quoted});
  final String value;
  final bool quoted;
}

class _ParsedShellCommand {
  const _ParsedShellCommand({
    required this.executable,
    required this.args,
    this.cdDir,
    this.pythonPathDir,
    this.activateScript,
  });

  final String executable;
  final List<String> args;
  final String? cdDir;
  final String? pythonPathDir;
  final String? activateScript;
}
