import 'package:material_ui/material_ui.dart';

import '../../../../../core/constants.dart';

/// Visual styling descriptor for an ontology node entity type in "The Monolith" theme.
class OntologyGraphNodeStyle {
  const OntologyGraphNodeStyle({
    required this.entityType,
    required this.accentColor,
    required this.icon,
  });

  final String entityType;
  final Color accentColor;
  final IconData icon;

  /// Canonical legend entries displayed in the graph canvas footer/legend.
  static const List<OntologyGraphNodeStyle> legendTypes = [
    OntologyGraphNodeStyle(
      entityType: 'Person',
      accentColor: AppColors.primary,
      icon: Icons.person_outline,
    ),
    OntologyGraphNodeStyle(
      entityType: 'Place',
      accentColor: Color(0xFF60A5FA),
      icon: Icons.place_outlined,
    ),
    OntologyGraphNodeStyle(
      entityType: 'Contact',
      accentColor: Color(0xFF2DD4BF),
      icon: Icons.alternate_email,
    ),
    OntologyGraphNodeStyle(
      entityType: 'Date',
      accentColor: Color(0xFFFBBF24),
      icon: Icons.calendar_today_outlined,
    ),
    OntologyGraphNodeStyle(
      entityType: 'Agent',
      accentColor: Color(0xFFF97316),
      icon: Icons.smart_toy_outlined,
    ),
    OntologyGraphNodeStyle(
      entityType: 'Skill',
      accentColor: Color(0xFF4ADE80),
      icon: Icons.extension_outlined,
    ),
    OntologyGraphNodeStyle(
      entityType: 'Domain',
      accentColor: Color(0xFFC084FC),
      icon: Icons.category_outlined,
    ),
  ];

  static OntologyGraphNodeStyle of(String entityType) {
    switch (entityType.trim().toLowerCase()) {
      case 'person':
        return legendTypes[0];
      case 'place':
        return legendTypes[1];
      case 'contact':
        return legendTypes[2];
      case 'date':
        return legendTypes[3];
      case 'agent':
        return legendTypes[4];
      case 'skill':
        return legendTypes[5];
      case 'domain':
        return legendTypes[6];
      case 'securitypolicy':
        return const OntologyGraphNodeStyle(
          entityType: 'SecurityPolicy',
          accentColor: Color(0xFFEF4444),
          icon: Icons.shield_outlined,
        );
      case 'project':
        return const OntologyGraphNodeStyle(
          entityType: 'Project',
          accentColor: Color(0xFF94A3B8),
          icon: Icons.work_outline,
        );
      case 'organization':
        return const OntologyGraphNodeStyle(
          entityType: 'Organization',
          accentColor: Color(0xFF94A3B8),
          icon: Icons.business_outlined,
        );
      case 'role':
        return const OntologyGraphNodeStyle(
          entityType: 'Role',
          accentColor: Color(0xFF94A3B8),
          icon: Icons.badge_outlined,
        );
      case 'technology':
        return const OntologyGraphNodeStyle(
          entityType: 'Technology',
          accentColor: Color(0xFF94A3B8),
          icon: Icons.memory_outlined,
        );
      case 'language':
        return const OntologyGraphNodeStyle(
          entityType: 'Language',
          accentColor: Color(0xFF94A3B8),
          icon: Icons.translate,
        );
      default:
        return OntologyGraphNodeStyle(
          entityType: entityType.trim().isEmpty ? 'Entity' : entityType.trim(),
          accentColor: AppColors.textDim,
          icon: Icons.circle_outlined,
        );
    }
  }
}
