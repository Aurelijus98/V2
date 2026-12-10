import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/glass_controls.dart';
import '../../core/ui/layout.dart';
import '../auth/state/auth_controller.dart';
import '../auth/ui/account_button.dart';
import '../map/gps/my_location_button.dart';
import '../map/widgets/attribution_button.dart';
import '../places/place_menus.dart';
import '../search/search_bar.dart';
import '../timeline/timeline_controller.dart';
import 'aurora_strings.dart';

/// The app's sections, in the sidebar (wide) and the bottom nav bar (phone).
enum AppSection { map, places, spots, saved, news, account }

/// The one accent of the app chrome.
const Color _accent = Color(0xFF19B86B);
const Color _ink = Color(0xFFF5F7FA);
const Color _inkSoft = Color(0xB8D5DCE6);

/// Glass of the sidebar and the nav bar: the search bar's dark gradient.
const LinearGradient _chromeGlass = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [Color(0xF2121822), Color(0xF70A0D14)],
);

/// Opens a section. Map closes what is open over it; the others open their
/// sheet (phone) or side panel (wide). Completes when that closes.
Future<void> openSection(
  BuildContext context,
  WidgetRef ref,
  AppSection section,
) async {
  FocusManager.instance.primaryFocus?.unfocus();
  switch (section) {
    case AppSection.map:
      MapTool.close();
    case AppSection.places:
      await showMyPins(context, ref);
    case AppSection.spots:
      await showMySpots(context);
    case AppSection.saved:
      await showSaved(context);
    case AppSection.news:
      await showNotifications(context);
    case AppSection.account:
      await AccountButton.open(context, ref);
  }
}

// ------------------------------------------------------------ map controls

/// The small vertical glass stack at the bottom right of the map:
/// `+` (add to the map), the globe toggle and My Location; on wide screens
/// also the `+ / −` zoom pill.
class MapControls extends ConsumerWidget {
  const MapControls({super.key, this.zoomPill = false});

  final bool zoomPill;

  static const double _holdRate = 1.7;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final timeline = ref.read(timelineControllerProvider.notifier);
    return Column(
      key: const Key('map-controls'),
      mainAxisSize: MainAxisSize.min,
      children: [
        // `+`: add a pin, park the car, get coordinates (and soon spots).
        GlassCircleButton(
          icon: Icons.add_rounded,
          tooltip: 'Add',
          size: 42,
          onTap: () => showAddMenu(context, ref),
        ),
        const SizedBox(height: 10),
        GlassCircleButton(
          icon: Icons.public_rounded,
          tooltip: AuroraStrings.backToGlobe,
          size: 42,
          onTap: timeline.returnToGlobe,
        ),
        const SizedBox(height: 10),
        const MyLocationButton(),
        if (zoomPill) ...[
          const SizedBox(height: 10),
          GlassZoomPill(
            zoomInLabel: AuroraStrings.zoomIn,
            zoomOutLabel: AuroraStrings.zoomOut,
            onStep: (sign) => timeline.zoomBy(sign.toDouble()),
            onHold: (sign) => timeline.zoomVelocity(sign * _holdRate),
          ),
        ],
      ],
    );
  }
}

// --------------------------------------------------------------- sidebar

/// Wide screens: the left sidebar like a chat app's. Logo and name, the
/// search, the sections, and at the bottom the account and About. Folds to
/// an icon rail.
class AppSidebar extends ConsumerStatefulWidget {
  const AppSidebar({super.key, required this.open, required this.onToggle});

  final bool open;
  final VoidCallback onToggle;

  @override
  ConsumerState<AppSidebar> createState() => _AppSidebarState();
}

class _AppSidebarState extends ConsumerState<AppSidebar> {
  AppSection _current = AppSection.map;
  bool _focusSearch = false;

  Future<void> _open(AppSection section) async {
    setState(() => _current = section);
    await openSection(context, ref, section);
    if (mounted) setState(() => _current = AppSection.map);
  }

  @override
  void didUpdateWidget(AppSidebar old) {
    super.didUpdateWidget(old);
    if (!widget.open) _focusSearch = false;
  }

