import '../constants.dart';

// Single source of truth for model modalities & thinking support: the engine
// vocabulary. The UI must not keep its own copy (the two used to drift apart).
export '../../engine/models/model_capabilities.dart';
export '../../engine/models/thinking_effort.dart';

class UserConfig {

  UserConfig({
    required this.name,
    this.callSign,
    this.pronouns,
    this.notes,
    this.avatar,
    this.language,
    this.timezone,
  });

  factory UserConfig.fromJson(Map<String, dynamic> json) {
    return UserConfig(
      name: json['name'] as String? ?? '',
      callSign: json['callSign'] as String?,
      pronouns: json['pronouns'] as String?,
      notes: json['notes'] as String?,
      avatar: json['avatar'] as String?,
      language: json['language'] as String?,
      timezone: json['timezone'] as String?,
    );
  }
  final String name;
  final String? callSign;
  final String? pronouns;
  final String? notes;
  final String? avatar;
  final String? language;
  final String? timezone;

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'callSign': callSign,
      'pronouns': pronouns,
      'notes': notes,
      'avatar': avatar,
      'language': language,
      'timezone': timezone,
    };
  }

  dynamic operator [](String key) {
    switch (key) {
      case 'name': return name;
      case 'callSign': return callSign;
      case 'pronouns': return pronouns;
      case 'notes': return notes;
      case 'avatar': return avatar;
      case 'language': return language;
      case 'timezone': return timezone;
      default: return null;
    }
  }
}

class IdentityConfig {

  IdentityConfig({
    required this.name,
    this.creature,
    this.vibe,
    this.emoji,
    this.notes,
    this.avatar,
  });

  factory IdentityConfig.fromJson(Map<String, dynamic> json) {
    return IdentityConfig(
      name: json['name'] as String? ?? 'Ghost',
      creature: json['creature'] as String?,
      vibe: json['vibe'] as String?,
      emoji: json['emoji'] as String?,
      notes: json['notes'] as String?,
      avatar: json['avatar'] as String?,
    );
  }
  final String name;
  final String? creature;
  final String? vibe;
  final String? emoji;
  final String? notes;
  final String? avatar;

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'creature': creature,
      'vibe': vibe,
      'emoji': emoji,
      'notes': notes,
      'avatar': avatar,
    };
  }

  dynamic operator [](String key) {
    switch (key) {
      case 'name': return name;
      case 'creature': return creature;
      case 'vibe': return vibe;
      case 'emoji': return emoji;
      case 'notes': return notes;
      case 'avatar': return avatar;
      default: return null;
    }
  }
}

class AgentConfig {

  AgentConfig({
    this.provider,
    this.model,
    this.thinkingMode = 'auto',
    this.workspace,
    this.skills = const [],
    this.disabledSkills = const [],
    this.competencies = const [],
    this.designSystem = '',
  });

  factory AgentConfig.fromJson(Map<String, dynamic> json) {
    return AgentConfig(
      provider: json['provider'] as String?,
      model: json['model'] as String?,
      thinkingMode: json['thinkingMode'] as String? ?? 'auto',
      workspace: json['workspace'] as String?,
      skills: (json['skills'] as List<dynamic>?)?.cast<String>() ?? [],
      disabledSkills:
          (json['disabledSkills'] as List<dynamic>?)?.cast<String>() ?? [],
      competencies: (json['competencies'] as List<dynamic>?)
              ?.map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList() ??
          const [],
      designSystem: json['designSystem'] as String? ?? '',
    );
  }
  final String? provider;
  final String? model;
  final String thinkingMode;
  final String? workspace;
  final List<String> skills;
  final List<String> disabledSkills;
  final List<String> competencies;
  final String designSystem;

  List<String> resolveAllowedSkills(List<String> allInstalledSlugs) {
    final disabled = disabledSkills.toSet();
    return allInstalledSlugs.where((s) => !disabled.contains(s)).toList();
  }

  Map<String, dynamic> toJson() {
    return {
      'provider': provider,
      'model': model,
      'thinkingMode': thinkingMode,
      'workspace': workspace,
      'skills': skills,
      'disabledSkills': disabledSkills,
      'competencies': competencies,
      'designSystem': designSystem,
    };
  }
}

class CustomAgentConfig {
  const CustomAgentConfig({
    required this.id,
    required this.name,
    this.systemPrompt = '',
    this.cronSchedule,
    this.cronMessage = 'Run your scheduled task.',
    this.model,
    this.provider,
    this.thinkingMode = 'auto',
    this.skills = const [],
    this.disabledSkills = const [],
    this.competencies = const [],
    this.enabled = true,
    this.avatar,
    this.shouldSendChatHistory = true,
    this.designSystem = '',
  });

