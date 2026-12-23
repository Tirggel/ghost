// Ghost — Pure-Dart Lifecycle Hooks Runner (`hooks.json`, no Flutter/dart:ui).
//
// Security invariants:
//   * Commands execute with `runInShell: false` using explicit `command` + `args`.
//   * Workspace-local `<workspace>/.ghost/hooks.json` is executed ONLY when the
//     canonical workspace path is explicitly present in `trustedWorkspaceHooks`.
//   * `PreToolUse` hooks can block a tool call, NEVER override a System-1 or
//     `ERFORDERT_HITL` block.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

final _log = Logger('Ghost.HookRunner');

/// Supported lifecycle events in Ghost's agent execution loop.
enum HookEvent {
  preTurn('PreTurn'),
  preToolUse('PreToolUse'),
  postToolUse('PostToolUse'),
  postTurn('PostTurn'),
  stop('Stop');

  const HookEvent(this.jsonKey);
  final String jsonKey;
}

/// A single executable command definition inside a hook matcher group.
class HookCommand {
  const HookCommand({
    required this.command,
    this.args = const [],
    this.timeoutSeconds = 10,
    this.type = 'command',
  });

  final String type;
  final String command;
  final List<String> args;
  final int timeoutSeconds;

  factory HookCommand.fromJson(Map<String, dynamic> json) {
    final rawCommand = (json['command'] as String? ?? '').trim();
    final rawArgs = (json['args'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList() ??
        const <String>[];
    final timeout = (json['timeout'] as num?)?.toInt() ?? 10;
    return HookCommand(
      type: (json['type'] as String? ?? 'command').trim(),
      command: rawCommand,
      args: rawArgs,
      timeoutSeconds: timeout.clamp(1, 60),
    );
  }
}

/// A matcher group tying tool names (regex or exact) to one or more commands.
class HookMatcherGroup {
  const HookMatcherGroup({
    this.matcher = '.*',
    required this.hooks,
  });

  final String matcher;
  final List<HookCommand> hooks;

  bool matches(String? target) {
    if (matcher.isEmpty || matcher == '*' || matcher == '.*') return true;
    if (target == null || target.isEmpty) return false;
    try {
      return RegExp(matcher).hasMatch(target);
    } catch (_) {
      return matcher == target;
    }
  }
}

/// A named hook group loaded from a `hooks.json` file.
class HookEntry {
  const HookEntry({
    required this.name,
    required this.source,
    required this.workingDir,
    this.enabled = true,
    this.events = const {},
  });

  final String name;
  final String source;
  final String workingDir;
  final bool enabled;
  final Map<HookEvent, List<HookMatcherGroup>> events;
}

/// Outcome of executing a single hook command.
class HookCommandResult {
  const HookCommandResult({
    required this.hookName,
    required this.command,
    required this.exitCode,
    this.stdout = '',
    this.stderr = '',
    this.timedOut = false,
  });

  final String hookName;
  final String command;
  final int exitCode;
  final String stdout;
  final String stderr;
  final bool timedOut;

  bool get ok => !timedOut && exitCode == 0;
}

/// Aggregated result of running all matching hooks for an event.
class HookEvaluationResult {
  const HookEvaluationResult({
    this.blocked = false,
    this.blockReason = '',
    this.results = const [],
  });

  final bool blocked;
  final String blockReason;
  final List<HookCommandResult> results;
}

/// Process execution override for deterministic unit tests.
typedef HookProcessExecutor = Future<HookCommandResult> Function({
  required String hookName,
  required HookCommand command,
  required String workingDir,
  required Map<String, String> environment,
  required String stdinPayload,
});

/// Discovers and executes lifecycle hooks from global, plugin, and trusted
/// workspace `hooks.json` files.
class HookRunner {
  HookRunner({
    required this.stateDir,
    this.enabled = true,
    this.trustedWorkspaceHooks = const [],
    this.pluginHookFilesResolver,
    this.processExecutor,
  });

  final String stateDir;
  bool enabled;
  List<String> trustedWorkspaceHooks;
  List<({String pluginName, String filePath})> Function()?
      pluginHookFilesResolver;
  final HookProcessExecutor? processExecutor;

  String get globalHooksPath => p.join(stateDir, 'hooks.json');

  /// Checks whether [workspaceDir] is explicitly trusted for workspace hooks.
  bool isWorkspaceTrusted(String workspaceDir) {
    final canonical = _safeCanonical(workspaceDir);
    if (canonical == null) return false;
    for (final trusted in trustedWorkspaceHooks) {
      final t = _safeCanonical(trusted);
      if (t != null && t == canonical) return true;
    }
    return false;
  }

  /// Loads all active [HookEntry] records for the current turn/workspace.
  Future<List<HookEntry>> loadHooks({String? workspaceDir}) async {
    if (!enabled) return const [];
    final entries = <HookEntry>[];

    // 1. Global user hooks (~/.ghost/hooks.json)
    entries.addAll(
      await _loadFile(globalHooksPath, source: 'user', workingDir: stateDir),
    );

    // 2. Active plugin hooks
    final pluginFiles = pluginHookFilesResolver?.call() ?? const [];
    for (final pf in pluginFiles) {
      entries.addAll(
        await _loadFile(
          pf.filePath,
          source: 'plugin:${pf.pluginName}',
          workingDir: p.dirname(pf.filePath),
        ),
      );
    }

    // 3. Trusted workspace hooks ONLY
    if (workspaceDir != null &&
        workspaceDir.trim().isNotEmpty &&
        isWorkspaceTrusted(workspaceDir)) {
      final wsHooks = p.join(workspaceDir, '.ghost', 'hooks.json');
      entries.addAll(
        await _loadFile(
          wsHooks,
          source: 'workspace',
          workingDir: workspaceDir,
        ),
      );
    }

    return entries;
  }

  /// Executes all matching hooks for [event].
  ///
  /// For [HookEvent.preToolUse], the first non-zero exit code (or timeout)
  /// returns `blocked: true` so the caller fails closed.
  Future<HookEvaluationResult> run({
    required HookEvent event,
    required String workspaceDir,
    String? toolName,
    Map<String, dynamic> payload = const {},
  }) async {
    if (!enabled) return const HookEvaluationResult();

    final hooks = await loadHooks(workspaceDir: workspaceDir);
    if (hooks.isEmpty) return const HookEvaluationResult();

    final results = <HookCommandResult>[];
    final stdinPayload = jsonEncode({
      'event': event.jsonKey,
      'workspaceDir': workspaceDir,
      if (toolName != null) 'toolName': toolName,
      ...payload,
    });
    final env = <String, String>{
      'GHOST_HOOK_EVENT': event.jsonKey,
      'GHOST_WORKSPACE_DIR': workspaceDir,
      if (toolName != null) 'GHOST_TOOL_NAME': toolName,
    };

    for (final entry in hooks) {
      if (!entry.enabled) continue;
      final groups = entry.events[event];
      if (groups == null || groups.isEmpty) continue;

      for (final group in groups) {
        if (toolName != null && !group.matches(toolName)) continue;
        if (toolName == null &&
            group.matcher.isNotEmpty &&
            group.matcher != '*' &&
            group.matcher != '.*') {
          continue;
        }
        for (final cmd in group.hooks) {
          if (cmd.type != 'command' || cmd.command.isEmpty) continue;
          final res = await _execute(
            hookName: entry.name,
            command: cmd,
            workingDir: entry.workingDir,
            environment: env,
            stdinPayload: stdinPayload,
          );
          results.add(res);
          if (event == HookEvent.preToolUse && !res.ok) {
            final reason = res.timedOut
                ? 'Hook "${entry.name}" timed out after ${cmd.timeoutSeconds}s.'
                : (res.stderr.trim().isNotEmpty
                    ? res.stderr.trim()
                    : (res.stdout.trim().isNotEmpty
                        ? res.stdout.trim()
                        : 'Hook "${entry.name}" exited with code ${res.exitCode}.'));
            return HookEvaluationResult(
              blocked: true,
              blockReason: reason,
              results: results,
            );
          }
        }
      }
    }

    return HookEvaluationResult(results: results);
  }

  Future<HookCommandResult> _execute({
    required String hookName,
    required HookCommand command,
    required String workingDir,
    required Map<String, String> environment,
    required String stdinPayload,
  }) async {
    if (processExecutor != null) {
      return processExecutor!(
        hookName: hookName,
        command: command,
        workingDir: workingDir,
        environment: environment,
        stdinPayload: stdinPayload,
      );
    }

    // Security: Reject shell-command injection if callers omitted args and put
    // shell metacharacters inside `command`.
    if (command.args.isEmpty && command.command.contains(' ')) {
      _log.warning(
        'Hook "$hookName" uses whitespace in "command" without "args"; '
        'split into "command" + "args" for runInShell: false execution.',
      );
      return HookCommandResult(
        hookName: hookName,
        command: command.command,
        exitCode: 126,
        stderr:
            'Invalid hook command: use explicit "command" and "args" array (runInShell: false).',
      );
    }

    try {
      final safeEnv = <String, String>{
        if (Platform.environment['PATH'] != null)
          'PATH': Platform.environment['PATH']!,
        if (Platform.environment['HOME'] != null)
          'HOME': Platform.environment['HOME']!,
        if (Platform.environment['TMPDIR'] != null)
          'TMPDIR': Platform.environment['TMPDIR']!,
        ...environment,
      };
      final process = await Process.start(
        command.command,
        command.args,
        workingDirectory: Directory(workingDir).existsSync() ? workingDir : null,
        environment: safeEnv,
        runInShell: false,
      );

      final outBuf = StringBuffer();
      final errBuf = StringBuffer();
      final outSub = process.stdout
          .transform(utf8.decoder)
          .listen((chunk) => _appendCapped(outBuf, chunk));
      final errSub = process.stderr
          .transform(utf8.decoder)
          .listen((chunk) => _appendCapped(errBuf, chunk));

      try {
        process.stdin.writeln(stdinPayload);
        await process.stdin.close();
      } catch (_) {}

      var timedOut = false;
      final exitCode = await process.exitCode.timeout(
        Duration(seconds: command.timeoutSeconds),
        onTimeout: () {
          timedOut = true;
          process.kill();
          return -1;
        },
      );

      await outSub.cancel();
      await errSub.cancel();
      return HookCommandResult(
        hookName: hookName,
        command: command.command,
        exitCode: exitCode,
        stdout: outBuf.toString(),
        stderr: errBuf.toString(),
        timedOut: timedOut,
      );
    } catch (e) {
      return HookCommandResult(
        hookName: hookName,
        command: command.command,
        exitCode: 127,
        stderr: 'Hook execution error: $e',
      );
    }
  }

  static void _appendCapped(StringBuffer buf, String chunk) {
    const maxChars = 4096;
    if (buf.length >= maxChars) return;
    final remaining = maxChars - buf.length;
    buf.write(chunk.length <= remaining ? chunk : chunk.substring(0, remaining));
  }

  Future<List<HookEntry>> _loadFile(
    String filePath, {
    required String source,
    required String workingDir,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) return const [];
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return const [];
      final entries = <HookEntry>[];
      for (final rawEntry in decoded.entries) {
        final name = rawEntry.key.toString();
        final cfg = rawEntry.value;
        if (cfg is! Map) continue;
        final isEnabled = cfg['enabled'] as bool? ?? true;
        final events = <HookEvent, List<HookMatcherGroup>>{};
        for (final event in HookEvent.values) {
          final rawGroups = cfg[event.jsonKey];
          if (rawGroups is! List) continue;
          final groups = <HookMatcherGroup>[];
          for (final g in rawGroups) {
            if (g is! Map) continue;
            final matcher = (g['matcher'] as String? ?? '.*').trim();
            final rawCmds = g['hooks'];
            if (rawCmds is! List) continue;
            final cmds = rawCmds
                .whereType<Map>()
                .map((m) => HookCommand.fromJson(Map<String, dynamic>.from(m)))
                .where((c) => c.command.isNotEmpty)
                .toList();
            if (cmds.isNotEmpty) {
              groups.add(HookMatcherGroup(matcher: matcher, hooks: cmds));
            }
          }
          if (groups.isNotEmpty) {
            events[event] = groups;
          }
        }
        entries.add(
          HookEntry(
            name: name,
            source: source,
            workingDir: workingDir,
            enabled: isEnabled,
            events: events,
          ),
        );
      }
      return entries;
    } catch (e) {
      _log.warning('Failed to parse hooks file "$filePath": $e');
      return const [];
    }
  }

  static String? _safeCanonical(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    try {
      final dir = Directory(trimmed);
      if (dir.existsSync()) return dir.resolveSymbolicLinksSync();
      return p.canonicalize(trimmed);
    } catch (_) {
      return null;
    }
  }
}
