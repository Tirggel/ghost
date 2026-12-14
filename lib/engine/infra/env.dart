// Ghost — Environment variable access with fallback chains.

import 'dart:io';
import 'package:path/path.dart' as p;

/// Provides access to environment variables with defaults and config
/// fallback chains: Config → Env Variable → Default.
class Env {
  Env._();

  /// Environment variable prefix for Ghost.
  static const String prefix = 'FLUTTERGHOST_';

  /// Get an environment variable with optional default.
  static String? get(String key, {String? defaultValue}) {
    return Platform.environment[key] ?? defaultValue;
  }

  /// Get a prefixed Ghost environment variable.
  static String? getGhost(String key, {String? defaultValue}) {
    return get('$prefix$key', defaultValue: defaultValue);
  }

  /// Check if an environment variable is set.
  static bool has(String key) {
    return Platform.environment.containsKey(key);
  }

  // --- Well-known environment variables ---

  /// Anthropic API key.
  static String? get anthropicKey =>
      getGhost('ANTHROPIC_KEY') ?? get('ANTHROPIC_API_KEY');

  /// OpenAI API key.
  static String? get openaiKey =>
      getGhost('OPENAI_KEY') ?? get('OPENAI_API_KEY');

  /// State directory override.
  static String? get stateDir => getGhost('STATE_DIR');

  /// Workspace directory override.
  static String? get workspaceDir => getGhost('WORKSPACE_DIR');

  /// Gateway port override.
  static int? get gatewayPort {
    final raw = getGhost('GATEWAY_PORT');
    if (raw == null) return null;
    return int.tryParse(raw);
  }

  /// Gateway auth token override.
  static String? get authToken => getGhost('AUTH_TOKEN');

  /// Home directory.
  static String get homeDir {
    return Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        '.';
  }

  /// Default Ghost state directory.
  static String get defaultStateDir {
    return stateDir ?? '$homeDir/.ghost';
  }

  /// Default workspace directory.
  static String get defaultWorkspaceDir {
    return workspaceDir ?? '$defaultStateDir/workspace';
  }


  /// Path to the scripts directory.
  static String get scriptsDir {
    // 1. Try environment variable first
    final envDir = getGhost('SCRIPTS_DIR');
    if (envDir != null) return envDir;

    // 2. Try relative to CWD (usually works in dev if running from root)
    final cwdScripts = Directory(p.join(Directory.current.path, 'scripts'));
    if (cwdScripts.existsSync()) return cwdScripts.path;

    // 3. Try relative to compiled executable (Linux/Windows bundle or macOS .app)
    final resolvedExeDir = p.dirname(Platform.resolvedExecutable);
    final bundleScripts = Directory(p.join(resolvedExeDir, 'scripts'));
    if (bundleScripts.existsSync()) return bundleScripts.path;

    if (Platform.isMacOS) {
      final macResourcesScripts = Directory(
        p.normalize(p.join(resolvedExeDir, '..', 'Resources', 'scripts')),
      );
      final macOuterScripts = Directory(
        p.normalize(p.join(resolvedExeDir, '..', '..', '..', 'scripts')),
      );
      if (macOuterScripts.existsSync() &&
          (!macResourcesScripts.existsSync() ||
              Directory(p.join(macOuterScripts.path, '.venv')).existsSync() ||
              Directory(p.join(macOuterScripts.path, 'models')).existsSync())) {
        return macOuterScripts.path;
      }
      if (macResourcesScripts.existsSync()) return macResourcesScripts.path;
      if (macOuterScripts.existsSync()) return macOuterScripts.path;
    }

    // 4. Try relative to Platform.script (standard for compiled/snapshot runs)
    // We go up 2 levels from lib/main.dart or bin/exe
    final scriptPath = Platform.script.toFilePath();
    final exeDir = p.dirname(p.dirname(scriptPath));
    final exeScripts = Directory(p.join(exeDir, 'scripts'));
    if (exeScripts.existsSync()) return exeScripts.path;

    // 4. Last ditch effort: look for a known project path if we are peter
    if (Platform.environment['USER'] == 'peter') {
      final peterPath = '/home/peter/Developer/flutter-dev/ghost/scripts';
      if (Directory(peterPath).existsSync()) return peterPath;
    }

    // Fallback to the old logic
    return p.join(exeDir, 'scripts');
  }

  /// Resolves the preferred Python interpreter, prioritizing `scripts/.venv`
  /// and workspace `.venv` before falling back to system `python`/`python3`.
  static String resolvePythonExecutable() {
    final dir = scriptsDir;
    final venvBin = Platform.isWindows
        ? p.join(dir, '.venv', 'Scripts', 'python.exe')
        : p.join(dir, '.venv', 'bin', 'python');
    if (File(venvBin).existsSync()) {
      return venvBin;
    }

    final rootVenv = Platform.isWindows
        ? p.join(Directory.current.path, '.venv', 'Scripts', 'python.exe')
        : p.join(Directory.current.path, '.venv', 'bin', 'python');
    if (File(rootVenv).existsSync()) {
      return rootVenv;
    }

    return Platform.isWindows ? 'python' : 'python3';
  }
}
