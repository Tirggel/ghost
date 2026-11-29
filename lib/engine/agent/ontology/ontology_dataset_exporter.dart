// Ghost — Configurable SFT Training Dataset Exporter & Importer (JSONL for Unsloth / HuggingFace).

import 'dart:convert';

import 'ontology_models.dart';
import 'ontology_store_service.dart';

/// Filter and privacy options for exporting ontology triples as SFT JSONL data.
class OntologyDatasetExportOptions {
  const OntologyDatasetExportOptions({
    this.includePersonalFacts = true,
    this.includeContactDetails = true,
    this.includeGovernance = false,
    this.allowedPredicates = const {},
    this.excludedPredicates = const {},
    this.includeExtractionTasks = true,
    this.includeQaTasks = true,
    this.includeNegativeExamples = true,
    this.anonymizePii = false,
  });

  /// Preset for private/local fine-tuning: includes all personal & contact facts un-anonymized.
  const OntologyDatasetExportOptions.privatePreset({
    this.includePersonalFacts = true,
    this.includeContactDetails = true,
    this.includeGovernance = false,
    this.allowedPredicates = const {},
    this.excludedPredicates = const {},
    this.includeExtractionTasks = true,
    this.includeQaTasks = true,
    this.includeNegativeExamples = true,
  }) : anonymizePii = false;

  /// Preset for public/shared models: excludes contact details and anonymizes PII.
  const OntologyDatasetExportOptions.publicPreset({
    this.includePersonalFacts = true,
    this.includeGovernance = false,
    this.allowedPredicates = const {},
    this.excludedPredicates = const {},
    this.includeExtractionTasks = true,
    this.includeQaTasks = true,
    this.includeNegativeExamples = true,
  })  : includeContactDetails = false,
        anonymizePii = true;

  factory OntologyDatasetExportOptions.fromJson(Map<String, dynamic> json) {
    Set<String> parsePredicateSet(dynamic raw) {
      if (raw is! Iterable) return const {};
      return raw
          .map((e) => OntologyStoreService.normalizePredicate(e.toString()))
          .where((e) => e.isNotEmpty)
          .toSet();
    }

    return OntologyDatasetExportOptions(
      includePersonalFacts: json['includePersonalFacts'] as bool? ?? true,
      includeContactDetails: json['includeContactDetails'] as bool? ?? true,
      includeGovernance: json['includeGovernance'] as bool? ?? false,
      allowedPredicates: parsePredicateSet(json['allowedPredicates']),
      excludedPredicates: parsePredicateSet(json['excludedPredicates']),
      includeExtractionTasks: json['includeExtractionTasks'] as bool? ?? true,
      includeQaTasks: json['includeQaTasks'] as bool? ?? true,
      includeNegativeExamples:
          json['includeNegativeExamples'] as bool? ?? true,
      anonymizePii: json['anonymizePii'] as bool? ?? false,
    );
  }

  /// Contact detail predicates that can be toggled independently.
  static const Set<String> contactDetailPredicates = {
    'HAT_ADRESSE',
    'HAT_TELEFON',
    'HAT_EMAIL',
    'HAT_GEBURTSTAG',
  };

  final bool includePersonalFacts;
  final bool includeContactDetails;
  final bool includeGovernance;
  final Set<String> allowedPredicates;
  final Set<String> excludedPredicates;
  final bool includeExtractionTasks;
  final bool includeQaTasks;
  final bool includeNegativeExamples;
  final bool anonymizePii;

  Set<String> get normalizedAllowedPredicates => allowedPredicates
      .map(OntologyStoreService.normalizePredicate)
      .where((e) => e.isNotEmpty)
      .toSet();

  Set<String> get normalizedExcludedPredicates => excludedPredicates
      .map(OntologyStoreService.normalizePredicate)
      .where((e) => e.isNotEmpty)
      .toSet();

  OntologyDatasetExportOptions copyWith({
    bool? includePersonalFacts,
    bool? includeContactDetails,
    bool? includeGovernance,
    Set<String>? allowedPredicates,
    Set<String>? excludedPredicates,
    bool? includeExtractionTasks,
    bool? includeQaTasks,
    bool? includeNegativeExamples,
    bool? anonymizePii,
  }) {
    return OntologyDatasetExportOptions(
      includePersonalFacts: includePersonalFacts ?? this.includePersonalFacts,
      includeContactDetails:
          includeContactDetails ?? this.includeContactDetails,
      includeGovernance: includeGovernance ?? this.includeGovernance,
      allowedPredicates: allowedPredicates ?? this.allowedPredicates,
      excludedPredicates: excludedPredicates ?? this.excludedPredicates,
      includeExtractionTasks:
          includeExtractionTasks ?? this.includeExtractionTasks,
      includeQaTasks: includeQaTasks ?? this.includeQaTasks,
      includeNegativeExamples:
          includeNegativeExamples ?? this.includeNegativeExamples,
      anonymizePii: anonymizePii ?? this.anonymizePii,
    );
  }

  Map<String, dynamic> toJson() => {
        'includePersonalFacts': includePersonalFacts,
        'includeContactDetails': includeContactDetails,
        'includeGovernance': includeGovernance,
        'allowedPredicates': normalizedAllowedPredicates.toList()..sort(),
        'excludedPredicates': normalizedExcludedPredicates.toList()..sort(),
        'includeExtractionTasks': includeExtractionTasks,
        'includeQaTasks': includeQaTasks,
        'includeNegativeExamples': includeNegativeExamples,
        'anonymizePii': anonymizePii,
      };
}

