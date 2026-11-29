// Ghost — Agent Tool for Managing Scheduled Automations (Pure Dart).

import 'dart:convert';

import '../automations/automation_manager.dart';
import '../automations/automation_models.dart';
import '../automations/cron_utils.dart';
import 'registry.dart';

/// Registers Automation management tools into [ToolRegistry].
class AutomationTools {
  static void registerAll(
    ToolRegistry registry,
    AutomationManager automationManager,
  ) {
    registry.register(ManageAutomationsTool(automationManager));
  }
}

/// Tool that allows agents to list, create, update, toggle, delete, and
/// trigger scheduled Automations in the Ghost Automations workspace.
class ManageAutomationsTool extends Tool {
  ManageAutomationsTool(this.automationManager);

  final AutomationManager automationManager;

  @override
  String get name => 'manage_automations';

  @override
  String get description =>
      'Manage scheduled recurring Automations in the Ghost Automations workspace. '
      'Use this tool to list, create, update, toggle (pause/resume), delete, or run_now scheduled tasks. '
      'Always prefer this tool for any recurring or time-based task (e.g. daily at 08:00, weekdays, every N minutes/hours). '
      'Pass agentId="auto" for Ontology routing, "default-agent" for the main agent, or a custom agent ID to bind the Automation directly to that agent.';

