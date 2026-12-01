// Ghost — Post-edit verification (self-correction) for coding turns.
//
// Verification prefers the language MCP server (analyzer/linter tools) and falls
// back to local, non-shell analyzers (`dart analyze`, `python -m py_compile`,
// `tsc --noEmit`, `cargo check`). A per-file attempt budget prevents small local
// models from looping forever (see `VerifyAttemptTracker`).

import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import 'coding_constants.dart';

final _log = Logger('Ghost.Coding.Verifier');

/// One analyzer/linter diagnostic.
class VerificationDiagnostic {
  const VerificationDiagnostic({
    required this.message,
    this.severity = 'error',
    this.file,
    this.line,
    this.column,
    this.code,
  });

  final String message;
  final String severity;
  final String? file;
  final int? line;
  final int? column;
  final String? code;

  String toCompactLine({String workspaceDir = ''}) {
    final location = [
      if (file != null)
        workspaceDir.isNotEmpty && file!.startsWith(workspaceDir)
            ? p.relative(file!, from: workspaceDir)
            : file,
      if (line != null) '$line',
      if (line != null && column != null) '$column',
    ].join(':');
    final suffix = location.isEmpty ? '' : ' ($location)';
    return '[$severity] $message$suffix';
  }

  Map<String, dynamic> toJson() => {
        'severity': severity,
        'message': message,
        if (file != null) 'file': file,
        if (line != null) 'line': line,
        if (column != null) 'column': column,
        if (code != null) 'code': code,
      };
}

/// Result of a verification run.
class VerificationReport {
  const VerificationReport({
    required this.ok,
    required this.source,
    this.diagnostics = const [],
    this.skipped = false,
    this.detail,
  });

  const VerificationReport.skipped(String reason)
      : ok = true,
        source = 'skipped',
        diagnostics = const [],
        skipped = true,
        detail = reason;

  final bool ok;
  final String source;
  final List<VerificationDiagnostic> diagnostics;
  final bool skipped;
  final String? detail;

  String toCompactText({int maxLines = 20, String workspaceDir = ''}) {
    if (skipped) return 'Verification skipped: ${detail ?? 'not applicable'}.';
    if (ok && diagnostics.isEmpty) {
      return 'Verification passed ($source).';
    }
    final header = ok
        ? 'Verification finished with ${diagnostics.length} hint(s) ($source):'
        : 'Verification FAILED ($source) with ${diagnostics.length} issue(s):';
    final lines = diagnostics
        .take(maxLines)
        .map((d) => d.toCompactLine(workspaceDir: workspaceDir));
    final suffix = diagnostics.length > maxLines
        ? '\n(… ${diagnostics.length - maxLines} more diagnostics)'
        : '';
    return [header, ...lines].join('\n') + suffix;
  }

  Map<String, dynamic> toJson() => {
        'ok': ok,
        'source': source,
        if (skipped) 'skipped': true,
        if (detail != null) 'detail': detail,
        'diagnostics': diagnostics.map((d) => d.toJson()).toList(),
      };
}

/// Callback implemented by the MCP bridge (analyzer/linter tools of the active
/// language server). Returns null when no MCP verifier is available.
typedef McpVerifyCallback = Future<VerificationReport?> Function({
  required String workspaceDir,
  required Set<String> languages,
  String? changedFile,
});

/// Runs verification via MCP first, then local analyzers.
class CodingVerifier {
  CodingVerifier({
    this.mcpVerify,
    this.timeout = const Duration(seconds: 60),
    this.maxDiagnostics = 20,
    this.runner,
  });

  final McpVerifyCallback? mcpVerify;
  final Duration timeout;
  final int maxDiagnostics;

  /// Injectable process runner (tests).
  final Future<ProcessResult> Function(
    String executable,
    List<String> arguments,
    String workingDirectory,
  )? runner;

