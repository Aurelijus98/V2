import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

/// Whether the wide layout's sidebar is pinned open (then the map area
/// shrinks next to it) or folded to a rail that slides out on hover. Kept
/// on the device (localStorage on the web).
abstract final class SidebarPin {
  static const String _key = 'sidebar_pinned';

  static final ValueNotifier<bool> pinned = ValueNotifier<bool>(false);

  /// The width the map area gives up on the left.
  static double get reserved =>
      pinned.value ? AppLayout.sidebar : AppLayout.rail;

  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      pinned.value = prefs.getBool(_key) ?? false;
    } catch (_) {
      // Unpinned.
    }
  }

  static Future<void> set(bool value) async {
    pinned.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_key, value);
    } catch (_) {
      // Stays for this session.
    }
  }

  static void resetForTest() => pinned.value = false;
}

/// How many phone drawers are open. Things that float above every route (the
/// analytics consent card) step aside while one is.
abstract final class DrawerOpen {
  static final ValueNotifier<int> count = ValueNotifier<int>(0);
  static bool get any => count.value > 0;
}