/// Statistics and generated JSONL payload returned by [OntologyDatasetExporter.exportDataset].
class OntologyDatasetExportResult {
  const OntologyDatasetExportResult({
    required this.jsonl,
    required this.totalExamples,
    required this.extractionCount,
    required this.qaCount,
    required this.negativeCount,
    required this.sourceTriplesCount,
    required this.includedTriplesCount,
    required this.availablePredicates,
    required this.selectedPredicates,
    required this.anonymized,
    required this.previewLines,
  });

  final String jsonl;
  final int totalExamples;
  final int extractionCount;
  final int qaCount;
  final int negativeCount;
  final int sourceTriplesCount;
  final int includedTriplesCount;
  final List<String> availablePredicates;
  final List<String> selectedPredicates;
  final bool anonymized;
  final List<String> previewLines;

  Map<String, dynamic> statsToJson() => {
        'totalExamples': totalExamples,
        'extractionCount': extractionCount,
        'qaCount': qaCount,
        'negativeCount': negativeCount,
        'sourceTriplesCount': sourceTriplesCount,
        'includedTriplesCount': includedTriplesCount,
        'availablePredicates': availablePredicates,
        'selectedPredicates': selectedPredicates,
        'anonymized': anonymized,
      };

  Map<String, dynamic> toJson() => {
        'jsonl': jsonl,
        'stats': statsToJson(),
        'previews': previewLines,
      };
}

/// Result summary returned by [OntologyDatasetExporter.importDatasetFromJsonl].
class OntologyDatasetImportResult {
  const OntologyDatasetImportResult({
    required this.linesProcessed,
    required this.extractionRows,
    required this.importedFacts,
    required this.duplicateFacts,
    required this.replacedFacts,
    required this.skippedRows,
    this.errors = const [],
  });

  final int linesProcessed;
  final int extractionRows;
  final int importedFacts;
  final int duplicateFacts;
  final int replacedFacts;
  final int skippedRows;
  final List<String> errors;

  Map<String, dynamic> toJson() => {
        'linesProcessed': linesProcessed,
        'extractionRows': extractionRows,
        'importedFacts': importedFacts,
        'duplicateFacts': duplicateFacts,
        'replacedFacts': replacedFacts,
        'skippedRows': skippedRows,
        if (errors.isNotEmpty) 'errors': errors,
      };
}

/// Pure-Dart SFT training dataset generator and JSONL importer for Ghost's ontology.
///
/// Exports Unsloth / HuggingFace compatible `messages` JSONL rows across
/// `ontology_extraction`, `ontology_qa`, and `ontology_negative` tasks, with
/// fine-grained predicate filtering and optional consistent PII anonymization.
class OntologyDatasetExporter {
  const OntologyDatasetExporter(this.ontology);

  final OntologyStoreService ontology;

  static const String _extractionSystemPrompt =
      'You are a strict Knowledge Graph triple extractor. '
      'Extract ONLY explicit, durable, factual statements from the user\'s message into a JSON array. '
      'Do NOT extract temporary questions, commands, greetings, or speculative statements. '
      'Output ONLY a valid JSON array. If no durable facts are present, output []. '
      'Each element must have: {"subject": "...", "subjectType": "...", '
      '"predicate": "UPPER_SNAKE_CASE", "object": "...", "objectType": "...", "confidence": 0.0-1.0}.';

  static const String _qaSystemPromptPrefix =
      'Answer the user\'s question concisely and accurately based ONLY on the verified Knowledge Graph facts below.';

  static const List<({String text, String lang})> _negativeSamples = [
    (
      text: 'Hallo Ghost, wie geht es dir heute Morgen?',
      lang: 'de',
    ),
    (
      text: 'Kannst du mir kurz das Wetter für morgen heraussuchen?',
      lang: 'de',
    ),
    (
      text: 'Ich überlege vielleicht nächstes Jahr umzuziehen, bin mir aber noch nicht sicher.',
      lang: 'de',
    ),
    (
      text: 'Bitte führe jetzt die Unit-Tests im Terminal aus.',
      lang: 'de',
    ),
    (
      text: 'What time is the deployment scheduled for tomorrow?',
      lang: 'en',
    ),
    (
      text: 'Maybe we should try a different database engine someday.',
      lang: 'en',
    ),
  ];

  /// Exports the current ontology store into an Unsloth/HuggingFace JSONL SFT dataset.
  OntologyDatasetExportResult exportDataset({
    OntologyDatasetExportOptions options = const OntologyDatasetExportOptions(),
  }) {
    final triples = ontology.getAllTriples();
    return exportDatasetFromTriples(triples, options: options);
  }