  factory CustomAgentConfig.fromJson(Map<String, dynamic> json) {
    return CustomAgentConfig(
      id: json['id'] as String,
      name: json['name'] as String,
      systemPrompt: json['systemPrompt'] as String? ?? '',
      cronSchedule: json['cronSchedule'] as String?,
      cronMessage: json['cronMessage'] as String? ?? 'Run your scheduled task.',
      model: json['model'] as String?,
      provider: json['provider'] as String?,
      thinkingMode: json['thinkingMode'] as String? ?? 'auto',
      skills: (json['skills'] as List<dynamic>?)?.cast<String>() ?? [],
      disabledSkills:
          (json['disabledSkills'] as List<dynamic>?)?.cast<String>() ?? [],
      competencies: (json['competencies'] as List<dynamic>?)
              ?.map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList() ??
          const [],
      enabled: json['enabled'] as bool? ?? true,
      avatar: json['avatar'] as String?,
      shouldSendChatHistory: json['shouldSendChatHistory'] as bool? ?? true,
      designSystem: json['designSystem'] as String? ?? '',
    );
  }

  final String id;
  final String name;
  final String systemPrompt;
  final String? cronSchedule;
  final String cronMessage;
  final String? model;
  final String? provider;
  final String thinkingMode;
  final List<String> skills;
  final List<String> disabledSkills;
  final List<String> competencies;
  final bool enabled;
  final String? avatar;
  final bool shouldSendChatHistory;
  final String designSystem;

  List<String> resolveAllowedSkills(List<String> allInstalledSlugs) {
    final disabled = disabledSkills.toSet();
    return allInstalledSlugs.where((s) => !disabled.contains(s)).toList();
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'systemPrompt': systemPrompt,
        if (cronSchedule != null) 'cronSchedule': cronSchedule,
        'cronMessage': cronMessage,
        if (model != null) 'model': model,
        if (provider != null) 'provider': provider,
        'thinkingMode': thinkingMode,
        'skills': skills,
        'disabledSkills': disabledSkills,
        'competencies': competencies,
        'enabled': enabled,
        if (avatar != null) 'avatar': avatar,
        'shouldSendChatHistory': shouldSendChatHistory,
        'designSystem': designSystem,
      };

  CustomAgentConfig copyWith({
    String? id,
    String? name,
    String? systemPrompt,
    String? cronSchedule,
    String? cronMessage,
    String? model,
    String? provider,
    String? thinkingMode,
    List<String>? skills,
    List<String>? disabledSkills,
    List<String>? competencies,
    bool? enabled,
    String? avatar,
    bool? shouldSendChatHistory,
    String? designSystem,
  }) {
    return CustomAgentConfig(
      id: id ?? this.id,
      name: name ?? this.name,
      systemPrompt: systemPrompt ?? this.systemPrompt,
      cronSchedule: cronSchedule ?? this.cronSchedule,
      cronMessage: cronMessage ?? this.cronMessage,
      model: model ?? this.model,
      provider: provider ?? this.provider,
      thinkingMode: thinkingMode ?? this.thinkingMode,
      skills: skills ?? this.skills,
      disabledSkills: disabledSkills ?? this.disabledSkills,
      competencies: competencies ?? this.competencies,
      enabled: enabled ?? this.enabled,
      avatar: avatar ?? this.avatar,
      shouldSendChatHistory:
          shouldSendChatHistory ?? this.shouldSendChatHistory,
      designSystem: designSystem ?? this.designSystem,
    );
  }
}

class MemoryConfig {

  MemoryConfig({
    this.enabled = true,
    this.ragEnabled = false,
    this.workspaceRagEnabled = false,
    this.ontologyEnabled = true,
    this.ontologyAutoExtract = true,
    this.backend = 'hive',
    this.embeddingProvider = '',
    this.embeddingModel = '',
    this.chunkSize = 400,
    this.chunkOverlap = 80,
    this.vectorWeight = 0.7,
    this.bm25Weight = 0.3,
  });

