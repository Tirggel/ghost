# Ontology, System-1 & HITL Security

- **ObjectBox Ontology**: T-Box (`OntologyRelationDef`) + A-Box (`OntologyNode`, `OntologyEdge`). Functional predicates overwrite prior edges; transitive predicates support multi-hop queries (depth ≤ 4).
- **Memory-Poisoning Gate**: Post-turn `OntologyExtractor.extractAndAssertFacts` runs ONLY when `security.system1Middleware && !system1SecurityFlagged && !hitlWasTriggered && !isAborted()` and never on internal sessions. Infrastructure nodes/predicates are protected via `protectInfrastructure: true`.
- **System-1 Middleware**: Pre-flight prompt-injection / jailbreak (`>= 0.65` flag, `>= 0.88` block) and phishing detection; per-call dynamic payload risk scoring (`>= 0.65` forces HITL).
- **HITL & `ERFORDERT_HITL`**: Sensitive tools (`bash`, `write_file`, `edit_file`, `delete_file`, `browser*`, `binance_*`, payment/swap tools, `session_delete`) require approval unless exempted by explicit non-sensitive policy. Critical/finance/security skills and payment/trading tools can never opt out.