  Future<VerificationReport> verify({
    required String workspaceDir,
    required Set<String> languages,
    String? changedFile,
    bool allowLocalFallback = true,
  }) async {
    if (languages.isEmpty) {
      return const VerificationReport.skipped('No language detected.');
    }

    if (mcpVerify != null) {
      try {
        final mcpReport = await mcpVerify!(
          workspaceDir: workspaceDir,
          languages: languages,
          changedFile: changedFile,
        );
        if (mcpReport != null) return mcpReport;
      } catch (e) {
        _log.fine('MCP verification failed, falling back to local: $e');
      }
    }

    if (!allowLocalFallback) {
      return const VerificationReport.skipped('No MCP verifier available.');
    }

    final reports = <VerificationReport>[];
    for (final language in _orderedLanguages(languages)) {
      final report = await _verifyLanguage(
        language,
        workspaceDir: workspaceDir,
        changedFile: changedFile,
      );
      if (report != null) {
        reports.add(report);
        // One failing analyzer is enough signal for the correction loop.
        if (!report.ok) break;
      }
    }

    if (reports.isEmpty) {
      return const VerificationReport.skipped(
        'No analyzer available for the detected languages.',
      );
    }

    final failed = reports.where((r) => !r.ok).toList();
    final diagnostics = reports.expand((r) => r.diagnostics).toList();
    return VerificationReport(
      ok: failed.isEmpty,
      source: reports.map((r) => r.source).join(', '),
      diagnostics: diagnostics.take(maxDiagnostics).toList(),
      skipped: reports.every((r) => r.skipped),
    );
  }

  List<String> _orderedLanguages(Set<String> languages) {
    final priority = <String>[
      CodingLanguage.dart,
      CodingLanguage.flutter,
      CodingLanguage.python,
      CodingLanguage.typescript,
      CodingLanguage.javascript,
      CodingLanguage.rust,
      CodingLanguage.go,
    ];
    final result = <String>[];
    for (final language in priority) {
      if (languages.contains(language)) result.add(language);
    }
    for (final language in languages) {
      if (!result.contains(language)) result.add(language);
    }
    return result;
  }

  Future<VerificationReport?> _verifyLanguage(
    String language, {
    required String workspaceDir,
    String? changedFile,
  }) async {
    switch (language) {
      case CodingLanguage.dart:
      case CodingLanguage.flutter:
        return _runCommand(
          source: 'dart analyze',
          executable: 'dart',
          // NOTE: `dart analyze` has no `--no-fatal-infos` negation (exit 64).
          // Infos are non-fatal by default; only warnings are fatal by default
          // and are downgraded here so pre-existing warnings don't fail a patch.
          arguments: [
            'analyze',
            '--no-fatal-warnings',
            if (changedFile != null) changedFile,
          ],
          workspaceDir: workspaceDir,
          parser: _parseDartAnalyze,
        );
      case CodingLanguage.python:
        if (changedFile == null) {
          return const VerificationReport.skipped(
            'py_compile needs a changed file.',
          );
        }
        return _runCommand(
          source: 'python py_compile',
          executable: 'python3',
          arguments: ['-m', 'py_compile', changedFile],
          workspaceDir: workspaceDir,
          parser: _parsePythonCompile,
        );
      case CodingLanguage.typescript:
      case CodingLanguage.javascript:
        final tsc = p.join(workspaceDir, 'node_modules', '.bin', 'tsc');
        if (!File(tsc).existsSync()) {
          return const VerificationReport.skipped(
            'No local typescript compiler (node_modules/.bin/tsc).',
          );
        }
        return _runCommand(
          source: 'tsc --noEmit',
          executable: tsc,
          arguments: ['--noEmit', '--pretty', 'false'],
          workspaceDir: workspaceDir,
          parser: _parseTsc,
        );
      case CodingLanguage.rust:
        if (!File(p.join(workspaceDir, 'Cargo.toml')).existsSync()) {
          return const VerificationReport.skipped('No Cargo.toml.');
        }
        return _runCommand(
          source: 'cargo check',
          executable: 'cargo',
          arguments: ['check', '--quiet'],
          workspaceDir: workspaceDir,
          parser: _parseGeneric,
        );
      default:
        return null;
    }
  }