  factory MemoryConfig.fromJson(Map<String, dynamic> json) {
    return MemoryConfig(
      enabled: json['enabled'] as bool? ?? true,
      ragEnabled: json['ragEnabled'] as bool? ?? false,
      workspaceRagEnabled: json['workspaceRagEnabled'] as bool? ?? false,
      ontologyEnabled: json['ontologyEnabled'] as bool? ?? true,
      ontologyAutoExtract: json['ontologyAutoExtract'] as bool? ?? true,
      backend: json['backend'] as String? ?? 'hive',
      embeddingProvider: json['embeddingProvider'] as String? ?? '',
      embeddingModel: json['embeddingModel'] as String? ?? '',
      chunkSize: (json['chunkSize'] as num?)?.toInt() ?? 400,
      chunkOverlap: (json['chunkOverlap'] as num?)?.toInt() ?? 80,
      vectorWeight: (json['vectorWeight'] as num?)?.toDouble() ?? 0.7,
      bm25Weight: (json['bm25Weight'] as num?)?.toDouble() ?? 0.3,
    );
  }
  final bool enabled;
  final bool ragEnabled;
  final bool workspaceRagEnabled;
  final bool ontologyEnabled;
  final bool ontologyAutoExtract;
  final String backend;
  final String embeddingProvider;
  final String embeddingModel;
  final int chunkSize;
  final int chunkOverlap;
  final double vectorWeight;
  final double bm25Weight;

  Map<String, dynamic> toJson() {
    return {
      'enabled': enabled,
      'ragEnabled': ragEnabled,
      'workspaceRagEnabled': workspaceRagEnabled,
      'ontologyEnabled': ontologyEnabled,
      'ontologyAutoExtract': ontologyAutoExtract,
      'backend': backend,
      'embeddingProvider': embeddingProvider,
      'embeddingModel': embeddingModel,
      'chunkSize': chunkSize,
      'chunkOverlap': chunkOverlap,
      'vectorWeight': vectorWeight,
      'bm25Weight': bm25Weight,
    };
  }
}

class CodingConfig {
  const CodingConfig({
    this.enabled = true,
    this.autoRoute = true,
    this.verifyAfterEdit = true,
    this.mcpEnabled = true,
    this.mcpIdleTimeoutSeconds = 120,
    this.maxConcurrentMcpServers = 3,
    this.maxVerifyAttempts = 2,
  });

  factory CodingConfig.fromJson(Map<String, dynamic> json) {
    int clampInt(dynamic v, int fallback, int min, int max) {
      final parsed = v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? fallback;
      return parsed.clamp(min, max);
    }

    return CodingConfig(
      enabled: json['enabled'] as bool? ?? true,
      autoRoute: json['autoRoute'] as bool? ?? true,
      verifyAfterEdit: json['verifyAfterEdit'] as bool? ?? true,
      mcpEnabled: json['mcpEnabled'] as bool? ?? true,
      mcpIdleTimeoutSeconds:
          clampInt(json['mcpIdleTimeoutSeconds'], 120, 10, 3600),
      maxConcurrentMcpServers:
          clampInt(json['maxConcurrentMcpServers'], 3, 1, 10),
      maxVerifyAttempts: clampInt(json['maxVerifyAttempts'], 2, 0, 5),
    );
  }

  final bool enabled;
  final bool autoRoute;
  final bool verifyAfterEdit;
  final bool mcpEnabled;
  final int mcpIdleTimeoutSeconds;
  final int maxConcurrentMcpServers;
  final int maxVerifyAttempts;

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'autoRoute': autoRoute,
        'verifyAfterEdit': verifyAfterEdit,
        'mcpEnabled': mcpEnabled,
        'mcpIdleTimeoutSeconds': mcpIdleTimeoutSeconds,
        'maxConcurrentMcpServers': maxConcurrentMcpServers,
        'maxVerifyAttempts': maxVerifyAttempts,
      };
}

class ToolsConfig {

  ToolsConfig({
    this.profile = 'full',
    this.allow = const [],
    this.deny = const [],
    this.browserHeadless = true,
  });

  factory ToolsConfig.fromJson(Map<String, dynamic> json) {
    return ToolsConfig(
      profile: json['profile'] as String? ?? 'full',
      allow: (json['allow'] as List<dynamic>?)?.cast<String>() ?? [],
      deny: (json['deny'] as List<dynamic>?)?.cast<String>() ?? [],
      browserHeadless: json['browserHeadless'] as bool? ?? true,
    );
  }
  final String profile;
  final List<String> allow;
  final List<String> deny;
  final bool browserHeadless;

  Map<String, dynamic> toJson() {
    return {
      'profile': profile,
      'allow': allow,
      'deny': deny,
      'browserHeadless': browserHeadless,
    };
  }
}

