import 'dart:async';
import 'dart:convert';
import 'package:uuid/uuid.dart';
import '../agent/manager.dart';
import '../automations/automation_manager.dart';
import '../automations/automation_models.dart';
import '../automations/cron_utils.dart';
import '../config/config.dart';
import 'registry.dart';

/// Tools for managing custom agents and their schedules.
class AgentsTools {
  static void registerAll(
    ToolRegistry registry,
    AgentManager agentManager, {
    AutomationManager? automationManager,
  }) {
    registry.register(
      ManageAgentsTool(
        agentManager,
        automationManager: automationManager,
      ),
    );
  }
}

/// A tool that allows managing custom agents (list, create, delete, trigger).
/// When an [AutomationManager] is attached, any `cronSchedule` passed on agent
/// creation is bridged into a visible scheduled Automation bound to the agent
/// rather than a hidden legacy cron.
class ManageAgentsTool extends Tool {
  ManageAgentsTool(this.agentManager, {this.automationManager});

  final AgentManager agentManager;
  final AutomationManager? automationManager;

  @override
  String get name => 'manage_agents';

  @override
  String get description =>
      'Manage custom agents (list, create, delete, trigger). '
      'If you pass cronSchedule during create, a linked Automation in the Automations workspace is automatically created and bound to this agent. '
      'For standalone recurring schedules without creating a new custom agent, use manage_automations instead. '
      'Cron schedules use standard 5-field Unix format (e.g. "0 8 * * *" for daily at 08:00).';

  @override
  Map<String, dynamic> get inputSchema => {
        'type': 'object',
        'properties': {
          'action': {
            'type': 'string',
            'enum': ['list', 'create', 'delete', 'trigger'],
            'description': 'The action to perform.',
          },
          'id': {
            'type': 'string',
            'description': 'The ID of the agent (required for delete or trigger).',
          },
          'name': {
            'type': 'string',
            'description': 'Human-readable name for the agent (required for create).',
          },
          'systemPrompt': {
            'type': 'string',
            'description': 'The system prompt defining the agent\'s behavior and goal.',
          },
          'cronSchedule': {
            'type': 'string',
            'description':
                'Optional 5-field Unix cron schedule (e.g. "0 8 * * *" for daily at 08:00). Automatically creates a linked Automation bound to this agent when Automations are enabled.',
          },
          'cronMessage': {
            'type': 'string',
            'description':
                'The instructions/message sent to the agent when the schedule triggers.',
          },
          'automationTitle': {
            'type': 'string',
            'description':
                'Optional title for the linked Automation (defaults to the agent name).',
          },
          'skills': {
            'type': 'array',
            'items': {'type': 'string'},
            'description':
                'Optional list of skill slugs to restrict the agent to. If omitted, the agent gets access to all active skills by default (opt-out model).',
          },
          'disabledSkills': {
            'type': 'array',
            'items': {'type': 'string'},
            'description':
                'Optional list of skill slugs to disable for this agent (opt-out).',
          },
          'competencies': {
            'type': 'array',
            'items': {'type': 'string'},
            'description':
                'Optional domain competencies (e.g. ["Coding", "Recherche", "Finanzen"]).',
          },
          'enabled': {
            'type': 'boolean',
            'description': 'Whether the agent (and its schedule) is enabled.',
            'default': true,
          },
          'message': {
            'type': 'string',
            'description': 'The optional message/goal description to trigger the agent with.',
          },
        },
        'required': ['action'],
      };

  @override
  Future<ToolResult> execute(
      Map<String, dynamic> input, ToolContext context) async {
    final action = input['action'] as String;

    switch (action) {
      case 'list':
        return _listAgents();
      case 'create':
        return _createAgent(input);
      case 'delete':
        return _deleteAgent(input);
      case 'trigger':
        return _triggerAgent(input);
      default:
        return ToolResult.error('Unknown action: $action');
    }
  }

  Future<ToolResult> _listAgents() async {
    final agents = agentManager.config.customAgents;
    final List<Map<String, dynamic>> result =
        agents.map((a) => a.toJson()).toList();
    return ToolResult(output: jsonEncode(result));
  }