  /// Pure helper that generates a dataset from an explicit list of [triples].
  static OntologyDatasetExportResult exportDatasetFromTriples(
    List<OntologyTriple> triples, {
    OntologyDatasetExportOptions options = const OntologyDatasetExportOptions(),
  }) {
    final allowed = options.normalizedAllowedPredicates;
    final excluded = options.normalizedExcludedPredicates;

    final availablePredicateSet = <String>{};
    final filtered = <OntologyTriple>[];

    for (final triple in triples) {
      availablePredicateSet.add(triple.predicate);

      final isGov = triple.isGovernance ||
          OntologyStoreService.isGovernanceTriple(
            triple.subject,
            triple.predicate,
            triple.object,
          );
      if (isGov && !options.includeGovernance) continue;
      if (!isGov && !options.includePersonalFacts) continue;

      if (OntologyDatasetExportOptions.contactDetailPredicates
              .contains(triple.predicate) &&
          !options.includeContactDetails) {
        continue;
      }

      if (allowed.isNotEmpty && !allowed.contains(triple.predicate)) {
        continue;
      }
      if (excluded.contains(triple.predicate)) {
        continue;
      }

      filtered.add(triple);
    }

    // Sort deterministically so placeholder assignment (Person_A, Ort_A, ...)
    // and JSONL line ordering are reproducible across runs.
    filtered.sort((a, b) {
      final aPrimary =
          a.subject.canonicalKey == OntologyStoreService.primaryUserKey ? 0 : 1;
      final bPrimary =
          b.subject.canonicalKey == OntologyStoreService.primaryUserKey ? 0 : 1;
      if (aPrimary != bPrimary) return aPrimary.compareTo(bPrimary);
      final subjCmp = a.subject.canonicalKey.compareTo(b.subject.canonicalKey);
      if (subjCmp != 0) return subjCmp;
      final predCmp = a.predicate.compareTo(b.predicate);
      if (predCmp != 0) return predCmp;
      return a.object.canonicalKey.compareTo(b.object.canonicalKey);
    });

    final anonymizer = options.anonymizePii
        ? _PiiAnonymizer.fromTriples(filtered)
        : null;

    final prepared = <_PreparedTriple>[];
    final selectedPredicateSet = <String>{};
    for (final triple in filtered) {
      selectedPredicateSet.add(triple.predicate);
      final subjectLabel = anonymizer != null
          ? anonymizer.anonymizeNode(
              triple.subject,
              isGovernance: triple.isGovernance,
            )
          : triple.subject.label;
      final objectLabel = anonymizer != null
          ? anonymizer.anonymizeObject(
              triple.object,
              predicate: triple.predicate,
              subjectNode: triple.subject,
              isGovernance: triple.isGovernance,
            )
          : triple.object.label;

      prepared.add(
        _PreparedTriple(
          original: triple,
          subjectLabel: subjectLabel,
          objectLabel: objectLabel,
        ),
      );
    }

    final rows = <Map<String, dynamic>>[];
    var extractionCount = 0;
    var qaCount = 0;
    var negativeCount = 0;

    // 1. Extraction tasks (1-to-1 per filtered triple for clean SFT & round-trip import)
    if (options.includeExtractionTasks) {
      for (var i = 0; i < prepared.length; i++) {
        final item = prepared[i];
        final promptText = _buildExtractionSentence(item, variant: i);
        final tripleJson = {
          'subject': item.subjectLabel,
          'subjectType': item.original.subject.entityType,
          'predicate': item.original.predicate,
          'object': item.objectLabel,
          'objectType': item.original.object.entityType,
          'confidence': double.parse(
            item.original.confidence.toStringAsFixed(2),
          ),
        };
        final metadata = <String, dynamic>{
          'predicates': [item.original.predicate],
          'anonymized': options.anonymizePii,
          'isGovernance': item.original.isGovernance,
        };
        if (!options.anonymizePii) {
          metadata['subjectKey'] = item.original.subject.canonicalKey;
          metadata['objectKey'] = item.original.object.canonicalKey;
        }
        rows.add({
          'task': 'ontology_extraction',
          'messages': [
            {'role': 'system', 'content': _extractionSystemPrompt},
            {'role': 'user', 'content': promptText},
            {'role': 'assistant', 'content': jsonEncode([tripleJson])},
          ],
          'metadata': metadata,
        });
        extractionCount++;
      }
    }

    // 2. Q&A tasks (direct 1-hop + selected 2-hop multi-hop chains)
    if (options.includeQaTasks) {
      for (var i = 0; i < prepared.length; i++) {
        final item = prepared[i];
        final qa = _buildSingleHopQa(item);
        final factLine =
            '- ${item.subjectLabel} --[${item.original.predicate}]--> ${item.objectLabel}';
        rows.add({
          'task': 'ontology_qa',
          'messages': [
            {
              'role': 'system',
              'content':
                  '$_qaSystemPromptPrefix\n\n[KNOWLEDGE GRAPH (VERIFIED STRUCTURED FACTS)]:\n$factLine',
            },
            {'role': 'user', 'content': qa.question},
            {'role': 'assistant', 'content': qa.answer},
          ],
          'metadata': {
            'predicates': [item.original.predicate],
            'hopDepth': 1,
            'anonymized': options.anonymizePii,
            'isGovernance': item.original.isGovernance,
          },
        });
        qaCount++;
      }

      // Add high-signal 2-hop multi-hop Q&A examples when bridged triples exist
      final bySubjectKey = <String, List<_PreparedTriple>>{};
      for (final item in prepared) {
        bySubjectKey
            .putIfAbsent(item.original.subject.canonicalKey, () => [])
            .add(item);
      }
      final seenMultiHop = <String>{};
      for (final first in prepared) {
        final nextHopList =
            bySubjectKey[first.original.object.canonicalKey] ?? const [];
        for (final second in nextHopList) {
          if (first.original.subject.canonicalKey ==
              second.original.object.canonicalKey) {
            continue;
          }
          final multiHopQa = _buildTwoHopQa(first, second);
          if (multiHopQa == null) continue;
          final dedupKey =
              '${first.original.subject.canonicalKey}|${first.original.predicate}|${first.original.object.canonicalKey}|${second.original.predicate}|${second.original.object.canonicalKey}';
          if (!seenMultiHop.add(dedupKey)) continue;

          final contextLines = [
            '- ${first.subjectLabel} --[${first.original.predicate}]--> ${first.objectLabel}',
            '- ${second.subjectLabel} --[${second.original.predicate}]--> ${second.objectLabel}',
          ].join('\n');

          rows.add({
            'task': 'ontology_qa',
            'messages': [
              {
                'role': 'system',
                'content':
                    '$_qaSystemPromptPrefix\n\n[KNOWLEDGE GRAPH (VERIFIED STRUCTURED FACTS)]:\n$contextLines',
              },
              {'role': 'user', 'content': multiHopQa.question},
              {'role': 'assistant', 'content': multiHopQa.answer},
            ],
            'metadata': {
              'predicates': [first.original.predicate, second.original.predicate],
              'hopDepth': 2,
              'anonymized': options.anonymizePii,
              'isGovernance':
                  first.original.isGovernance || second.original.isGovernance,
            },
          });
          qaCount++;
        }
      }
    }

    // 3. Negative examples (teach the extraction model to output [] on non-facts)
    if (options.includeNegativeExamples) {
      for (final neg in _negativeSamples) {
        rows.add({
          'task': 'ontology_negative',
          'messages': [
            {'role': 'system', 'content': _extractionSystemPrompt},
            {'role': 'user', 'content': neg.text},
            {'role': 'assistant', 'content': '[]'},
          ],
          'metadata': {
            'predicates': const <String>[],
            'anonymized': options.anonymizePii,
            'isNegative': true,
          },
        });
        negativeCount++;
      }
    }

    final lines = rows.map(jsonEncode).toList(growable: false);
    final previewLines = _pickPreviewLines(rows, lines);

    final availablePredicates = availablePredicateSet.toList()..sort();
    final selectedPredicates = selectedPredicateSet.toList()..sort();

    return OntologyDatasetExportResult(
      jsonl: lines.join('\n'),
      totalExamples: rows.length,
      extractionCount: extractionCount,
      qaCount: qaCount,
      negativeCount: negativeCount,
      sourceTriplesCount: triples.length,
      includedTriplesCount: prepared.length,
      availablePredicates: availablePredicates,
      selectedPredicates: selectedPredicates,
      anonymized: options.anonymizePii,
      previewLines: previewLines,
    );
  }

