import 'package:material_ui/material_ui.dart';

/// The two layouts of the app, like a modern chat app: from [wideFrom]
/// logical pixels a left sidebar and right side panels (PC, tablet
/// landscape); below it a bottom search pill, a bottom nav bar and bottom
/// sheets (phones).
abstract final class AppLayout {
  static const double wideFrom = 900;

  /// Sidebar width, open and folded to an icon rail.
  static const double sidebar = 280;
  static const double rail = 64;

  /// Width of a right side panel (place and pin details, lists).
  static const double sidePanel = 360;

  /// Height of the phone bottom nav bar (without the safe area).
  static const double navBar = 62;

  /// Height of the phone search pill.
  static const double searchPill = 50;

  static bool isWide(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= wideFrom;
}
