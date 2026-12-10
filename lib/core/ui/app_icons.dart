import 'package:material_ui/material_ui.dart';

/// The one icon style of the app: Lucide outline icons (ISC licence, via
/// `lucide_icons_flutter`), one stroke weight, two optical sizes and two
/// colours. Use these instead of picking sizes and colours per screen.
abstract final class AppIcon {
  /// Navigation: the sidebar and drawer rows.
  static const double nav = 19;

  /// Everything else: the search pill, the round glass buttons, sheets.
  static const double small = 18;

  /// Inactive: crisp solid neutral grey (avoids muddy alpha blending on dark).
  static const Color idle = Color(0xFF9C9C9A);

  /// Active / selected: crisp VeroMaps emerald accent.
  static const Color active = Color(0xFF1FC774);
}
