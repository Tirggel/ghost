// Ghost — effective provider/model of a chat session.
//
// A session runs either with its own explicit pin (`agent.setSessionModel`) or
// with the defaults of the agent it belongs to (the identity or a custom
// agent). The UI must show/send exactly that value: echoing the *main* agent's
// defaults would silently override a custom agent's model, and values that were
// merely used in an earlier turn must never become a session pin.

import 'chat_session.dart';
import 'config_models.dart';

/// Provider/model a session actually runs with.
class SessionTarget {
  const SessionTarget({
    this.provider,
    this.model,
    this.thinkingEffort,
    this.isPinned = false,
  });

  final String? provider;
  final String? model;

  /// Effective thinking effort (`'auto'`, `'low'`, `'medium'`, `'high'`, `'xhigh'`, etc.).
  final String? thinkingEffort;

  /// True when the user pinned provider/model for this session explicitly.
  final bool isPinned;

  bool get isEmpty => provider == null && model == null;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SessionTarget &&
          runtimeType == other.runtimeType &&
          provider == other.provider &&
          model == other.model &&
          thinkingEffort == other.thinkingEffort &&
          isPinned == other.isPinned;

  @override
  int get hashCode => Object.hash(provider, model, thinkingEffort, isPinned);

  @override
  String toString() =>
      'SessionTarget(provider: $provider, model: $model, '
      'thinkingEffort: $thinkingEffort, isPinned: $isPinned)';
}

/// Resolves the provider/model and thinking effort for [session].
///
/// Order: explicit session pin → the session agent's own defaults (custom agent
/// or identity) → global agent config.
SessionTarget resolveSessionTarget({
  required ChatSession? session,
  required AppConfig config,
}) {
  final agentId = session?.agentId;
  CustomAgentConfig? custom;
  if (agentId != null &&
      agentId.isNotEmpty &&
      agentId != 'default' &&
      agentId != 'default-agent') {
    custom = config.customAgents
        .where((agent) => agent.id == agentId)
        .firstOrNull;
  }

  final agentThinking = custom?.thinkingMode ?? config.agent.thinkingMode;
  final sessionThinking = session?.thinkingEffort;
  final effectiveThinking =
      (sessionThinking != null && sessionThinking.trim().isNotEmpty)
          ? sessionThinking.trim()
          : agentThinking;

  final pinnedProvider = session?.provider;
  final pinnedModel = session?.model;
  if ((pinnedProvider != null && pinnedProvider.isNotEmpty) ||
      (pinnedModel != null && pinnedModel.isNotEmpty)) {
    return SessionTarget(
      provider: pinnedProvider,
      model: pinnedModel,
      thinkingEffort: effectiveThinking,
      isPinned: true,
    );
  }

  if (custom != null) {
    return SessionTarget(
      provider: custom.provider ?? config.agent.provider,
      model: custom.model ?? config.agent.model,
      thinkingEffort: effectiveThinking,
    );
  }

  return SessionTarget(
    provider: config.agent.provider,
    model: config.agent.model,
    thinkingEffort: effectiveThinking,
  );
}