  /// Imports `ontology_extraction` triples from a JSONL training dataset back
  /// into [ontology]. Other task rows (`ontology_qa`, `ontology_negative`) are skipped.
  Future<OntologyDatasetImportResult> importDatasetFromJsonl(String jsonl) async {
    final rawLines = const LineSplitter().convert(jsonl);
    var linesProcessed = 0;
    var extractionRows = 0;
    var importedFacts = 0;
    var duplicateFacts = 0;
    var replacedFacts = 0;
    var skippedRows = 0;
    var validJsonLines = 0;
    final errors = <String>[];

    for (var i = 0; i < rawLines.length; i++) {
      final line = rawLines[i].trim();
      if (line.isEmpty) continue;
      linesProcessed++;

      dynamic decoded;
      try {
        decoded = jsonDecode(line);
      } catch (e) {
        skippedRows++;
        errors.add('Line ${i + 1}: invalid JSON ($e)');
        continue;
      }

      if (decoded is! Map) {
        skippedRows++;
        errors.add('Line ${i + 1}: expected JSON object');
        continue;
      }
      validJsonLines++;

      final row = Map<String, dynamic>.from(decoded);
      final task = (row['task'] as String?)?.trim();
      if (task != null && task.isNotEmpty && task != 'ontology_extraction') {
        skippedRows++;
        continue;
      }

      final triples = _extractTriplesFromRow(row);
      if (triples == null) {
        skippedRows++;
        if (task == 'ontology_extraction') {
          errors.add('Line ${i + 1}: could not parse extraction triples');
        }
        continue;
      }

      extractionRows++;
      final metadata = row['metadata'] is Map
          ? Map<String, dynamic>.from(row['metadata'] as Map)
          : const <String, dynamic>{};
      final isAnonymized = metadata['anonymized'] == true;
      final metaSubjectKey =
          !isAnonymized ? (metadata['subjectKey'] as String?)?.trim() : null;
      final metaObjectKey =
          !isAnonymized ? (metadata['objectKey'] as String?)?.trim() : null;

      for (var tIdx = 0; tIdx < triples.length; tIdx++) {
        final item = triples[tIdx];
        final subject = (item['subject'] as String? ?? '').trim();
        final predicate = (item['predicate'] as String? ?? '').trim();
        final object = (item['object'] as String? ?? '').trim();
        if (subject.isEmpty || predicate.isEmpty || object.isEmpty) {
          continue;
        }

        final subjectType = (item['subjectType'] as String? ?? 'Entity').trim();
        final objectType = (item['objectType'] as String? ?? 'Entity').trim();
        final confidence = (item['confidence'] as num?)?.toDouble() ?? 1.0;

        final itemSubjectKey = (item['subjectKey'] as String?)?.trim();
        final itemObjectKey = (item['objectKey'] as String?)?.trim();
        final effectiveSubjectKey = (itemSubjectKey != null &&
                itemSubjectKey.isNotEmpty)
            ? itemSubjectKey
            : (triples.length == 1 &&
                    metaSubjectKey != null &&
                    metaSubjectKey.isNotEmpty
                ? metaSubjectKey
                : null);
        final effectiveObjectKey = (itemObjectKey != null &&
                itemObjectKey.isNotEmpty)
            ? itemObjectKey
            : (triples.length == 1 &&
                    metaObjectKey != null &&
                    metaObjectKey.isNotEmpty
                ? metaObjectKey
                : null);

        final res = await ontology.assertFact(
          subjectLabel: subject,
          subjectType: subjectType.isEmpty ? 'Entity' : subjectType,
          subjectKey: effectiveSubjectKey,
          predicate: predicate,
          objectLabel: object,
          objectType: objectType.isEmpty ? 'Entity' : objectType,
          objectKey: effectiveObjectKey,
          confidence: confidence,
        );

        if (res.wasDuplicate) {
          duplicateFacts++;
        } else {
          importedFacts++;
        }
        replacedFacts += res.replacedCount;
      }
    }

    if (linesProcessed > 0 && validJsonLines == 0) {
      throw const FormatException('Invalid JSONL dataset: no valid JSON rows found');
    }

    return OntologyDatasetImportResult(
      linesProcessed: linesProcessed,
      extractionRows: extractionRows,
      importedFacts: importedFacts,
      duplicateFacts: duplicateFacts,
      replacedFacts: replacedFacts,
      skippedRows: skippedRows,
      errors: errors,
    );
  }

