import 'dart:async';
import 'memory.dart';
import 'rag_memory.dart';
import 'ontology/ontology_extractor.dart';
import 'ontology/ontology_store_service.dart';
import '../config/config.dart';
import '../infra/errors.dart';
import '../models/provider.dart';

class MemorySystem {
  MemorySystem({
    required this.standard,
    required this.rag,
    this.ontology,
  });

  final MemoryEngine standard;
  final RAGMemoryEngine rag;
  final OntologyStoreService? ontology;

  bool get isOntologyEnabled =>
      ontology != null &&
      ontology!.isInitialized &&
      ontology!.config.ontologyEnabled;

  bool get isOntologyAutoExtractEnabled =>
      isOntologyEnabled && ontology!.config.ontologyAutoExtract;

  Future<String> queryOntology(
    String text, {
    UserConfig? userConfig,
    int maxDepth = 2,
    int maxFacts = 15,
  }) async {
    if (!isOntologyEnabled) return '';
    return OntologyExtractor.buildPreTurnContext(
      userMessage: text,
      ontology: ontology!,
      userConfig: userConfig,
      maxDepth: maxDepth,
      maxFacts: maxFacts,
    );
  }

  Future<List<String>> query(String text, {int limit = 5, String? category, AIModelProvider? activeProvider, String? workspaceDir}) async {
    final results = <String>[];
    if (standard.config.enabled) {
      results.addAll(await standard.query(text, limit: limit, category: category, activeProvider: activeProvider));
    }
    if (rag.config.ragEnabled) {
      if (workspaceDir != null && rag.config.workspaceRagEnabled) {
        // Workspace sync should run in background without stalling user message queries
        unawaited(rag.syncWorkspaceRag(workspaceDir));
      }
      // RAG must always use its own configured embedding provider, not the chat provider.
      results.addAll(
        await rag.query(
          text,
          category: category,
          workspacePath: workspaceDir,
        ),
      );
    }
    return results;
  }

  Future<void> add(String text, {Map<String, dynamic> metadata = const {}, AIModelProvider? activeProvider}) async {
    bool savedToAny = false;
    if (rag.config.ragEnabled) {
      // RAG must always use its own configured embedding provider, not the chat provider.
      await rag.add(text, metadata: metadata);
      savedToAny = true;
    } 
    if (standard.config.enabled) {
      await standard.add(text, metadata: metadata, activeProvider: activeProvider);
      savedToAny = true;
    }
    if (!savedToAny) {
      throw ToolError('Memory is disabled. Please tell the user to enable Standard or RAG Memory in the settings.');
    }
  }
}