  Future<ToolResult> _createAgent(Map<String, dynamic> input) async {
    final name = (input['name'] as String?)?.trim();
    if (name == null || name.isEmpty) {
      return const ToolResult.error('Field "name" is required for create.');
    }

    final id = (input['id'] as String?)?.trim().isNotEmpty == true
        ? (input['id'] as String).trim()
        : const Uuid().v4();
    final systemPrompt = (input['systemPrompt'] as String?)?.trim() ?? '';
    final rawCronSchedule = (input['cronSchedule'] as String?)?.trim();
    final hasCronSchedule = rawCronSchedule != null && rawCronSchedule.isNotEmpty;
    final rawCronMessage = (input['cronMessage'] as String?)?.trim();
    final cronMessage = (rawCronMessage != null && rawCronMessage.isNotEmpty)
        ? rawCronMessage
        : 'Run your scheduled task.';

    AutomationSchedule? bridgedSchedule;
    if (hasCronSchedule && automationManager != null) {
      final cronErr = CronUtils.validateCron(rawCronSchedule);
      if (cronErr != null) {
        return ToolResult.error('Invalid cronSchedule "$rawCronSchedule": $cronErr');
      }
      bridgedSchedule = CronUtils.scheduleFromCron(rawCronSchedule);
      final schedErr = CronUtils.validateSchedule(bridgedSchedule);
      if (schedErr != null) {
        return ToolResult.error('Invalid schedule for "$rawCronSchedule": $schedErr');
      }
    }

    final allSlugs = (await agentManager.skillManager.loadSkills())
        .map((s) => s.slug)
        .toList();
    final requestedSkills = (input['skills'] as List<dynamic>?)
        ?.map((e) => e.toString())
        .where((e) => e.isNotEmpty)
        .toList();
    final explicitDisabled = (input['disabledSkills'] as List<dynamic>?)
        ?.map((e) => e.toString())
        .where((e) => e.isNotEmpty)
        .toList();

    final List<String> disabledSkills;
    final List<String> skills;
    if (explicitDisabled != null) {
      disabledSkills = explicitDisabled;
      skills = requestedSkills ??
          allSlugs.where((s) => !disabledSkills.contains(s)).toList();
    } else if (requestedSkills != null && requestedSkills.isNotEmpty) {
      disabledSkills =
          allSlugs.where((s) => !requestedSkills.contains(s)).toList();
      skills = requestedSkills;
    } else {
      disabledSkills = const [];
      skills = allSlugs;
    }

    final enabled = input['enabled'] as bool? ?? true;
    final competencies = (input['competencies'] as List<dynamic>?)
            ?.map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList() ??
        const <String>[];

    // When AutomationManager is present, never store a legacy cronSchedule on
    // CustomAgentConfig — create a visible Automation instead to avoid duplicate crons.
    final legacyCronSchedule =
        (hasCronSchedule && automationManager == null) ? rawCronSchedule : null;

    final newAgent = CustomAgentConfig(
      id: id,
      name: name,
      systemPrompt: systemPrompt,
      cronSchedule: legacyCronSchedule,
      cronMessage: cronMessage,
      skills: skills,
      disabledSkills: disabledSkills,
      competencies: competencies,
      enabled: enabled,
      model: agentManager.config.agent.model,
      provider: agentManager.config.agent.provider,
    );

    final currentAgents = List<CustomAgentConfig>.from(agentManager.config.customAgents);
    currentAgents.add(newAgent);

    try {
      await agentManager.saveCustomAgents(currentAgents);
    } catch (e) {
      return ToolResult.error('Failed to save custom agent: $e');
    }

    if (bridgedSchedule != null && automationManager != null) {
      final automationTitle =
          (input['automationTitle'] as String?)?.trim().isNotEmpty == true
              ? (input['automationTitle'] as String).trim()
              : newAgent.name;
      final automationInstructions =
          (rawCronMessage != null && rawCronMessage.isNotEmpty)
              ? rawCronMessage
              : (systemPrompt.isNotEmpty ? systemPrompt : newAgent.name);
      try {
        final createdAutomation = await automationManager!.createAutomation(
          title: automationTitle,
          instructions: automationInstructions,
          schedule: bridgedSchedule,
          agentId: newAgent.id,
          enabled: enabled,
        );
        final locale = agentManager.config.user.language;
        final humanSchedule = CronUtils.formatHumanReadable(
          createdAutomation.schedule,
          locale: locale,
        );
        return ToolResult(
          output:
              'Successfully created custom agent "${newAgent.name}" (ID: ${newAgent.id}) '
              'and linked Automation "${createdAutomation.title}" (Automation ID: ${createdAutomation.id}, '
              'Schedule: $humanSchedule). Do not create a duplicate automation.',
          metadata: {
            'id': newAgent.id,
            'automationId': createdAutomation.id,
          },
        );
      } catch (e) {
        return ToolResult(
          output:
              'Created custom agent "${newAgent.name}" (ID: ${newAgent.id}), '
              'but failed to create linked Automation: $e. '
              'Use manage_automations(action: "create", agentId: "${newAgent.id}") to attach the schedule.',
          metadata: {'id': newAgent.id},
        );
      }
    }

    return ToolResult(
      output: 'Successfully created custom agent "${newAgent.name}" (ID: ${newAgent.id}). '
          '${legacyCronSchedule != null ? 'Scheduled with: $legacyCronSchedule' : 'No schedule set.'}',
      metadata: {'id': newAgent.id},
    );
  }

  Future<ToolResult> _deleteAgent(Map<String, dynamic> input) async {
    final id = input['id'] as String?;
    if (id == null || id.isEmpty) {
      return const ToolResult.error('Field "id" is required for delete.');
    }

    final currentAgents = List<CustomAgentConfig>.from(agentManager.config.customAgents);
    final initialCount = currentAgents.length;
    currentAgents.removeWhere((a) => a.id == id);

    if (currentAgents.length == initialCount) {
      return ToolResult.error('Agent with ID "$id" not found.');
    }

    try {
      await agentManager.saveCustomAgents(currentAgents);
      final reassignedCount = automationManager != null
          ? await automationManager!.reassignDeletedAgentToAuto(id)
          : 0;
      final suffix = reassignedCount > 0
          ? ' Reassigned $reassignedCount bound automation(s) to Auto (Ontology).'
          : '';
      return ToolResult(
        output: 'Successfully deleted custom agent with ID "$id".$suffix',
      );
    } catch (e) {
      return ToolResult.error('Failed to delete custom agent: $e');
    }
  }

  Future<ToolResult> _triggerAgent(Map<String, dynamic> input) async {
    final id = input['id'] as String?;
    if (id == null || id.isEmpty) {
      return const ToolResult.error('Field "id" is required for trigger.');
    }
    final message = input['message'] as String?;

    try {
      // Fire and forget runAgent
      unawaited(agentManager.runAgent(id, customMessage: message));
      return ToolResult(
        output: 'Successfully triggered custom agent with ID "$id" in the background.',
        metadata: {'id': id},
      );
    } catch (e) {
      return ToolResult.error('Failed to trigger custom agent: $e');
    }
  }
}