  static List<Map<String, dynamic>>? _extractTriplesFromRow(
    Map<String, dynamic> row,
  ) {
    if (row['triples'] is List) {
      return (row['triples'] as List)
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList();
    }

    String? rawAssistant;
    if (row['messages'] is List) {
      final messages = row['messages'] as List;
      for (var i = messages.length - 1; i >= 0; i--) {
        final msg = messages[i];
        if (msg is Map && msg['role'] == 'assistant') {
          rawAssistant = msg['content']?.toString();
          break;
        }
      }
    } else if (row['output'] is String) {
      rawAssistant = row['output'] as String;
    }

    if (rawAssistant == null || rawAssistant.trim().isEmpty) return null;

    var cleaned = rawAssistant.trim();
    cleaned = cleaned
        .replaceAll(RegExp(r'^```(?:json)?\s*', multiLine: true), '')
        .replaceAll(RegExp(r'```\s*$', multiLine: true), '')
        .trim();

    final startIdx = cleaned.indexOf('[');
    final endIdx = cleaned.lastIndexOf(']');
    if (startIdx == -1 || endIdx == -1 || endIdx < startIdx) return null;

    try {
      final decoded = jsonDecode(cleaned.substring(startIdx, endIdx + 1));
      if (decoded is! List) return null;
      return decoded
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList();
    } catch (_) {
      return null;
    }
  }

  static List<String> _pickPreviewLines(
    List<Map<String, dynamic>> rows,
    List<String> encodedLines,
  ) {
    if (rows.isEmpty || encodedLines.isEmpty) return const [];
    final previews = <String>[];
    final seenTasks = <String>{};

    // Prefer up to 2 diverse task previews (e.g., extraction + qa)
    for (var i = 0; i < rows.length && previews.length < 2; i++) {
      final task = rows[i]['task']?.toString() ?? '';
      if (seenTasks.add(task)) {
        previews.add(encodedLines[i]);
      }
    }
    if (previews.length < 2 && encodedLines.length >= 2) {
      for (var i = 0; i < encodedLines.length && previews.length < 2; i++) {
        if (!previews.contains(encodedLines[i])) {
          previews.add(encodedLines[i]);
        }
      }
    }
    return previews;
  }

  static String _buildExtractionSentence(
    _PreparedTriple item, {
    required int variant,
  }) {
    final s = item.subjectLabel;
    final o = item.objectLabel;
    final p = item.original.predicate;
    final alt = variant.isOdd;

    switch (p) {
      case 'WOHNT_IN':
        return alt ? '$s lives in $o.' : '$s wohnt in $o.';
      case 'HAT_ADRESSE':
        return alt
            ? 'The address of $s is $o.'
            : 'Die Adresse von $s lautet $o.';
      case 'HAT_TELEFON':
        return alt
            ? 'You can reach $s by phone at $o.'
            : 'Die Telefonnummer von $s ist $o.';
      case 'HAT_EMAIL':
        return alt
            ? 'The email address for $s is $o.'
            : 'Du erreichst $s per E-Mail unter $o.';
      case 'HAT_GEBURTSTAG':
        return alt
            ? '$s was born on $o.'
            : '$s hat am $o Geburtstag.';
      case 'ARBEITET_AN':
        return alt
            ? '$s is currently working on the project $o.'
            : '$s arbeitet aktuell am Projekt $o.';
      case 'ARBEITET_BEI':
        return alt ? '$s works at $o.' : '$s arbeitet bei $o.';
      case 'LIEGT_IN':
        return alt ? '$s is located in $o.' : '$s liegt in $o.';
      case 'TEIL_VON':
        return alt ? '$s is part of $o.' : '$s ist ein Teil von $o.';
      case 'MAG':
        return alt ? '$s likes $o.' : '$s mag $o.';
      case 'MAG_NICHT':
        return alt ? '$s dislikes $o.' : '$s mag $o nicht.';
      case 'HAT_BERUF':
        return alt ? '$s works as a $o.' : '$s ist beruflich $o.';
      case 'BENUTZT':
        return alt ? '$s uses $o.' : '$s benutzt $o.';
      case 'SPRICHT':
        return alt ? '$s speaks $o.' : '$s spricht $o.';
      case 'KENNT':
        return alt ? '$s knows $o.' : '$s kennt $o.';
      case 'IST_KIND_VON':
        return alt ? '$s is a child of $o.' : '$s ist ein Kind von $o.';
      case 'IST_SOHN_VON':
        return alt ? '$s is the son of $o.' : '$s ist der Sohn von $o.';
      case 'IST_TOCHTER_VON':
        return alt
            ? '$s is the daughter of $o.'
            : '$s ist die Tochter von $o.';
      case 'IST_ELTERNTEIL_VON':
        return alt
            ? '$s is a parent of $o.'
            : '$s ist ein Elternteil von $o.';
      case 'IST_PARTNER_VON':
        return alt
            ? '$s is the partner of $o.'
            : '$s ist der Partner bzw. die Partnerin von $o.';
      case 'DARF_NUTZEN':
        return 'Der Agent $s darf den Skill $o nutzen.';
      case 'HAT_KOMPETENZ':
        return 'Der Agent $s hat Kompetenz im Bereich $o.';
      case 'GEHOERT_ZU_DOMAIN':
        return 'Der Skill $s gehört zur Domain $o.';
      case 'BENOETIGT_SKILL':
        return 'Der Skill $s benötigt den Skill $o.';
      case 'ERFORDERT_HITL':
        return 'Der Skill $s erfordert eine Human-in-the-Loop-Freigabe ($o).';
      default:
        final readable = p.toLowerCase().replaceAll('_', ' ');
        return '$s steht in Relation "$readable" zu $o.';
    }
  }