enum SecurityLevel { none, low, medium, high }

class SecurityConfig {
  static const int defaultMaxToolIterations = 100;

  SecurityConfig({
    this.level = SecurityLevel.none,
    this.humanInTheLoop = false,
    this.promptHardening = false,
    this.restrictNetwork = false,
    this.promptAnalyzers = false,
    this.system1Middleware = true,
    this.maxToolIterations = defaultMaxToolIterations,
    this.channelSecurityAlerts = true,
    this.channelHitlConfirmation = true,
  });

  factory SecurityConfig.fromJson(Map<String, dynamic> json) {
    return SecurityConfig(
      level: SecurityLevel.values.firstWhere(
        (lvl) => lvl.name == (json['level'] as String?),
        orElse: () => SecurityLevel.none,
      ),
      humanInTheLoop: json['humanInTheLoop'] as bool? ?? false,
      promptHardening: json['promptHardening'] as bool? ?? false,
      restrictNetwork: json['restrictNetwork'] as bool? ?? false,
      promptAnalyzers: json['promptAnalyzers'] as bool? ?? false,
      system1Middleware: json['system1Middleware'] as bool? ?? true,
      maxToolIterations:
          (json['maxToolIterations'] as num?)?.toInt() ?? defaultMaxToolIterations,
      channelSecurityAlerts: json['channelSecurityAlerts'] as bool? ?? true,
      channelHitlConfirmation:
          json['channelHitlConfirmation'] as bool? ?? true,
    );
  }
  final SecurityLevel level;
  final bool humanInTheLoop;
  final bool promptHardening;
  final bool restrictNetwork;
  final bool promptAnalyzers;
  final bool system1Middleware;
  final int maxToolIterations;
  final bool channelSecurityAlerts;
  final bool channelHitlConfirmation;

  Map<String, dynamic> toJson() {
    return {
      'level': level.name,
      'humanInTheLoop': humanInTheLoop,
      'promptHardening': promptHardening,
      'restrictNetwork': restrictNetwork,
      'promptAnalyzers': promptAnalyzers,
      'system1Middleware': system1Middleware,
      'maxToolIterations': maxToolIterations,
      'channelSecurityAlerts': channelSecurityAlerts,
      'channelHitlConfirmation': channelHitlConfirmation,
    };
  }

  SecurityConfig copyWith({
    SecurityLevel? level,
    bool? humanInTheLoop,
    bool? promptHardening,
    bool? restrictNetwork,
    bool? promptAnalyzers,
    bool? system1Middleware,
    int? maxToolIterations,
    bool? channelSecurityAlerts,
    bool? channelHitlConfirmation,
  }) {
    return SecurityConfig(
      level: level ?? this.level,
      humanInTheLoop: humanInTheLoop ?? this.humanInTheLoop,
      promptHardening: promptHardening ?? this.promptHardening,
      restrictNetwork: restrictNetwork ?? this.restrictNetwork,
      promptAnalyzers: promptAnalyzers ?? this.promptAnalyzers,
      system1Middleware: system1Middleware ?? this.system1Middleware,
      maxToolIterations: maxToolIterations ?? this.maxToolIterations,
      channelSecurityAlerts:
          channelSecurityAlerts ?? this.channelSecurityAlerts,
      channelHitlConfirmation:
          channelHitlConfirmation ?? this.channelHitlConfirmation,
    );
  }
}

class BillingConfig {
  BillingConfig({
    this.limit = 0.0,
    this.balance = 0.0,
    this.autonomous = false,
  });

  factory BillingConfig.fromJson(Map<String, dynamic> json) {
    return BillingConfig(
      limit: (json['limit'] as num?)?.toDouble() ?? 0.0,
      balance: (json['balance'] as num?)?.toDouble() ?? 0.0,
      autonomous: json['autonomous'] as bool? ?? false,
    );
  }

  final double limit;
  final double balance;
  final bool autonomous;

  Map<String, dynamic> toJson() {
    return {
      'limit': limit,
      'balance': balance,
      'autonomous': autonomous,
    };
  }

  BillingConfig copyWith({
    double? limit,
    double? balance,
    bool? autonomous,
  }) {
    return BillingConfig(
      limit: limit ?? this.limit,
      balance: balance ?? this.balance,
      autonomous: autonomous ?? this.autonomous,
    );
  }
}

