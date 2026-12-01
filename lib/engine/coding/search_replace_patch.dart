// Ghost — Compact SEARCH/REPLACE patch parser & executor.
//
// Small CPU models emit minimal diffs instead of whole files:
//
//   <<<<<<< SEARCH
//   old line(s)
//   =======
//   new line(s)
//   >>>>>>> REPLACE
//
// The parser is tolerant (CRLF, missing "SEARCH"/"REPLACE" labels, multiple
// blocks, trailing whitespace differences) and the executor is atomic: callers
// only write the file when [PatchApplyResult.success] is true.

/// One search/replace pair.
class PatchBlock {
  const PatchBlock({required this.search, required this.replace});

  final String search;
  final String replace;

  @override
  String toString() => 'PatchBlock(search: ${search.length} chars)';
}

/// Result of parsing a patch string.
class PatchParseResult {
  const PatchParseResult({
    this.blocks = const [],
    this.warnings = const [],
    this.format = PatchFormat.none,
  });

  final List<PatchBlock> blocks;
  final List<String> warnings;
  final PatchFormat format;

  bool get isEmpty => blocks.isEmpty;
  int get length => blocks.length;
}

/// Detected patch dialect.
enum PatchFormat { none, searchReplace, unifiedDiff }

/// Result of applying parsed blocks to a file's content.
class PatchApplyResult {
  const PatchApplyResult({
    this.content,
    this.appliedBlocks = 0,
    this.error,
    this.errorLine,
    this.fuzzyMatches = 0,
  });

  /// New file content, or null when the patch could not be applied.
  final String? content;
  final int appliedBlocks;
  final String? error;

  /// 0-based line in the original file where the failing block was expected.
  final int? errorLine;

  /// Number of blocks that only matched after whitespace normalisation.
  final int fuzzyMatches;

  bool get success => content != null;
}

/// Parses and applies SEARCH/REPLACE blocks.
class SearchReplacePatch {
  SearchReplacePatch._();

  static final RegExp _blockPattern = RegExp(
    r'^[ \t]*<{5,9}[ \t]*(?:SEARCH)?[ \t]*\r?\n(?:([\s\S]*?)\r?\n)?[ \t]*={5,9}[ \t]*\r?\n([\s\S]*?)\r?\n[ \t]*>{5,9}[ \t]*(?:REPLACE)?[ \t]*$',
    multiLine: true,
  );

  /// Parses [raw] into blocks. Never throws.
  static PatchParseResult parse(String raw) {
    final text = raw.replaceAll('\r\n', '\n');
    if (text.trim().isEmpty) return const PatchParseResult();

    final matches = _blockPattern.allMatches(text).toList();
    if (matches.isEmpty) {
      return PatchParseResult(
        format: PatchFormat.unifiedDiff,
        warnings: const [
          'No <<<<<<< SEARCH / ======= / >>>>>>> REPLACE block found.',
        ],
      );
    }

    final blocks = <PatchBlock>[];
    final warnings = <String>[];
    for (var i = 0; i < matches.length; i++) {
      final match = matches[i];
      final search = match.group(1) ?? '';
      final replace = match.group(2) ?? '';
      if (search.isEmpty && i > 0) {
        warnings.add('Block ${i + 1} has an empty SEARCH section.');
      }
      blocks.add(PatchBlock(search: search, replace: replace));
    }

    // Anything before the first marker is ignored (models often add prose).
    final firstStart = matches.first.start;
    if (firstStart > 0 && text.substring(0, firstStart).trim().isNotEmpty) {
      warnings.add('Ignored ${firstStart} characters before the first block.');
    }

    return PatchParseResult(
      blocks: blocks,
      warnings: warnings,
      format: PatchFormat.searchReplace,
    );
  }

