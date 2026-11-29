// Ghost — Swarm Board Persistence Store (JSON file-based, Pure Dart).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import 'swarm_models.dart';

final _log = Logger('Ghost.SwarmStore');

/// Persists Swarm runs and their board messages under `<stateDir>/swarms.json`.
class SwarmStore {
  SwarmStore({required this.stateDir});

  final String stateDir;

  String get _filePath => p.join(stateDir, 'swarms.json');

  Future<List<SwarmRun>> loadAll() async {
    final file = File(_filePath);
    if (!await file.exists()) return [];
    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      final runs = decoded
          .whereType<Map<String, dynamic>>()
          .map(SwarmRun.fromJson)
          .toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return runs;
    } catch (e) {
      _log.warning('Failed to load swarms from $_filePath: $e');
      return [];
    }
  }

  Future<void> saveAll(List<SwarmRun> runs) async {
    try {
      final dir = Directory(stateDir);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final sorted = List<SwarmRun>.from(runs)
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      final trimmed = sorted.take(25).toList();
      final file = File(_filePath);
      await file.writeAsString(
        const JsonEncoder.withIndent('  ').convert(
          trimmed.map((r) => r.toJson()).toList(),
        ),
      );
    } catch (e) {
      _log.warning('Failed to persist swarms to $_filePath: $e');
    }
  }
}
