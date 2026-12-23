// Ghost — Configuration schema validation.

import '../infra/errors.dart';
import 'config.dart';

/// Validates a [GhostConfig] and returns a list of validation errors.
/// Returns an empty list if the config is valid.
List<String> validateConfig(GhostConfig config) {
  final errors = <String>[];

  // Gateway validation
  _validateGateway(config.gateway, errors);

  // Agent validation
  _validateAgent(config.agent, errors);

  // Memory validation
  _validateMemory(config.memory, errors);

  // Session validation
  _validateSession(config.session, errors);

  // Tools validation
  _validateTools(config.tools, errors);

  // User validation
  _validateUser(config.user, errors);

  // Identity validation
  _validateIdentity(config.identity, errors);

  // Integrations validation
  _validateIntegrations(config.integrations, errors);

  // Custom Agents validation
  _validateCustomAgents(config.customAgents, errors);

  // Security validation
  _validateSecurity(config.security, errors);

  // Coding validation
  _validateCoding(config.coding, errors);

  // Billing validation
  _validateBilling(config.billing, errors);

  // Workspaces validation
  _validateWorkspaces(config.workspaces, errors);

  return errors;
}

/// Validates a config and throws [ConfigError] if invalid.
void assertConfigValid(GhostConfig config) {
  final errors = validateConfig(config);
  if (errors.isNotEmpty) {
    throw ConfigError(
      'Invalid configuration:\n  - ${errors.join('\n  - ')}',
      code: 'INVALID_CONFIG',
    );
  }
}

/// Validates raw JSON before parsing, returns errors found.
List<String> validateConfigJson(Map<String, dynamic> json) {
  final errors = <String>[];

  // Check top-level keys
  final validTopLevel = {
    'gateway',
    'agent',
    'channels',
    'tools',
    'memory',
    'session',
    'user',
    'identity',
    'integrations',
    'customAgents',
    'security',
    'coding',
    'billing',
    'workspaces',
    'plugins',
  };
  for (final key in json.keys) {
    if (!validTopLevel.contains(key)) {
      errors.add('Unknown top-level config key: "$key"');
    }
  }

  // Try to parse and validate
  try {
    final config = GhostConfig.fromJson(json);
    errors.addAll(validateConfig(config));
  } on TypeError catch (e) {
    errors.add('Type error in config: $e');
  } on FormatException catch (e) {
    errors.add('Format error in config: $e');
  }

  return errors;
}

void _validateGateway(GatewayConfig gateway, List<String> errors) {
  if (gateway.port < 1 || gateway.port > 65535) {
    errors.add(
      'gateway.port must be between 1 and 65535 (got ${gateway.port})',
    );
  }

  if (gateway.auth.mode == AuthMode.token && gateway.auth.tokenHash == null) {
    // Token mode without a hash is valid — means generate on first run
  }

  if (gateway.auth.mode == AuthMode.password &&
      gateway.auth.passwordHash == null) {
    errors.add(
      'gateway.auth.passwordHash is required when auth mode is "password"',
    );
  }

  // Warn: binding to all interfaces without auth
  if (gateway.bind == BindMode.all && gateway.auth.mode == AuthMode.none) {
    errors.add(
      'SECURITY: gateway.bind is "all" but auth mode is "none" — '
      'this exposes the gateway without authentication!',
    );
  }
}

void _validateAgent(AgentConfig agent, List<String> errors) {
  if (agent.maxTokens < 1) {
    errors.add('agent.maxTokens must be >= 1 (got ${agent.maxTokens})');
  }

  if (agent.maxTokens > 200000) {
    errors.add('agent.maxTokens exceeds 200000 (got ${agent.maxTokens})');
  }

  final validThinking = {
    'auto',
    'off',
    'minimal',
    'low',
    'medium',
    'high',
    'xhigh',
  };
  if (!validThinking.contains(agent.thinkingMode)) {
    errors.add(
      'agent.thinkingMode must be one of $validThinking '
      '(got "${agent.thinkingMode}")',
    );
  }

  for (final slug in agent.disabledSkills) {
    if (slug.trim().isEmpty) {
      errors.add('agent.disabledSkills must not contain empty skill slugs');
      break;
    }
  }

  for (final comp in agent.competencies) {
    if (comp.trim().isEmpty) {
      errors.add('agent.competencies must not contain empty entries');
      break;
    }
  }
}

void _validateMemory(MemoryConfig memory, List<String> errors) {
  final validBackends = {'sqlite', 'hive', 'qmd'};
  if (!validBackends.contains(memory.backend)) {
    errors.add(
      'memory.backend must be one of $validBackends '
      '(got "${memory.backend}")',
    );
  }

  if (memory.chunkSize < 50) {
    errors.add('memory.chunkSize must be >= 50 (got ${memory.chunkSize})');
  }

  if (memory.chunkOverlap < 0) {
    errors.add('memory.chunkOverlap must be >= 0 (got ${memory.chunkOverlap})');
  }

  if (memory.chunkOverlap >= memory.chunkSize) {
    errors.add(
      'memory.chunkOverlap (${memory.chunkOverlap}) must be less than '
      'chunkSize (${memory.chunkSize})',
    );
  }

  final totalWeight = memory.vectorWeight + memory.bm25Weight;
  if ((totalWeight - 1.0).abs() > 0.01) {
    errors.add(
      'memory.vectorWeight + bm25Weight must equal 1.0 (got $totalWeight)',
    );
  }
}