  @override
  Widget build(BuildContext context) {
    final open = widget.open;
    final auth = ref.watch(authControllerProvider);
    final signedIn = auth is AuthAuthenticated;
    final system = MediaQuery.paddingOf(context);

    Widget item(AppSection section, IconData icon, String label) => _SideItem(
      key: Key('nav-${section.name}'),
      icon: icon,
      label: label,
      open: open,
      selected: _current == section,
      onTap: () => _open(section),
    );

    return AnimatedContainer(
      key: const Key('app-sidebar'),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      width: open ? AppLayout.sidebar : AppLayout.rail,
      decoration: const BoxDecoration(
        gradient: _chromeGlass,
        border: Border(right: BorderSide(color: Color(0x1FFFFFFF), width: 0.8)),
      ),
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: open ? AppLayout.sidebar : AppLayout.rail,
          maxWidth: open ? AppLayout.sidebar : AppLayout.rail,
          child: Padding(
            padding: EdgeInsets.fromLTRB(12, system.top + 14, 12, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _SidebarHeader(open: open, onToggle: widget.onToggle),
                const SizedBox(height: 16),
                if (open)
                  AuroraSearchBar(
                    key: const Key('sidebar-search'),
                    showLocationAndMenu: false,
                    autofocus: _focusSearch,
                    height: 42,
                  )
                else
                  _SideItem(
                    key: const Key('nav-search'),
                    icon: Icons.search_rounded,
                    label: 'Search',
                    open: false,
                    selected: false,
                    onTap: () {
                      _focusSearch = true;
                      widget.onToggle();
                    },
                  ),
                const SizedBox(height: 16),
                item(AppSection.map, Icons.public_rounded, 'Map'),
                item(AppSection.places, Icons.push_pin_outlined, 'My places'),
                item(
                  AppSection.spots,
                  Icons.photo_library_outlined,
                  'My spots',
                ),
                item(AppSection.saved, Icons.bookmark_border_rounded, 'Saved'),
                item(AppSection.news, Icons.notifications_none_rounded, 'News'),
                const Spacer(),
                const Divider(
                  height: 1,
                  thickness: 0.6,
                  color: Color(0x1FFFFFFF),
                ),
                const SizedBox(height: 10),
                _SideItem(
                  key: const Key('nav-account'),
                  icon: signedIn
                      ? Icons.person_rounded
                      : Icons.person_outline_rounded,
                  label: signedIn ? auth.identity.email : 'Sign in',
                  open: open,
                  selected: _current == AppSection.account,
                  dot: signedIn,
                  onTap: () => _open(AppSection.account),
                ),
                _SideItem(
                  key: const Key('nav-about'),
                  icon: Icons.info_outline_rounded,
                  label: 'About & map data',
                  open: open,
                  selected: false,
                  onTap: () => AttributionButton.showAttributionDialog(context),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SidebarHeader extends StatelessWidget {
  const _SidebarHeader({required this.open, required this.onToggle});

  final bool open;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final toggle = _SideItem(
      key: const Key('sidebar-toggle'),
      icon: open
          ? Icons.keyboard_double_arrow_left_rounded
          : Icons.keyboard_double_arrow_right_rounded,
      label: open ? 'Collapse sidebar' : 'Expand sidebar',
      open: false,
      selected: false,
      onTap: onToggle,
    );
    const logo = ClipRRect(
      borderRadius: BorderRadius.all(Radius.circular(10)),
      child: Image(
        image: AssetImage('assets/brand/veromaps_icon.png'),
        width: 34,
        height: 34,
        filterQuality: FilterQuality.medium,
      ),
    );
    if (!open) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Center(child: logo),
          const SizedBox(height: 10),
          toggle,
        ],
      );
    }
    return Row(
      children: [
        logo,
        const SizedBox(width: 10),
        const Expanded(
          child: Text(
            'VeroMaps',
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: _ink,
              fontSize: 18,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.2,
            ),
          ),
        ),
        SizedBox(width: 40, child: toggle),
      ],
    );
  }
}

/// A sidebar row: icon and label, or only the icon (with a tooltip) on the
/// rail.
class _SideItem extends StatefulWidget {
  const _SideItem({
    super.key,
    required this.icon,
    required this.label,
    required this.open,
    required this.selected,
    required this.onTap,
    this.dot = false,
  });

  final IconData icon;
  final String label;
  final bool open;
  final bool selected;
  final bool dot;
  final VoidCallback onTap;