  Future<VerificationReport?> _runCommand({
    required String source,
    required String executable,
    required List<String> arguments,
    required String workspaceDir,
    required List<VerificationDiagnostic> Function(String output) parser,
  }) async {
    try {
      final result = await (runner != null
              ? runner!(executable, arguments, workspaceDir)
              : Process.run(
                  executable,
                  arguments,
                  workingDirectory: workspaceDir,
                  runInShell: false,
                ))
          .timeout(timeout);

      final output = '${result.stdout}\n${result.stderr}'.trim();
      final diagnostics = parser(output).take(maxDiagnostics).toList();
      final ok = result.exitCode == 0;
      return VerificationReport(
        ok: ok,
        source: source,
        diagnostics: diagnostics,
        detail: ok ? null : output.split('\n').take(40).join('\n'),
      );
    } on ProcessException catch (e) {
      _log.fine('Verifier "$source" unavailable: $e');
      return VerificationReport.skipped('$source is not installed.');
    } catch (e) {
      _log.fine('Verifier "$source" failed: $e');
      return VerificationReport.skipped('$source failed: $e');
    }
  }

  List<VerificationDiagnostic> _parseDartAnalyze(String output) {
    final diagnostics = <VerificationDiagnostic>[];
    final pattern = RegExp(
      r'^\s*(error|warning|info)\s*•\s*(.*?)\s*•\s*(.*?):(\d+):(\d+)\s*•\s*(\S+)?',
    );
    for (final line in output.split('\n')) {
      final match = pattern.firstMatch(line);
      if (match == null) continue;
      diagnostics.add(
        VerificationDiagnostic(
          severity: match.group(1) ?? 'error',
          message: match.group(2) ?? '',
          file: match.group(3),
          line: int.tryParse(match.group(4) ?? ''),
          column: int.tryParse(match.group(5) ?? ''),
          code: match.group(6),
        ),
      );
    }
    if (diagnostics.isEmpty && output.trim().isNotEmpty) {
      diagnostics.add(VerificationDiagnostic(message: output.trim()));
    }
    return diagnostics;
  }

  List<VerificationDiagnostic> _parsePythonCompile(String output) {
    final diagnostics = <VerificationDiagnostic>[];
    final lines = output.split('\n');
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty) continue;
      final fileMatch = RegExp(r'File "([^"]+)", line (\d+)').firstMatch(line);
      if (fileMatch != null) {
        final message = i + 1 < lines.length
            ? lines[i + 1].trim()
            : 'Python compile error';
        diagnostics.add(
          VerificationDiagnostic(
            severity: 'error',
            message: message,
            file: fileMatch.group(1),
            line: int.tryParse(fileMatch.group(2) ?? ''),
          ),
        );
      }
    }
    if (diagnostics.isEmpty) {
      diagnostics.add(VerificationDiagnostic(message: output.trim()));
    }
    return diagnostics;
  }

  List<VerificationDiagnostic> _parseTsc(String output) {
    final diagnostics = <VerificationDiagnostic>[];
    final pattern = RegExp(r'^(.*?)\((\d+),(\d+)\):\s*(error|warning)\s*(TS\d+):\s*(.*)$');
    for (final line in output.split('\n')) {
      final match = pattern.firstMatch(line.trim());
      if (match == null) continue;
      diagnostics.add(
        VerificationDiagnostic(
          severity: match.group(4) ?? 'error',
          message: match.group(6) ?? '',
          file: match.group(1),
          line: int.tryParse(match.group(2) ?? ''),
          column: int.tryParse(match.group(3) ?? ''),
          code: match.group(5),
        ),
      );
    }
    return diagnostics;
  }

  List<VerificationDiagnostic> _parseGeneric(String output) {
    if (output.trim().isEmpty) return const [];
    return [VerificationDiagnostic(message: output.trim())];
  }
}