class WorkspaceProject {
  const WorkspaceProject({
    required this.id,
    required this.name,
    required this.rootPath,
    required this.lastOpenedAt,
    this.createdAt,
    this.icon,
    this.isDefault = false,
    this.gitBranch,
    this.isGitRepo = false,
    this.exists = true,
  });

  factory WorkspaceProject.fromJson(Map<String, dynamic> json) {
    return WorkspaceProject(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      rootPath: json['rootPath'] as String? ?? '',
      lastOpenedAt: json['lastOpenedAt'] != null
          ? DateTime.tryParse(json['lastOpenedAt'] as String) ?? DateTime.now()
          : DateTime.now(),
      createdAt: json['createdAt'] != null
          ? DateTime.tryParse(json['createdAt'] as String)
          : null,
      icon: json['icon'] as String?,
      isDefault: json['isDefault'] as bool? ?? false,
      gitBranch: json['gitBranch'] as String?,
      isGitRepo: json['isGitRepo'] as bool? ?? false,
      exists: json['exists'] as bool? ?? true,
    );
  }

  final String id;
  final String name;
  final String rootPath;
  final DateTime lastOpenedAt;
  final DateTime? createdAt;
  final String? icon;
  final bool isDefault;
  final String? gitBranch;
  final bool isGitRepo;
  final bool exists;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'rootPath': rootPath,
        'lastOpenedAt': lastOpenedAt.toIso8601String(),
        if (createdAt != null) 'createdAt': createdAt!.toIso8601String(),
        if (icon != null) 'icon': icon,
        'isDefault': isDefault,
        if (gitBranch != null) 'gitBranch': gitBranch,
        'isGitRepo': isGitRepo,
        'exists': exists,
      };
}

class WorkspacesConfig {
  const WorkspacesConfig({
    this.activeWorkspaceId = 'default',
    this.defaultWorkspacePath = '',
    this.projects = const [],
  });

  factory WorkspacesConfig.fromJson(Map<String, dynamic> json) {
    final activeId = json['activeWorkspaceId'] as String?;
    return WorkspacesConfig(
      activeWorkspaceId:
          (activeId == null || activeId.trim().isEmpty) ? 'default' : activeId,
      defaultWorkspacePath: json['defaultWorkspacePath'] as String? ?? '',
      projects: (json['projects'] as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>()
          .map(WorkspaceProject.fromJson)
          .toList(),
    );
  }

  final String activeWorkspaceId;
  final String defaultWorkspacePath;
  final List<WorkspaceProject> projects;

  WorkspaceProject get activeProject {
    final match =
        projects.where((p) => p.id == activeWorkspaceId).firstOrNull;
    if (match != null) return match;
    final def = projects.where((p) => p.id == 'default' || p.isDefault).firstOrNull;
    if (def != null) return def;
    return WorkspaceProject(
      id: 'default',
      name: 'Default Workspace',
      rootPath: defaultWorkspacePath,
      lastOpenedAt: DateTime.fromMillisecondsSinceEpoch(0),
      isDefault: true,
    );
  }
}

class AppConfig {

  AppConfig({
    required this.user,
    required this.identity,
    required this.agent,
    required this.memory,
    required this.tools,
    required this.security,
    required this.billing,
    this.coding = const CodingConfig(),
    this.workspaces = const WorkspacesConfig(),
    this.vault = const {},
    this.channels = const {},
    this.integrations = const {},
    this.customAgents = const [],
    this.history = const [],
    this.detectedLocalProviders = const [],
  });

  factory AppConfig.fromJson(Map<String, dynamic> json) {
    return AppConfig(
      user: UserConfig.fromJson(json['user'] as Map<String, dynamic>? ?? {}),
      identity: IdentityConfig.fromJson(
        json['identity'] as Map<String, dynamic>? ?? {},
      ),
      agent: AgentConfig.fromJson(json['agent'] as Map<String, dynamic>? ?? {}),
      memory: MemoryConfig.fromJson(json['memory'] as Map<String, dynamic>? ?? {}),
      tools: ToolsConfig.fromJson(json['tools'] as Map<String, dynamic>? ?? {}),
      security: SecurityConfig.fromJson(json['security'] as Map<String, dynamic>? ?? {}),
      coding: CodingConfig.fromJson(json['coding'] as Map<String, dynamic>? ?? {}),
      billing: BillingConfig.fromJson(json['billing'] as Map<String, dynamic>? ?? {}),
      workspaces: WorkspacesConfig.fromJson(
        json['workspaces'] as Map<String, dynamic>? ?? {},
      ),
      vault: json['vault'] as Map<String, dynamic>? ?? {},
      channels: json['channels'] as Map<String, dynamic>? ?? {},
      integrations: json['integrations'] as Map<String, dynamic>? ?? {},
      customAgents: (json['customAgents'] as List<dynamic>? ?? [])
          .map((e) => CustomAgentConfig.fromJson(e as Map<String, dynamic>))
          .toList(),
      history: json['history'] as List<dynamic>? ?? [],
      detectedLocalProviders: (json['detectedLocalProviders'] as List<dynamic>? ?? [])
          .map((e) => Map<String, String>.from(e as Map))
          .toList(),
    );
  }