  static ({String question, String answer}) _buildSingleHopQa(
    _PreparedTriple item,
  ) {
    final s = item.subjectLabel;
    final o = item.objectLabel;
    final p = item.original.predicate;

    switch (p) {
      case 'WOHNT_IN':
        return (question: 'Wo wohnt $s?', answer: '$s wohnt in $o.');
      case 'HAT_ADRESSE':
        return (
          question: 'Wie lautet die Adresse von $s?',
          answer: 'Die Adresse von $s lautet $o.',
        );
      case 'HAT_TELEFON':
        return (
          question: 'Wie lautet die Telefonnummer von $s?',
          answer: 'Die Telefonnummer von $s ist $o.',
        );
      case 'HAT_EMAIL':
        return (
          question: 'Wie lautet die E-Mail-Adresse von $s?',
          answer: 'Die E-Mail-Adresse von $s lautet $o.',
        );
      case 'HAT_GEBURTSTAG':
        return (
          question: 'Wann hat $s Geburtstag?',
          answer: '$s hat am $o Geburtstag.',
        );
      case 'ARBEITET_AN':
        return (
          question: 'Woran arbeitet $s?',
          answer: '$s arbeitet an $o.',
        );
      case 'ARBEITET_BEI':
        return (
          question: 'Wo arbeitet $s?',
          answer: '$s arbeitet bei $o.',
        );
      case 'LIEGT_IN':
        return (question: 'Wo liegt $s?', answer: '$s liegt in $o.');
      case 'TEIL_VON':
        return (
          question: 'Wovon ist $s ein Teil?',
          answer: '$s ist ein Teil von $o.',
        );
      case 'MAG':
        return (question: 'Was mag $s?', answer: '$s mag $o.');
      case 'MAG_NICHT':
        return (question: 'Was mag $s nicht?', answer: '$s mag $o nicht.');
      case 'HAT_BERUF':
        return (
          question: 'Welchen Beruf hat $s?',
          answer: '$s arbeitet als $o.',
        );
      case 'BENUTZT':
        return (question: 'Was benutzt $s?', answer: '$s benutzt $o.');
      case 'SPRICHT':
        return (
          question: 'Welche Sprache spricht $s?',
          answer: '$s spricht $o.',
        );
      case 'KENNT':
        return (question: 'Wen kennt $s?', answer: '$s kennt $o.');
      case 'IST_KIND_VON':
        return (
          question: 'Wessen Kind ist $s?',
          answer: '$s ist ein Kind von $o.',
        );
      case 'IST_SOHN_VON':
        return (
          question: 'Wessen Sohn ist $s?',
          answer: '$s ist der Sohn von $o.',
        );
      case 'IST_TOCHTER_VON':
        return (
          question: 'Wessen Tochter ist $s?',
          answer: '$s ist die Tochter von $o.',
        );
      case 'IST_ELTERNTEIL_VON':
        return (
          question: 'Für wen ist $s ein Elternteil?',
          answer: '$s ist ein Elternteil von $o.',
        );
      case 'IST_PARTNER_VON':
        return (
          question: 'Wer ist der Partner bzw. die Partnerin von $s?',
          answer: '$s ist der Partner bzw. die Partnerin von $o.',
        );
      case 'DARF_NUTZEN':
        return (
          question: 'Welchen Skill darf der Agent $s nutzen?',
          answer: 'Der Agent $s darf den Skill $o nutzen.',
        );
      case 'HAT_KOMPETENZ':
        return (
          question: 'Welche Kompetenz hat der Agent $s?',
          answer: 'Der Agent $s hat Kompetenz im Bereich $o.',
        );
      case 'GEHOERT_ZU_DOMAIN':
        return (
          question: 'Zu welcher Domain gehört der Skill $s?',
          answer: 'Der Skill $s gehört zur Domain $o.',
        );
      case 'BENOETIGT_SKILL':
        return (
          question: 'Welchen anderen Skill benötigt $s?',
          answer: 'Der Skill $s benötigt $o.',
        );
      case 'ERFORDERT_HITL':
        return (
          question: 'Welche Sicherheitsrichtlinie gilt für den Skill $s?',
          answer: 'Der Skill $s erfordert: $o.',
        );
      default:
        final readable = p.toLowerCase().replaceAll('_', ' ');
        return (
          question: 'Was gilt für $s bezüglich "$readable"?',
          answer: 'Für $s gilt ($p): $o.',
        );
    }
  }

