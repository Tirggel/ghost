// Ghost — Library barrel export.
//
// 👻 Ghost — Personal AI Assistant
// A complete Dart clone of OpenClaw.

// Config
export 'engine/config/config.dart';
export 'engine/config/io.dart';
export 'engine/config/schema.dart';
export 'engine/config/secure_storage.dart';

// Workspace
export 'engine/workspace/workspace_manager.dart';

// Infra
export 'engine/infra/crypto.dart';
export 'engine/infra/env.dart';
export 'engine/infra/errors.dart';
export 'engine/infra/logger.dart';

// Gateway
export 'engine/gateway/auth.dart';
export 'engine/gateway/protocol.dart';
export 'engine/gateway/router.dart';
export 'engine/gateway/server.dart';

// Channels
export 'engine/channels/channel.dart';
export 'engine/channels/envelope.dart';
export 'engine/channels/manager.dart';
export 'engine/channels/security_channel_bridge.dart';
export 'engine/channels/telegram.dart';

// Models
export 'engine/models/message.dart';
export 'engine/models/model_capabilities.dart';
export 'engine/models/provider.dart';
export 'engine/models/thinking_effort.dart';

// Agent
export 'engine/agent/agent.dart';
export 'engine/agent/active_run_tracker.dart';
export 'engine/agent/multi_agent_orchestrator.dart';
export 'engine/agent/session_title_generator.dart';
export 'engine/agent/slash_commands.dart';
export 'engine/agent/ui_navigation.dart';
export 'engine/agent/manager.dart'; // Wait, double engine? No, agent/manager.dart.
export 'engine/agent/builtin_skills_loader.dart';
export 'engine/customizations/hook_runner.dart';
export 'engine/customizations/plugin_manager.dart';
export 'engine/customizations/rules_loader.dart';
export 'engine/agent/memory_system.dart';
export 'engine/agent/ontology/agent_domain_taxonomy.dart';
export 'engine/agent/ontology/ontology_models.dart';
export 'engine/agent/ontology/ontology_store_service.dart';
export 'engine/agent/ontology/ontology_extractor.dart';
export 'engine/agent/ontology/ontology_dataset_exporter.dart';
export 'engine/agent/providers/anthropic.dart';
export 'engine/agent/providers/gemini.dart';
export 'engine/agent/providers/model_availability_tracker.dart';
export 'engine/agent/providers/model_capability_resolver.dart';
export 'engine/agent/providers/model_catalog_filter.dart';
export 'engine/agent/providers/ollama.dart';
export 'engine/agent/providers/openai.dart';
export 'engine/agent/providers/openvino.dart';
export 'engine/agent/providers/factory.dart';

// Sessions
export 'engine/sessions/manager.dart';
export 'engine/sessions/session.dart';
export 'engine/sessions/store.dart';

// Tools
export 'engine/tools/registry.dart';
export 'engine/tools/fs.dart';
export 'engine/tools/exec.dart';
export 'engine/tools/search.dart';
export 'engine/tools/sessions.dart';
export 'engine/tools/github.dart';
export 'engine/tools/google_workspace.dart';
export 'engine/tools/microsoft_graph.dart';
export 'engine/tools/browser.dart';
export 'engine/tools/memory.dart';
export 'engine/tools/ontology.dart';
export 'engine/tools/skills.dart';
export 'engine/tools/swarm.dart';
export 'engine/tools/generative_ui.dart';
export 'engine/generative_ui/generative_ui.dart';
export 'engine/tools/coding.dart';
export 'engine/tools/agents.dart';
export 'engine/tools/automations.dart';
export 'engine/tools/vault.dart';
export 'engine/tools/kanban.dart';
export 'engine/tools/billing.dart';
export 'engine/tools/blockchain.dart';
export 'engine/tools/binance.dart';

// Tasks (Kanban)
export 'engine/tasks/task.dart';
export 'engine/tasks/task_store.dart';
export 'engine/tasks/task_manager.dart';
export 'engine/tasks/task_orchestrator.dart';

// Automations
export 'engine/automations/automation_models.dart';
export 'engine/automations/cron_utils.dart';
export 'engine/automations/automation_store.dart';
export 'engine/automations/automation_manager.dart';

// Swarm
export 'engine/swarm/swarm_models.dart';
export 'engine/swarm/swarm_store.dart';
export 'engine/swarm/swarm_manager.dart';

// Routers
export 'engine/gateway/agent_router.dart';
export 'engine/gateway/automation_router.dart';
export 'engine/gateway/config_router.dart';
export 'engine/gateway/kanban_router.dart';
export 'engine/gateway/swarm_router.dart';
export 'engine/gateway/email_router.dart';
export 'engine/gateway/workspace_router.dart';
export 'engine/gateway/coding_router.dart';
export 'engine/gateway/plugin_router.dart';

// Email Integration
export 'engine/email/email_models.dart';
export 'engine/email/email_manager.dart';
export 'engine/email/email_poller.dart';

// Agent Client Protocol (ACP)
export 'engine/acp/protocol.dart';
export 'engine/acp/acp_cli_support.dart';
export 'engine/acp/acp_server.dart';
export 'engine/acp/acp_stdio_transport.dart';
export 'engine/acp/acp_ws_transport.dart';
export 'engine/acp/acp_context_provider.dart';

// Antigravity Services
export 'services/antigravity/kanban_bridge.dart';
export 'services/antigravity/antigravity_tools.dart';