  @override
  State<_SideItem> createState() => _SideItemState();
}

class _SideItemState extends State<_SideItem> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    final color = selected ? _accent : _inkSoft;
    final icon = Stack(
      clipBehavior: Clip.none,
      children: [
        Icon(widget.icon, size: 20, color: color),
        if (widget.dot) const Positioned(right: -2, top: -2, child: _Dot()),
      ],
    );
    final row = AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      height: 42,
      margin: const EdgeInsets.only(bottom: 4),
      padding: EdgeInsets.symmetric(horizontal: widget.open ? 11 : 0),
      decoration: BoxDecoration(
        color: selected
            ? _accent.withValues(alpha: 0.14)
            : (_hover ? const Color(0x14FFFFFF) : const Color(0x00FFFFFF)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: widget.open
          ? Row(
              children: [
                icon,
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: selected ? _accent : _ink,
                      fontSize: 14,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            )
          : Center(child: icon),
    );
    final hit = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: row,
      ),
    );
    return Semantics(
      button: true,
      selected: selected,
      label: widget.label,
      child: widget.open ? hit : Tooltip(message: widget.label, child: hit),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot();

  @override
  Widget build(BuildContext context) => Container(
    width: 9,
    height: 9,
    decoration: BoxDecoration(
      color: _accent,
      shape: BoxShape.circle,
      border: Border.all(color: AppColors.oled, width: 1.5),
    ),
  );
}

// ------------------------------------------------------------- phone nav

/// Phones: the bottom nav bar, Map, My places, Saved and Account, above the
/// safe area.
class PhoneNavBar extends ConsumerStatefulWidget {
  const PhoneNavBar({super.key});

  @override
  ConsumerState<PhoneNavBar> createState() => _PhoneNavBarState();
}

class _PhoneNavBarState extends ConsumerState<PhoneNavBar> {
  AppSection _current = AppSection.map;

  Future<void> _open(AppSection section) async {
    if (!kIsWeb) unawaited(HapticFeedback.selectionClick());
    setState(() => _current = section);
    await openSection(context, ref, section);
    if (mounted) setState(() => _current = AppSection.map);
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final signedIn = ref.watch(authControllerProvider) is AuthAuthenticated;

    Widget item(
      AppSection section,
      IconData icon,
      IconData active,
      String label, {
      bool dot = false,
    }) => Expanded(
      child: _NavBarItem(
        key: Key('nav-${section.name}'),
        icon: _current == section ? active : icon,
        label: label,
        selected: _current == section,
        dot: dot,
        onTap: () => _open(section),
      ),
    );

    return Container(
      key: const Key('phone-nav'),
      height: AppLayout.navBar + bottom,
      padding: EdgeInsets.only(bottom: bottom),
      decoration: const BoxDecoration(
        gradient: _chromeGlass,
        border: Border(top: BorderSide(color: Color(0x1FFFFFFF), width: 0.8)),
      ),
      child: Row(
        children: [
          item(
            AppSection.map,
            Icons.public_rounded,
            Icons.public_rounded,
            'Map',
          ),
          item(
            AppSection.places,
            Icons.push_pin_outlined,
            Icons.push_pin_rounded,
            'My places',
          ),
          item(
            AppSection.saved,
            Icons.bookmark_border_rounded,
            Icons.bookmark_rounded,
            'Saved',
          ),
          item(
            AppSection.account,
            signedIn ? Icons.person_rounded : Icons.person_outline_rounded,
            Icons.person_rounded,
            signedIn ? 'Account' : 'Sign in',
            dot: signedIn,
          ),
        ],
      ),
    );
  }
}

class _NavBarItem extends StatelessWidget {
  const _NavBarItem({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.dot = false,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final bool dot;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? _accent : _inkSoft;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              width: 52,
              height: 30,
              decoration: BoxDecoration(
                color: selected
                    ? _accent.withValues(alpha: 0.16)
                    : const Color(0x00FFFFFF),
                borderRadius: BorderRadius.circular(15),
              ),
              child: Center(
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Icon(icon, size: 21, color: color),
                    if (dot)
                      const Positioned(right: -3, top: -2, child: _Dot()),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 3),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: selected ? _accent : const Color(0xCCD5DCE6),
                fontSize: 11.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