  static ({String question, String answer})? _buildTwoHopQa(
    _PreparedTriple first,
    _PreparedTriple second,
  ) {
    final p1 = first.original.predicate;
    final p2 = second.original.predicate;
    final a = first.subjectLabel;
    final b = first.objectLabel;
    final c = second.objectLabel;

    if (p1 == 'WOHNT_IN' && p2 == 'LIEGT_IN') {
      return (
        question: 'In welchem Land bzw. welcher Region liegt der Wohnort von $a?',
        answer: '$a wohnt in $b, und $b liegt in $c.',
      );
    }
    if (p1 == 'LIEGT_IN' && p2 == 'LIEGT_IN') {
      return (
        question: 'In welcher übergeordneten Region liegt $a?',
        answer: '$a liegt in $b, welches wiederum in $c liegt.',
      );
    }
    if ((p1 == 'IST_KIND_VON' ||
            p1 == 'IST_SOHN_VON' ||
            p1 == 'IST_TOCHTER_VON') &&
        p2 == 'WOHNT_IN') {
      return (
        question: 'Wo wohnt der Elternteil von $a ($b)?',
        answer: '$a ist Kind von $b, und $b wohnt in $c.',
      );
    }
    if (p1 == 'ARBEITET_BEI' && p2 == 'LIEGT_IN') {
      return (
        question: 'In welcher Region befindet sich der Arbeitgeber von $a?',
        answer: '$a arbeitet bei $b, und $b liegt in $c.',
      );
    }
    if (p1 == 'DARF_NUTZEN' && p2 == 'GEHOERT_ZU_DOMAIN') {
      return (
        question: 'Zu welcher Domain gehört der Skill $b, den $a nutzen darf?',
        answer: 'Der Agent $a darf den Skill $b nutzen, der zur Domain $c gehört.',
      );
    }
    if (p1 == 'DARF_NUTZEN' && p2 == 'BENOETIGT_SKILL') {
      return (
        question: 'Welche Skill-Abhängigkeit hat der für $a freigegebene Skill $b?',
        answer: 'Der Agent $a darf $b nutzen, und $b benötigt den Skill $c.',
      );
    }
    return null;
  }
}

class _PreparedTriple {
  const _PreparedTriple({
    required this.original,
    required this.subjectLabel,
    required this.objectLabel,
  });

  final OntologyTriple original;
  final String subjectLabel;
  final String objectLabel;
}

class _PiiAnonymizer {
  _PiiAnonymizer._({
    required Map<String, String> keyMap,
    required Map<String, String> labelMap,
    required List<MapEntry<String, String>> scrubReplacements,
  })  : _keyMap = keyMap,
        _labelMap = labelMap,
        _scrubReplacements = scrubReplacements;

  final Map<String, String> _keyMap;
  final Map<String, String> _labelMap;
  final List<MapEntry<String, String>> _scrubReplacements;