  /// Applies [parsed] blocks sequentially to [original].
  ///
  /// Exact matches win; as a fallback lines are compared after trimming trailing
  /// whitespace ([allowFuzzy]). Fails atomically with a line hint.
  static PatchApplyResult apply(
    String original,
    PatchParseResult parsed, {
    bool allowFuzzy = true,
  }) {
    if (parsed.blocks.isEmpty) {
      return const PatchApplyResult(
        error: 'Patch contains no SEARCH/REPLACE blocks.',
      );
    }

    var content = original;
    var applied = 0;
    var fuzzy = 0;

    for (var i = 0; i < parsed.blocks.length; i++) {
      final block = parsed.blocks[i];
      final search = block.search;
      final replace = block.replace;

      if (search.isEmpty) {
        // Empty SEARCH means "prepend" (useful for new files).
        if (replace.isNotEmpty) {
          content = content.isEmpty ? replace : '$replace\n$content';
        }
        applied++;
        continue;
      }

      if (content.contains(search)) {
        content = content.replaceFirst(search, replace);
        applied++;
        continue;
      }

      if (allowFuzzy) {
        final match = _findFuzzyLineRange(content, search);
        if (match != null) {
          final lines = content.split('\n');
          final replacementLines =
              replace.isEmpty ? <String>[] : replace.split('\n');
          final updated = <String>[
            ...lines.sublist(0, match.$1),
            ...replacementLines,
            ...lines.sublist(match.$2),
          ];
          content = updated.join('\n');
          applied++;
          fuzzy++;
          continue;
        }
      }

      final hint = _nearestLine(content, search);
      return PatchApplyResult(
        error: 'Could not find SEARCH block ${i + 1} in the file.'
            '${hint == null ? '' : ' Closest match starts at line ${hint + 1}.'}',
        errorLine: hint,
        appliedBlocks: applied,
        fuzzyMatches: fuzzy,
      );
    }

    return PatchApplyResult(
      content: content,
      appliedBlocks: applied,
      fuzzyMatches: fuzzy,
    );
  }

  /// Finds a line range whose trailing-whitespace-normalized lines match.
  static (int, int)? _findFuzzyLineRange(String content, String search) {
    final contentLines = content.split('\n');
    var searchLines = search.split('\n').map((l) => l.trimRight()).toList();
    while (searchLines.isNotEmpty && searchLines.last.isEmpty) {
      searchLines.removeLast();
    }
    while (searchLines.isNotEmpty && searchLines.first.isEmpty) {
      searchLines.removeAt(0);
    }
    if (searchLines.isEmpty) return null;

    for (var i = 0; i + searchLines.length <= contentLines.length; i++) {
      var matches = true;
      for (var j = 0; j < searchLines.length; j++) {
        if (contentLines[i + j].trimRight() != searchLines[j]) {
          matches = false;
          break;
        }
      }
      if (matches) return (i, i + searchLines.length);
    }
    return null;
  }

  /// Best-effort line hint for error messages.
  static int? _nearestLine(String content, String search) {
    final firstLine = search.split('\n').first.trim();
    if (firstLine.isEmpty) return null;
    final lines = content.split('\n');
    var bestScore = 0;
    int? bestIndex;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      var score = 0;
      if (line == firstLine) {
        score = 3;
      } else if (line.contains(firstLine)) {
        score = 2;
      } else if (firstLine.length > 8 &&
          line.isNotEmpty &&
          line.substring(0, line.length.clamp(0, 8)) ==
              firstLine.substring(0, firstLine.length.clamp(0, 8))) {
        score = 1;
      }
      if (score > bestScore) {
        bestScore = score;
        bestIndex = i;
      }
    }
    return bestScore == 0 ? null : bestIndex;
  }

  /// Parses a simple unified diff (`-old` / `+new` / ` context`) as fallback.
  static PatchParseResult parseUnifiedDiff(String raw) {
    final lines = raw.replaceAll('\r\n', '\n').split('\n');
    final search = <String>[];
    final replace = <String>[];
    for (final line in lines) {
      if (line.startsWith('---') || line.startsWith('+++')) continue;
      if (line.startsWith('-')) {
        search.add(line.substring(1));
      } else if (line.startsWith('+')) {
        replace.add(line.substring(1));
      } else if (line.startsWith(' ') || line.isEmpty) {
        final content = line.isEmpty ? '' : line.substring(1);
        search.add(content);
        replace.add(content);
      }
    }
    if (search.isEmpty) return const PatchParseResult();
    return PatchParseResult(
      blocks: [PatchBlock(search: search.join('\n'), replace: replace.join('\n'))],
      format: PatchFormat.unifiedDiff,
    );
  }
}