  factory AppConfig.empty() {
    return AppConfig(
      user: UserConfig(name: ''),
      identity: IdentityConfig(name: 'Ghost'),
      agent: AgentConfig(),
      memory: MemoryConfig(),
      tools: ToolsConfig(),
      security: SecurityConfig(),
      billing: BillingConfig(),
      coding: CodingConfig(),
    );
  }
  final UserConfig user;
  final IdentityConfig identity;
  final AgentConfig agent;
  final MemoryConfig memory;
  final ToolsConfig tools;
  final SecurityConfig security;
  final BillingConfig billing;
  final CodingConfig coding;
  final WorkspacesConfig workspaces;
  final Map<String, dynamic> vault;
  final Map<String, dynamic> channels;
  final Map<String, dynamic> integrations;
  final List<CustomAgentConfig> customAgents;
  final List<dynamic> history;
  final List<Map<String, String>> detectedLocalProviders;

  bool get isEmpty => user.name.isEmpty && agent.provider == null;
  bool get isNotEmpty => !isEmpty;

  List<String> get vaultKeys =>
      (vault['keys'] as List<dynamic>?)?.cast<String>() ?? [];

  bool isProviderConfigured(String provider) {
    if (AppConstants.isLocalProvider(provider)) {
      final isAlreadySet = vaultKeys.contains('${provider}_base_url');
      final isDetected =
          detectedLocalProviders.any((dp) => dp['id'] == provider);
      return isAlreadySet || isDetected;
    }
    final keyName = provider == 'google' ? 'google_api_key' : '${provider}_api_key';
    return vaultKeys.contains(keyName);
  }

  /// True when the active agent provider needs an API key at startup and none
  /// is stored in the vault. Local providers (e.g. `openvino`, `ollama`,
  /// `llama_cpp`) do not use API keys and fall back to localhost defaults when
  /// their local server is not currently running.
  bool get isMissingRequiredApiKey {
    final provider = agent.provider ?? 'openai';
    if (AppConstants.isLocalProvider(provider)) {
      return false;
    }
    return !isProviderConfigured(provider);
  }

  List<Map<String, String>> getAvailableProviders(
    List<Map<String, String>> allProviders,
  ) {
    return allProviders.where((p) => isProviderConfigured(p['id']!)).toList();
  }

  AppConfig copyWith({
    UserConfig? user,
    IdentityConfig? identity,
    AgentConfig? agent,
    MemoryConfig? memory,
    ToolsConfig? tools,
    SecurityConfig? security,
    BillingConfig? billing,
    WorkspacesConfig? workspaces,
    Map<String, dynamic>? vault,
    Map<String, dynamic>? channels,
    Map<String, dynamic>? integrations,
    List<CustomAgentConfig>? customAgents,
    List<dynamic>? history,
    List<Map<String, String>>? detectedLocalProviders,
  }) {
    return AppConfig(
      user: user ?? this.user,
      identity: identity ?? this.identity,
      agent: agent ?? this.agent,
      memory: memory ?? this.memory,
      tools: tools ?? this.tools,
      security: security ?? this.security,
      billing: billing ?? this.billing,
      workspaces: workspaces ?? this.workspaces,
      vault: vault ?? this.vault,
      channels: channels ?? this.channels,
      integrations: integrations ?? this.integrations,
      customAgents: customAgents ?? this.customAgents,
      history: history ?? this.history,
      detectedLocalProviders: detectedLocalProviders ?? this.detectedLocalProviders,
    );
  }

  dynamic operator [](String key) {
    switch (key) {
      case 'user': return user;
      case 'identity': return identity;
      case 'agent': return agent;
      case 'vault': return vault;
      case 'channels': return channels;
      case 'integrations': return integrations;
      case 'customAgents': return customAgents;
      case 'history': return history;
      case 'billing': return billing;
      default: return null;
    }
  }
}
