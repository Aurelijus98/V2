import 'package:material_ui/material_ui.dart';

/// The one icon style of the app: Lucide outline icons (ISC licence, via
/// `lucide_icons_flutter`), one stroke weight, two optical sizes and two
/// colours. Use these instead of picking sizes and colours per screen.
abstract final class AppIcon {
  /// Navigation: the bottom nav bar and the sidebar rows.
  static const double nav = 22;

  /// Everything else: the search pill, the round glass buttons, sheets.
  static const double small = 20;

  /// Inactive: white at 70 %.
  static const Color idle = Color(0xB3FFFFFF);

  /// Active / selected: the app accent.
  static const Color active = Color(0xFF19B86B);
}
