// Ghost — Pure-Dart allowlisted internal chat navigation URIs (`ghost://open/...`).

/// Valid internal panel targets that chat Markdown links may open.
enum GhostUiTarget {
  swarmBoard('swarm-board'),
  kanban('kanban'),
  automations('automations'),
  email('email'),
  agents('agents'),
  subagents('subagents'),
  settings('settings'),
  settingsSkills('settings/skills'),
  settingsPlugins('settings/plugins'),
  settingsDesign('settings/design'),
  settingsMemory('settings/memory'),
  settingsCoding('settings/coding');

  const GhostUiTarget(this.routePath);
  final String routePath;
}

class GhostUiNavigation {
  GhostUiNavigation._();

  /// Parses [href] if it is an allowlisted `ghost://open/<target>` link.
  /// Returns `null` for external URLs or unknown internal routes.
  static GhostUiTarget? parse(String? href) {
    if (href == null || href.trim().isEmpty) return null;
    final uri = Uri.tryParse(href.trim());
    if (uri == null || uri.scheme.toLowerCase() != 'ghost') return null;
    if (uri.host.toLowerCase() != 'open') return null;

    var path = uri.path;
    if (path.startsWith('/')) path = path.substring(1);
    if (path.endsWith('/')) path = path.substring(0, path.length - 1);
    final normalized = path.toLowerCase();

    for (final target in GhostUiTarget.values) {
      if (target.routePath == normalized) return target;
    }
    return null;
  }
}