void _validateSession(SessionConfig session, List<String> errors) {
  if (session.maxHistory < 1) {
    errors.add('session.maxHistory must be >= 1 (got ${session.maxHistory})');
  }

  if (session.pruneAfterDays < 0) {
    errors.add(
      'session.pruneAfterDays must be >= 0 (got ${session.pruneAfterDays})',
    );
  }

  final validFormats = {'jsonl', 'json'};
  if (!validFormats.contains(session.transcriptFormat)) {
    errors.add(
      'session.transcriptFormat must be one of $validFormats '
      '(got "${session.transcriptFormat}")',
    );
  }
}

void _validateTools(ToolsConfig tools, List<String> errors) {
  final validProfiles = {'minimal', 'coding', 'messaging', 'full'};
  if (!validProfiles.contains(tools.profile)) {
    errors.add(
      'tools.profile must be one of $validProfiles '
      '(got "${tools.profile}")',
    );
  }

  // Check for conflicts: same tool in allow and deny
  final conflicts = tools.allow.toSet().intersection(tools.deny.toSet());
  if (conflicts.isNotEmpty) {
    errors.add(
      'tools.allow and tools.deny have conflicting entries: $conflicts '
      '(deny always wins)',
    );
  }
}

void _validateCoding(CodingConfig coding, List<String> errors) {
  if (coding.mcpIdleTimeoutSeconds < 10 || coding.mcpIdleTimeoutSeconds > 3600) {
    errors.add(
      'coding.mcpIdleTimeoutSeconds must be between 10 and 3600 '
      '(got ${coding.mcpIdleTimeoutSeconds})',
    );
  }
  if (coding.maxConcurrentMcpServers < 1 ||
      coding.maxConcurrentMcpServers > 10) {
    errors.add(
      'coding.maxConcurrentMcpServers must be between 1 and 10 '
      '(got ${coding.maxConcurrentMcpServers})',
    );
  }
  if (coding.maxVerifyAttempts < 0 || coding.maxVerifyAttempts > 5) {
    errors.add(
      'coding.maxVerifyAttempts must be between 0 and 5 '
      '(got ${coding.maxVerifyAttempts})',
    );
  }
}

void _validateUser(UserConfig user, List<String> errors) {
  // Mostly optional, but could validate timezone if needed
}

void _validateIdentity(IdentityConfig identity, List<String> errors) {
  if (identity.name.trim().isEmpty) {
    errors.add('identity.name must not be empty or whitespace');
  }
}

void _validateIntegrations(
    IntegrationsConfig integrations, List<String> errors) {
  // Validate integration specific fields if necessary
}

void _validateCustomAgents(
    List<CustomAgentConfig> agents, List<String> errors) {
  final ids = <String>{};
  for (final agent in agents) {
    if (agent.id.isEmpty) {
      errors.add('customAgents contains an agent with an empty id');
    } else if (ids.contains(agent.id)) {
      errors.add('Duplicate custom agent id: ${agent.id}');
    }
    ids.add(agent.id);

    if (agent.name.isEmpty) {
      errors.add('customAgent ${agent.id} must have a name');
    }

    for (final slug in agent.disabledSkills) {
      if (slug.trim().isEmpty) {
        errors.add(
          'customAgent ${agent.id}.disabledSkills must not contain empty skill slugs',
        );
        break;
      }
    }

    for (final comp in agent.competencies) {
      if (comp.trim().isEmpty) {
        errors.add(
          'customAgent ${agent.id}.competencies must not contain empty entries',
        );
        break;
      }
    }
  }
}

void _validateSecurity(SecurityConfig security, List<String> errors) {
  // Add any specific security validation if needed
  // For now, the enum parsing handles the level constraint
}

void _validateBilling(BillingConfig billing, List<String> errors) {
  if (billing.limit < 0) {
    errors.add('billing.limit must be non-negative (got ${billing.limit})');
  }
  if (billing.balance < 0) {
    // Note: balance could briefly go negative in some models or if a transaction overshoots,
    // but a warning/error or keeping it non-negative is standard. We won't block negative balances,
    // but we can warn or require it to be non-negative. Let's just allow it or check if it's less than 0.
  }
}

void _validateWorkspaces(WorkspacesConfig workspaces, List<String> errors) {
  if (workspaces.activeWorkspaceId.trim().isEmpty) {
    errors.add('workspaces.activeWorkspaceId must not be empty');
  }

  final ids = <String>{};
  for (final project in workspaces.projects) {
    if (project.id.trim().isEmpty) {
      errors.add('workspaces.projects contains an entry with an empty id');
    } else if (project.id == WorkspacesConfig.defaultWorkspaceId) {
      errors.add(
        'workspaces.projects must not use reserved id "${WorkspacesConfig.defaultWorkspaceId}"',
      );
    } else if (ids.contains(project.id)) {
      errors.add('Duplicate workspace project id: ${project.id}');
    }
    ids.add(project.id);

    if (project.name.trim().isEmpty) {
      errors.add('Workspace project ${project.id} must have a name');
    }
    if (project.rootPath.trim().isEmpty) {
      errors.add('Workspace project ${project.id} must have a rootPath');
    }
  }
}