  static final RegExp _emailRegex = RegExp(
    r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}',
  );
  static final RegExp _phoneRegex = RegExp(
    r'(?:\+|00)\d[\d\s\-/()]{6,}\d|\b0\d{2}[\s\-/]?\d{3}[\s\-/]?\d{2}[\s\-/]?\d{2}\b',
  );

  static const Set<String> _personPredicates = {
    'IST_KIND_VON',
    'IST_SOHN_VON',
    'IST_TOCHTER_VON',
    'IST_ELTERNTEIL_VON',
    'IST_PARTNER_VON',
    'KENNT',
  };

  factory _PiiAnonymizer.fromTriples(List<OntologyTriple> triples) {
    final keyMap = <String, String>{};
    final labelMap = <String, String>{};
    final personIndexByKey = <String, int>{};

    var personCount = 0;
    var placeCount = 0;
    var addressCount = 0;
    var phoneCount = 0;
    var emailCount = 0;
    var dateCount = 0;

    String registerMapping(
      OntologyNode node,
      String placeholder,
    ) {
      final normLabel = node.label.trim().toLowerCase();
      keyMap[node.canonicalKey] = placeholder;
      if (normLabel.isNotEmpty) {
        labelMap.putIfAbsent(normLabel, () => placeholder);
      }
      return placeholder;
    }

    String assignPerson(OntologyNode node) {
      final existing = keyMap[node.canonicalKey] ??
          labelMap[node.label.trim().toLowerCase()];
      if (existing != null) {
        keyMap[node.canonicalKey] = existing;
        return existing;
      }
      final idx = personCount++;
      final placeholder = 'Person_${_alphaIndex(idx)}';
      personIndexByKey[node.canonicalKey] = idx;
      return registerMapping(node, placeholder);
    }

    String assignPlace(OntologyNode node) {
      final existing = keyMap[node.canonicalKey] ??
          labelMap[node.label.trim().toLowerCase()];
      if (existing != null) {
        keyMap[node.canonicalKey] = existing;
        return existing;
      }
      final placeholder = 'Ort_${_alphaIndex(placeCount++)}';
      return registerMapping(node, placeholder);
    }

    String assignAddress(OntologyNode node) {
      final existing = keyMap[node.canonicalKey];
      if (existing != null) return existing;
      final placeholder = 'Adresse_${_alphaIndex(addressCount++)}';
      return registerMapping(node, placeholder);
    }

    String assignPhone(OntologyNode node) {
      final existing = keyMap[node.canonicalKey];
      if (existing != null) return existing;
      final suffix = (phoneCount++).toString().padLeft(2, '0');
      final placeholder = '+41 00 000 00 $suffix';
      return registerMapping(node, placeholder);
    }

    String assignEmail(OntologyNode node, OntologyNode subjectNode) {
      final existing = keyMap[node.canonicalKey];
      if (existing != null) return existing;
      final ownerIdx = personIndexByKey[subjectNode.canonicalKey];
      String candidate;
      if (ownerIdx != null) {
        final base = 'person_${_alphaIndex(ownerIdx).toLowerCase()}@example.org';
        if (!keyMap.values.contains(base)) {
          candidate = base;
        } else {
          candidate =
              'person_${_alphaIndex(emailCount++).toLowerCase()}@example.org';
        }
      } else {
        candidate =
            'person_${_alphaIndex(emailCount++).toLowerCase()}@example.org';
      }
      while (keyMap.values.contains(candidate)) {
        candidate =
            'person_${_alphaIndex(emailCount++).toLowerCase()}@example.org';
      }
      emailCount++;
      return registerMapping(node, candidate);
    }

    String assignDate(OntologyNode node) {
      final existing = keyMap[node.canonicalKey];
      if (existing != null) return existing;
      final day = ((dateCount % 28) + 1).toString().padLeft(2, '0');
      final year = 1990 + (dateCount ~/ 28);
      dateCount++;
      final placeholder = '$day.01.$year';
      return registerMapping(node, placeholder);
    }

    // Pass 1: Register all Person nodes first so emails can align with Person_A, etc.
    for (final triple in triples) {
      if (triple.isGovernance) continue;
      if (_isPersonNode(triple.subject) ||
          _personPredicates.contains(triple.predicate)) {
        assignPerson(triple.subject);
      }
      if (_isPersonNode(triple.object) ||
          _personPredicates.contains(triple.predicate)) {
        assignPerson(triple.object);
      }
    }

    // Pass 2: Register explicit contact details first so addresses take precedence over generic Places
    for (final triple in triples) {
      if (triple.isGovernance) continue;
      switch (triple.predicate) {
        case 'HAT_ADRESSE':
          assignAddress(triple.object);
          break;
        case 'HAT_TELEFON':
          assignPhone(triple.object);
          break;
        case 'HAT_EMAIL':
          assignEmail(triple.object, triple.subject);
          break;
        case 'HAT_GEBURTSTAG':
          assignDate(triple.object);
          break;
      }
    }

    // Pass 3: Register remaining Places, inferred Contacts, and Dates
    for (final triple in triples) {
      if (triple.isGovernance) continue;

      if (_isPlaceNode(triple.subject)) {
        assignPlace(triple.subject);
      }

      if (OntologyDatasetExportOptions.contactDetailPredicates
          .contains(triple.predicate)) {
        continue;
      }

      if (_isPlaceNode(triple.object)) {
        assignPlace(triple.object);
      } else if (_emailRegex.hasMatch(triple.object.label)) {
        assignEmail(triple.object, triple.subject);
      } else if (triple.object.entityType == 'Contact' &&
          _phoneRegex.hasMatch(triple.object.label)) {
        assignPhone(triple.object);
      } else if (triple.object.entityType == 'Date') {
        assignDate(triple.object);
      }
    }

    // Build longest-first literal scrubbing pairs from real labels
    final scrubMap = <String, String>{};
    for (final triple in triples) {
      if (triple.isGovernance) continue;
      for (final node in [triple.subject, triple.object]) {
        final placeholder = keyMap[node.canonicalKey];
        final raw = node.label.trim();
        if (placeholder != null && raw.length >= 2) {
          scrubMap[raw] = placeholder;
        }
      }
    }
    final scrubReplacements = scrubMap.entries.toList()
      ..sort((a, b) => b.key.length.compareTo(a.key.length));

    return _PiiAnonymizer._(
      keyMap: keyMap,
      labelMap: labelMap,
      scrubReplacements: scrubReplacements,
    );
  }

  String anonymizeNode(OntologyNode node, {bool isGovernance = false}) {
    if (isGovernance ||
        OntologyStoreService.governanceEntityTypes.contains(node.entityType)) {
      return _scrubContactsOnly(node.label);
    }
    final mapped =
        _keyMap[node.canonicalKey] ?? _labelMap[node.label.trim().toLowerCase()];
    if (mapped != null) return mapped;
    return _scrubText(node.label);
  }

  String anonymizeObject(
    OntologyNode objectNode, {
    required String predicate,
    required OntologyNode subjectNode,
    bool isGovernance = false,
  }) {
    if (isGovernance ||
        OntologyStoreService.governanceEntityTypes
            .contains(objectNode.entityType)) {
      return _scrubContactsOnly(objectNode.label);
    }
    final mapped = _keyMap[objectNode.canonicalKey] ??
        _labelMap[objectNode.label.trim().toLowerCase()];
    if (mapped != null) return mapped;
    return _scrubText(objectNode.label);
  }

  String _scrubContactsOnly(String input) {
    var out = input.replaceAll(_emailRegex, 'kontakt@example.org');
    out = out.replaceAll(_phoneRegex, '+41 00 000 00 00');
    return out;
  }

  String _scrubText(String input) {
    var out = _scrubContactsOnly(input);
    for (final entry in _scrubReplacements) {
      final raw = entry.key;
      final replacement = entry.value;
      final pattern = raw.length >= 4
          ? RegExp(
              '(^|[^\\p{L}\\p{N}_])${RegExp.escape(raw)}(\$|[^\\p{L}\\p{N}_])',
              caseSensitive: false,
              unicode: true,
            )
          : RegExp(
              '(^|[^\\p{L}\\p{N}_])${RegExp.escape(raw)}(\$|[^\\p{L}\\p{N}_])',
              unicode: true,
            );
      out = out.replaceAllMapped(
        pattern,
        (m) => '${m.group(1) ?? ''}$replacement${m.group(2) ?? ''}',
      );
    }
    return out;
  }

  static bool _isPersonNode(OntologyNode node) {
    return node.entityType == 'Person' ||
        node.canonicalKey == OntologyStoreService.primaryUserKey ||
        node.canonicalKey.startsWith('person:') ||
        node.canonicalKey.startsWith('user:');
  }

  static bool _isPlaceNode(OntologyNode node) {
    return node.entityType == 'Place' ||
        node.canonicalKey.startsWith('place:');
  }

  static String _alphaIndex(int index) {
    var n = index;
    final chars = <String>[];
    do {
      chars.add(String.fromCharCode(65 + (n % 26)));
      n = (n ~/ 26) - 1;
    } while (n >= 0);
    return chars.reversed.join();
  }
}
