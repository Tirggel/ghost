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

  static String? _platformDocumentsDirOverride;
  static String? _platformDownloadsDirOverride;

  /// Allows the Flutter host layer (e.g. `path_provider` on Windows/macOS/iOS)
  /// to provide the OS-native user Documents directory when no
  /// `FLUTTERGHOST_WORKSPACE_DIR` override is configured.
  static void setPlatformDocumentsDir(String? path) {
    final trimmed = path?.trim();
    _platformDocumentsDirOverride =
        (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }

  /// Allows the Flutter host layer (e.g. `path_provider`) to provide the
  /// OS-native user Downloads directory.
  static void setPlatformDownloadsDir(String? path) {
    final trimmed = path?.trim();
    _platformDownloadsDirOverride =
        (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }

  /// Home directory.
  static String get homeDir => _resolveHomeDir(
        isWindows: Platform.isWindows,
        environment: Platform.environment,
      );

  static String _resolveHomeDir({
    required bool isWindows,
    required Map<String, String> environment,
  }) {
    if (isWindows) {
      final userProfile = environment['USERPROFILE']?.trim();
      if (userProfile != null && userProfile.isNotEmpty) return userProfile;
      final homeDrive = environment['HOMEDRIVE']?.trim() ?? '';
      final homePath = environment['HOMEPATH']?.trim() ?? '';
      if (homeDrive.isNotEmpty || homePath.isNotEmpty) {
        return '$homeDrive$homePath';
      }
    }
    final home = environment['HOME']?.trim();
    if (home != null && home.isNotEmpty) return home;
    final userProfile = environment['USERPROFILE']?.trim();
    if (userProfile != null && userProfile.isNotEmpty) return userProfile;
    return '.';
  }

  /// Default Ghost state directory.
  static String get defaultStateDir {
    return stateDir ?? '$homeDir/.ghost';
  }

  /// Default user Documents directory for the current OS.
  static String get defaultDocumentsDir =>
      _platformDocumentsDirOverride ?? resolveDefaultDocumentsDir();

  /// Default user Downloads directory for the current OS.
  static String get defaultDownloadsDir =>
      _platformDownloadsDirOverride ?? resolveDefaultDownloadsDir();

  /// Resolves the user's Documents directory across Windows, Linux, and Apple
  /// (macOS / iOS) platforms using pure Dart (`dart:io` + `path`).
  static String resolveDefaultDocumentsDir({
    bool? isWindows,
    bool? isMacOS,
    bool? isIOS,
    bool? isLinux,
    Map<String, String>? environment,
    String? userDirsFileContent,
    bool Function(String path)? directoryExists,
  }) =>
      _resolveUserDirectory(
        folderName: 'Documents',
        localizedFallbacks: const ['Dokumente'],
        xdgVarName: 'XDG_DOCUMENTS_DIR',
        isWindows: isWindows,
        isMacOS: isMacOS,
        isIOS: isIOS,
        isLinux: isLinux,
        environment: environment,
        userDirsFileContent: userDirsFileContent,
        directoryExists: directoryExists,
      );

  /// Resolves the user's Downloads directory across Windows, Linux, and Apple
  /// (macOS / iOS) platforms using pure Dart (`dart:io` + `path`).
  static String resolveDefaultDownloadsDir({
    bool? isWindows,
    bool? isMacOS,
    bool? isIOS,
    bool? isLinux,
    Map<String, String>? environment,
    String? userDirsFileContent,
    bool Function(String path)? directoryExists,
  }) =>
      _resolveUserDirectory(
        folderName: 'Downloads',
        localizedFallbacks: const ['Heruntergeladen'],
        xdgVarName: 'XDG_DOWNLOAD_DIR',
        isWindows: isWindows,
        isMacOS: isMacOS,
        isIOS: isIOS,
        isLinux: isLinux,
        environment: environment,
        userDirsFileContent: userDirsFileContent,
        directoryExists: directoryExists,
      );

  static String _resolveUserDirectory({
    required String folderName,
    required List<String> localizedFallbacks,
    required String xdgVarName,
    bool? isWindows,
    bool? isMacOS,
    bool? isIOS,
    bool? isLinux,
    Map<String, String>? environment,
    String? userDirsFileContent,
    bool Function(String path)? directoryExists,
  }) {
    final win = isWindows ?? Platform.isWindows;
    final mac = isMacOS ?? Platform.isMacOS;
    final ios = isIOS ?? Platform.isIOS;
    final linux = isLinux ?? Platform.isLinux;
    final env = environment ?? Platform.environment;
    final existsFn =
        directoryExists ?? ((path) => Directory(path).existsSync());
    final ctx = win ? p.windows : p.posix;

    final resolvedHome = _resolveHomeDir(isWindows: win, environment: env);

    if (mac || ios) {
      return ctx.normalize(ctx.join(resolvedHome, folderName));
    }

    if (win) {
      final standardDir = ctx.normalize(ctx.join(resolvedHome, folderName));
      if (existsFn(standardDir)) {
        return standardDir;
      }
      for (final key in const [
        'OneDrive',
        'OneDriveConsumer',
        'OneDriveCommercial',
      ]) {
        final oneDriveRoot = env[key]?.trim();
        if (oneDriveRoot != null && oneDriveRoot.isNotEmpty) {
          final oneDriveDir =
              ctx.normalize(ctx.join(oneDriveRoot, folderName));
          if (existsFn(oneDriveDir)) {
            return oneDriveDir;
          }
        }
      }
      for (final fallback in localizedFallbacks) {
        final localized = ctx.normalize(ctx.join(resolvedHome, fallback));
        if (existsFn(localized)) {
          return localized;
        }
      }
      return standardDir;
    }

    if (linux) {
      final canonicalHome = ctx.normalize(resolvedHome);

      String? normalizeLinuxCandidate(String raw) {
        var cleaned = raw.trim();
        if (cleaned.isEmpty) return null;
        if ((cleaned.startsWith('"') && cleaned.endsWith('"')) ||
            (cleaned.startsWith("'") && cleaned.endsWith("'"))) {
          if (cleaned.length >= 2) {
            cleaned = cleaned.substring(1, cleaned.length - 1).trim();
          }
        }
        if (cleaned.isEmpty) return null;
        cleaned = cleaned
            .replaceAll(r'${HOME}', resolvedHome)
            .replaceAll(r'$HOME', resolvedHome);
        if (!ctx.isAbsolute(cleaned)) return null;
        final normalized = ctx.normalize(cleaned);
        // Ignore disabled XDG dirs pointing to $HOME itself or '/'.
        if (normalized == canonicalHome ||
            normalized == ctx.rootPrefix(normalized)) {
          return null;
        }
        return normalized;
      }

      final envXdg = env[xdgVarName];
      if (envXdg != null) {
        final candidate = normalizeLinuxCandidate(envXdg);
        if (candidate != null) return candidate;
      }

      String? configText = userDirsFileContent;
      if (configText == null) {
        final xdgConfigHome = env['XDG_CONFIG_HOME']?.trim();
        final configBase = (xdgConfigHome != null && xdgConfigHome.isNotEmpty)
            ? xdgConfigHome
            : ctx.join(resolvedHome, '.config');
        final userDirsFile = File(ctx.join(configBase, 'user-dirs.dirs'));
        if (userDirsFile.existsSync()) {
          try {
            configText = userDirsFile.readAsStringSync();
          } catch (_) {}
        }
      }
      if (configText != null) {
        final match = RegExp(
          '^\\s*${RegExp.escape(xdgVarName)}\\s*=\\s*(.+?)\\s*\$',
          multiLine: true,
        ).firstMatch(configText);
        if (match != null) {
          final candidate = normalizeLinuxCandidate(match.group(1)!);
          if (candidate != null) return candidate;
        }
      }

      final standardDir = ctx.normalize(ctx.join(resolvedHome, folderName));
      if (existsFn(standardDir)) return standardDir;
      for (final fallback in localizedFallbacks) {
        final localized = ctx.normalize(ctx.join(resolvedHome, fallback));
        if (existsFn(localized)) return localized;
      }
      return standardDir;
    }

    return ctx.normalize(ctx.join(resolvedHome, folderName));
  }

  /// Default workspace directory (`FLUTTERGHOST_WORKSPACE_DIR` override, or
  /// the user's Documents folder across Windows, Linux, and Apple platforms).
  static String get defaultWorkspaceDir {
    final override = workspaceDir?.trim();
    if (override != null && override.isNotEmpty) {
      return override;
    }
    return defaultDocumentsDir;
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
