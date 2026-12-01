// Ghost — Localized labels for model capability provenance.
//
// Shared by the model badge and the session model dialog so a source is named
// identically everywhere.

import 'package:easy_localization/easy_localization.dart';

import '../../engine/models/model_capabilities.dart';

/// Localized name of the source that produced [info].
String capabilitySourceLabel(ModelCapabilityInfo info) {
  switch (info.source) {
    case CapabilitySource.metadata:
      return 'chat.capabilities.source_metadata'.tr();
    case CapabilitySource.curated:
      return 'chat.capabilities.source_curated'.tr();
    case CapabilitySource.override:
      return 'chat.capabilities.source_override'.tr();
    case CapabilitySource.autoLearned:
      return 'chat.capabilities.source_auto_learned'.tr();
    case CapabilitySource.unknown:
      return 'chat.capabilities.source_unknown'.tr();
  }
}