  @override
  Map<String, dynamic> get inputSchema => {
        'type': 'object',
        'properties': {
          'action': {
            'type': 'string',
            'enum': ['list', 'create', 'update', 'toggle', 'delete', 'run_now'],
            'description': 'The action to perform.',
          },
          'id': {
            'type': 'string',
            'description':
                'Automation ID (required for update, toggle, delete, run_now).',
          },
          'title': {
            'type': 'string',
            'description': 'Short 2-6 word title (required for create).',
          },
          'instructions': {
            'type': 'string',
            'description':
                'Detailed step-by-step instructions executed by the agent on each run.',
          },
          'agentId': {
            'type': 'string',
            'description':
                'Target agent ID: "auto" (Ontology routing, default), "default-agent", or a custom agent ID.',
          },
          'scheduleMode': {
            'type': 'string',
            'enum': [
              'daily',
              'weekdays',
              'weekly',
              'hourly',
              'interval',
              'custom',
            ],
            'description': 'Structured schedule mode.',
          },
          'times': {
            'type': 'array',
            'items': {'type': 'string'},
            'description':
                '24h execution times in "HH:mm" format (e.g. ["08:00"] or ["08:15", "17:15"]) for daily, weekdays, weekly, or hourly (:mm).',
          },
          'daysOfWeek': {
            'type': 'array',
            'items': {'type': 'integer'},
            'description':
                'ISO weekday numbers (1=Monday .. 7=Sunday) for weekly schedules.',
          },
          'intervalValue': {
            'type': 'integer',
            'description':
                'Numeric interval for hourly (1..24) or interval (1..59 minutes / 1..24 hours).',
          },
          'intervalUnit': {
            'type': 'string',
            'enum': ['minutes', 'hours'],
            'description': 'Unit for interval mode ("minutes" or "hours").',
          },
          'customCron': {
            'type': 'string',
            'description':
                '5-field Unix cron expression when scheduleMode is "custom".',
          },
          'cronSchedule': {
            'type': 'string',
            'description':
                'Optional 5-field Unix cron shorthand (e.g. "0 8 * * *"); automatically normalized into a structured schedule.',
          },
          'enabled': {
            'type': 'boolean',
            'description':
                'Whether the automation is active (default true on create; required for toggle).',
          },
          'providerOverride': {
            'type': 'string',
            'description': 'Optional provider ID override for this automation.',
          },
          'modelOverride': {
            'type': 'string',
            'description': 'Optional model ID override for this automation.',
          },
          'locale': {
            'type': 'string',
            'description':
                'Optional locale code ("de" or "en") for human-readable schedule output.',
          },
        },
        'required': ['action'],
      };

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> input,
    ToolContext context,
  ) async {
    final action = (input['action'] as String? ?? '').trim();
    final locale = (input['locale'] as String?)?.trim().isNotEmpty == true
        ? (input['locale'] as String).trim()
        : automationManager.agentManager.config.user.language;

    switch (action) {
      case 'list':
        return _listAutomations(locale);
      case 'create':
        return _createAutomation(input, locale);
      case 'update':
        return _updateAutomation(input, locale);
      case 'toggle':
        return _toggleAutomation(input, locale);
      case 'delete':
        return _deleteAutomation(input);
      case 'run_now':
        return _runNow(input);
      default:
        return ToolResult.error('Unknown action: $action');
    }
  }

  ToolResult _listAutomations(String locale) {
    final items = automationManager.automations
        .map((a) => _serializeSummary(a, locale: locale))
        .toList();
    return ToolResult(output: jsonEncode(items));
  }

  Future<ToolResult> _createAutomation(
    Map<String, dynamic> input,
    String locale,
  ) async {
    final title = (input['title'] as String?)?.trim() ?? '';
    if (title.isEmpty) {
      return const ToolResult.error('Field "title" is required for create.');
    }

    final instructions = (input['instructions'] as String?)?.trim() ?? '';
    final scheduleResult = _parseScheduleInput(
      input,
      fallback: const AutomationSchedule(),
    );
    if (scheduleResult.error != null) {
      return ToolResult.error(scheduleResult.error!);
    }
    final schedule = scheduleResult.schedule!;

    final agentId = _resolveAgentId(input['agentId'] as String?);
    final enabled = input['enabled'] as bool? ?? true;
    final providerOverride = (input['providerOverride'] as String?)?.trim();
    final modelOverride = (input['modelOverride'] as String?)?.trim();

    try {
      final created = await automationManager.createAutomation(
        title: title,
        instructions: instructions.isNotEmpty ? instructions : title,
        schedule: schedule,
        agentId: agentId,
        providerOverride: providerOverride,
        modelOverride: modelOverride,
        enabled: enabled,
      );
      final summary = _serializeSummary(created, locale: locale);
      return ToolResult(
        output: jsonEncode({
          'status': 'created',
          'automation': summary,
        }),
        metadata: {'id': created.id},
      );
    } catch (e) {
      return ToolResult.error('Failed to create automation: $e');
    }
  }

  Future<ToolResult> _updateAutomation(
    Map<String, dynamic> input,
    String locale,
  ) async {
    final id = (input['id'] as String?)?.trim() ?? '';
    if (id.isEmpty) {
      return const ToolResult.error('Field "id" is required for update.');
    }
    if (automationManager.getAutomation(id) == null) {
      return ToolResult.error('Automation with ID "$id" not found.');
    }

    final hasScheduleFields = input.containsKey('schedule') ||
        input.containsKey('scheduleMode') ||
        input.containsKey('times') ||
        input.containsKey('daysOfWeek') ||
        input.containsKey('intervalValue') ||
        input.containsKey('intervalUnit') ||
        input.containsKey('customCron') ||
        input.containsKey('cronSchedule');

    AutomationSchedule? nextSchedule;
    if (hasScheduleFields) {
      final existing = automationManager.getAutomation(id)!;
      final scheduleResult = _parseScheduleInput(
        input,
        fallback: existing.schedule,
      );
      if (scheduleResult.error != null) {
        return ToolResult.error(scheduleResult.error!);
      }
      nextSchedule = scheduleResult.schedule;
    }

    try {
      final updated = await automationManager.updateAutomation(
        id,
        title: (input['title'] as String?)?.trim(),
        instructions: (input['instructions'] as String?)?.trim(),
        schedule: nextSchedule,
        enabled: input['enabled'] as bool?,
        agentId: input.containsKey('agentId')
            ? _resolveAgentId(input['agentId'] as String?)
            : null,
        providerOverride: (input['providerOverride'] as String?)?.trim(),
        modelOverride: (input['modelOverride'] as String?)?.trim(),
      );
      return ToolResult(
        output: jsonEncode({
          'status': 'updated',
          'automation': _serializeSummary(updated, locale: locale),
        }),
        metadata: {'id': updated.id},
      );
    } catch (e) {
      return ToolResult.error('Failed to update automation: $e');
    }
  }

  Future<ToolResult> _toggleAutomation(
    Map<String, dynamic> input,
    String locale,
  ) async {
    final id = (input['id'] as String?)?.trim() ?? '';
    if (id.isEmpty) {
      return const ToolResult.error('Field "id" is required for toggle.');
    }
    final enabled = input['enabled'] as bool?;
    if (enabled == null) {
      return const ToolResult.error('Field "enabled" is required for toggle.');
    }
    try {
      final updated = await automationManager.toggleAutomation(id, enabled);
      return ToolResult(
        output: jsonEncode({
          'status': enabled ? 'enabled' : 'paused',
          'automation': _serializeSummary(updated, locale: locale),
        }),
        metadata: {'id': updated.id},
      );
    } catch (e) {
      return ToolResult.error('Failed to toggle automation: $e');
    }
  }

  Future<ToolResult> _deleteAutomation(Map<String, dynamic> input) async {
    final id = (input['id'] as String?)?.trim() ?? '';
    if (id.isEmpty) {
      return const ToolResult.error('Field "id" is required for delete.');
    }
    if (automationManager.getAutomation(id) == null) {
      return ToolResult.error('Automation with ID "$id" not found.');
    }
    await automationManager.deleteAutomation(id);
    return ToolResult(
      output: jsonEncode({'status': 'deleted', 'id': id}),
      metadata: {'id': id},
    );
  }

  Future<ToolResult> _runNow(Map<String, dynamic> input) async {
    final id = (input['id'] as String?)?.trim() ?? '';
    if (id.isEmpty) {
      return const ToolResult.error('Field "id" is required for run_now.');
    }
    try {
      final run = await automationManager.triggerRunNow(id);
      return ToolResult(
        output: jsonEncode({
          'status': 'started',
          'runId': run.id,
          'sessionId': run.sessionId,
          'resolvedAgentId': run.resolvedAgentId,
          'resolvedAgentName': run.resolvedAgentName,
        }),
        metadata: {'id': id, 'runId': run.id, 'sessionId': run.sessionId},
      );
    } catch (e) {
      return ToolResult.error('Failed to start automation: $e');
    }
  }

  String _resolveAgentId(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty || trimmed == Automation.autoAgentId) {
      return Automation.autoAgentId;
    }
    if (trimmed == 'default-agent') return 'default-agent';
    final customAgents = automationManager.agentManager.config.customAgents;
    for (final ca in customAgents) {
      if (ca.id == trimmed) return ca.id;
    }
    for (final ca in customAgents) {
      if (ca.name.toLowerCase() == trimmed.toLowerCase()) return ca.id;
    }
    return Automation.autoAgentId;
  }

  ({AutomationSchedule? schedule, String? error}) _parseScheduleInput(
    Map<String, dynamic> input, {
    required AutomationSchedule fallback,
  }) {
    final rawScheduleMap = input['schedule'];
    if (rawScheduleMap is Map) {
      final parsed = AutomationSchedule.fromJson(
        Map<String, dynamic>.from(rawScheduleMap),
      );
      final normalized = _normalizeParsedSchedule(parsed);
      final err = CronUtils.validateSchedule(normalized);
      return err != null
          ? (schedule: null, error: err)
          : (schedule: normalized, error: null);
    }

    final rawMode = (input['scheduleMode'] as String?)?.trim();
    final rawCron = (input['cronSchedule'] as String?)?.trim();
    final rawCustomCron = (input['customCron'] as String?)?.trim();

    if (rawMode == null || rawMode.isEmpty) {
      if (rawCron != null && rawCron.isNotEmpty) {
        final cronErr = CronUtils.validateCron(rawCron);
        if (cronErr != null) {
          return (schedule: null, error: cronErr);
        }
        final structured = CronUtils.scheduleFromCron(rawCron);
        final err = CronUtils.validateSchedule(structured);
        return err != null
            ? (schedule: null, error: err)
            : (schedule: structured, error: null);
      }

      if (input.containsKey('times') ||
          input.containsKey('daysOfWeek') ||
          input.containsKey('intervalValue') ||
          input.containsKey('intervalUnit') ||
          (rawCustomCron != null && rawCustomCron.isNotEmpty)) {
        final inferredMode = (rawCustomCron != null && rawCustomCron.isNotEmpty)
            ? AutomationScheduleMode.custom
            : (input.containsKey('intervalValue') ||
                    input.containsKey('intervalUnit')
                ? AutomationScheduleMode.interval
                : (input.containsKey('daysOfWeek')
                    ? AutomationScheduleMode.weekly
                    : fallback.mode));
        return _buildFromFields(
          mode: inferredMode,
          input: input,
          fallback: fallback,
        );
      }

      return (schedule: fallback, error: null);
    }

    final mode = AutomationScheduleMode.values
        .where((m) => m.name == rawMode.toLowerCase())
        .firstOrNull;
    if (mode == null) {
      return (
        schedule: null,
        error: 'Invalid scheduleMode "$rawMode". Expected one of: '
            'daily, weekdays, weekly, hourly, interval, custom.',
      );
    }

    return _buildFromFields(mode: mode, input: input, fallback: fallback);
  }

  ({AutomationSchedule? schedule, String? error}) _buildFromFields({
    required AutomationScheduleMode mode,
    required Map<String, dynamic> input,
    required AutomationSchedule fallback,
  }) {
    final rawTimes = (input['times'] as List<dynamic>?)
        ?.map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .map((t) {
          final parsed = AutomationSchedule.parseTime(t);
          return parsed != null
              ? AutomationSchedule.normalizeTime(parsed.hour, parsed.minute)
              : t;
        })
        .toList();

    final rawDays = (input['daysOfWeek'] as List<dynamic>?)
        ?.whereType<num>()
        .map((n) => n.toInt())
        .where((d) => d >= 1 && d <= 7)
        .toSet()
        .toList()
      ?..sort();

    final rawUnit = (input['intervalUnit'] as String?)?.trim().toLowerCase();
    final intervalUnit = rawUnit == 'hours' || rawUnit == 'hour'
        ? AutomationIntervalUnit.hours
        : (rawUnit == 'minutes' || rawUnit == 'minute'
            ? AutomationIntervalUnit.minutes
            : fallback.intervalUnit);

    final intervalValue =
        (input['intervalValue'] as num?)?.toInt() ?? fallback.intervalValue;
    final customCron = (input['customCron'] as String?)?.trim() ??
        (input['cronSchedule'] as String?)?.trim();

    if (mode == AutomationScheduleMode.custom) {
      final expr = customCron ?? fallback.customCron ?? '';
      final cronErr = CronUtils.validateCron(expr);
      if (cronErr != null) {
        return (schedule: null, error: cronErr);
      }
      final structured = CronUtils.scheduleFromCron(expr);
      final err = CronUtils.validateSchedule(structured);
      return err != null
          ? (schedule: null, error: err)
          : (schedule: structured, error: null);
    }

    final candidate = AutomationSchedule(
      mode: mode,
      times: (rawTimes != null && rawTimes.isNotEmpty)
          ? rawTimes
          : fallback.times,
      daysOfWeek: (rawDays != null && rawDays.isNotEmpty)
          ? rawDays
          : (mode == AutomationScheduleMode.weekdays
              ? const [1, 2, 3, 4, 5]
              : fallback.daysOfWeek),
      intervalValue: intervalValue,
      intervalUnit: intervalUnit,
    );
    final normalized = _normalizeParsedSchedule(candidate);
    final err = CronUtils.validateSchedule(normalized);
    return err != null
        ? (schedule: null, error: err)
        : (schedule: normalized, error: null);
  }

  AutomationSchedule _normalizeParsedSchedule(AutomationSchedule schedule) {
    if (schedule.mode == AutomationScheduleMode.custom &&
        schedule.customCron != null &&
        CronUtils.validateCron(schedule.customCron!) == null) {
      final structured = CronUtils.scheduleFromCron(schedule.customCron!);
      if (structured.mode != AutomationScheduleMode.custom) {
        return structured;
      }
    }
    return schedule;
  }

  Map<String, dynamic> _serializeSummary(
    Automation a, {
    required String locale,
  }) {
    final nextRun = a.enabled ? CronUtils.computeNextRun(a.schedule) : null;
    return {
      'id': a.id,
      'title': a.title,
      'enabled': a.enabled,
      'agentId': a.agentId,
      if (a.agentName != null) 'agentName': a.agentName,
      'schedule': a.schedule.toJson(),
      'humanSchedule': CronUtils.formatHumanReadable(a.schedule, locale: locale),
      'cronExpressions': a.schedule.toCronExpressions(),
      if (nextRun != null) 'nextRunAt': nextRun.toIso8601String(),
      'isRunning': automationManager.isRunning(a.id),
    };
  }
}
