import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/app_icons.dart';
import '../../core/ui/glass_controls.dart';
import '../../core/ui/layout.dart';
import '../auth/state/auth_controller.dart';
import '../auth/ui/account_button.dart';
import '../map/gps/my_location_button.dart';
import '../map/web/aurora_web.dart';
import '../map/widgets/attribution_button.dart';
import '../places/place_menus.dart';
import '../search/search_bar.dart';
import '../timeline/timeline_controller.dart';
import 'aurora_strings.dart';

/// The app's sections, in the sidebar (wide) and the bottom nav bar (phone).
enum AppSection { map, places, spots, saved, news, account }

/// The one accent of the app chrome.
const Color _accent = AppIcon.active;
const Color _ink = Color(0xFFF5F5F4);
const Color _inkHover = Color(0xFFE6E6E4);
const Color _inkSoft = AppIcon.idle;

/// Subtle obsidian-emerald surface and crisp 1 px rim for the active nav row
/// (no muddy glow, clean edge on both the collapsed rail and expanded sidebar).
const Color _activePillFill = Color(0xFF1E2621);
const Color _activePillRim = Color(0x331FC774);
const Color _hairline = Color(0x14FFFFFF);

/// Surface fill of the sidebar and phone drawer.
const Color _chromeSurface = AppColors.neutral;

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
  const MapControls({
    super.key,
    this.zoomPill = false,
    this.showLocation = true,
  });

  final bool zoomPill;

  /// My Location in the stack. Off on phones: it lives in the search pill.
  final bool showLocation;

  static const double _holdRate = 1.7;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final timeline = ref.read(timelineControllerProvider.notifier);
    return Column(
      key: const Key('map-controls'),
      mainAxisSize: MainAxisSize.min,
      children: [
        // One rounded container: `+` (add a pin, park the car, get
        // coordinates), the globe and, on the PC, My Location. (On phones My
        // Location is in the search pill.)
        GlassGroup(
          children: [
            GlassGroupItem(
              icon: LucideIcons.plus,
              tooltip: 'Add',
              onTap: () => showAddMenu(context, ref),
            ),
            GlassGroupItem(
              icon: LucideIcons.globe,
              tooltip: AuroraStrings.backToGlobe,
              onTap: timeline.returnToGlobe,
            ),
            if (showLocation) const MyLocationButton(grouped: true),
          ],
        ),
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

/// Wide screens: the left sidebar, like kimi.ai's. By default a slim icon
/// rail; the mouse over the rail slides the full sidebar out over the map
/// (it hides ~300 ms after the mouse leaves); the pin in its header locks it
/// open, and then the map area shrinks next to it. On touch: tap the rail to
/// open, tap outside to close. Esc closes the overlay.
///
/// ONE widget tree for the rail and the sidebar, never swapped: the sidebar
/// is always laid out at its full width and the box around it only grows and
/// shrinks (clipped); icons stay where they are, names and the search field
/// fade in. One controller drives it all (~220 ms, easeOutCubic), so nothing
/// is rebuilt or re-laid out while it slides, and the map underneath is never
/// resized by it (only a pin changes the map, once).
///
/// Fills its parent: it draws the rail / sidebar at the left and, while the
/// overlay is out, a transparent barrier over the rest so a tap there closes.
class AppSidebar extends ConsumerStatefulWidget {
  const AppSidebar({super.key});

  /// The slide-out animation (silky expo-out curve).
  static const Duration slide = Duration(milliseconds: 240);

  /// Time the mouse may be away before the overlay hides again.
  static const Duration hideDelay = Duration(milliseconds: 300);

  @override
  ConsumerState<AppSidebar> createState() => _AppSidebarState();
}

class _AppSidebarState extends ConsumerState<AppSidebar>
    with SingleTickerProviderStateMixin {
  AppSection _current = AppSection.map;
  final GlobalKey _searchKey = GlobalKey();

  /// Asks the search field to take the focus (the rail's search icon).
  final ValueNotifier<int> _focusSearch = ValueNotifier<int>(0);

  /// The overlay is out (hover or touch), whether or not it is pinned.
  bool _out = false;

  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: AppSidebar.slide,
    reverseDuration: const Duration(milliseconds: 200),
    value: SidebarPin.pinned.value ? 1 : 0,
  );
  late final Animation<double> _t = CurvedAnimation(
    parent: _c,
    curve: const Cubic(0.16, 1.0, 0.3, 1.0),
    reverseCurve: Curves.easeInOutCubic,
  );

  Timer? _hideTimer;
  void Function()? _cancelMapDown;
  final FocusScopeNode _scope = FocusScopeNode(debugLabel: 'sidebar');

  bool get _pinned => SidebarPin.pinned.value;
  bool get _open => _pinned || _out;

  @override
  void initState() {
    super.initState();
    SidebarPin.pinned.addListener(_changed);
    HardwareKeyboard.instance.addHandler(_key);
    _scope.addListener(_focusChanged);
    // Web: the street map is an HTML element outside Flutter's gesture tree,
    // so tapping the map outside the overlay must still fold the sidebar.
    _cancelMapDown = listenMapPointerDown(() {
      if (mounted && _out && !_pinned) _close();
    });
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _cancelMapDown?.call();
    SidebarPin.pinned.removeListener(_changed);
    HardwareKeyboard.instance.removeHandler(_key);
    _scope
      ..removeListener(_focusChanged)
      ..dispose();
    _c.dispose();
    _focusSearch.dispose();
    super.dispose();
  }

  void _sync() {
    if (_open) {
      _c.forward();
    } else {
      _c.reverse();
    }
  }

  /// Esc closes the overlay (when no sheet or dialog is above it).
  bool _key(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        !_out ||
        _pinned) {
      return false;
    }
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    // The mouse may still be over it: stay folded until it has left.
    _escaped = _hover;
    _close();
    return true;
  }

  void _changed() {
    if (!mounted) return;
    if (_pinned) _hideTimer?.cancel();
    _sync();
    setState(() {});
  }

  void _focusChanged() {
    // Typing in the search keeps the overlay out; when it lets go and the
    // mouse is away, the overlay goes too.
    if (!_scope.hasFocus && _out && !_hover && !_pinned) _scheduleHide();
  }

  bool _hover = false;

  /// Esc folded it with the mouse still over it; no re-opening until the
  /// mouse has left.
  bool _escaped = false;

  void _openOut() {
    _hideTimer?.cancel();
    if (_out) return;
    setState(() => _out = true);
    _sync();
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(AppSidebar.hideDelay, () {
      if (!mounted || _hover || _pinned) return;
      // Still typing in the search: stay.
      if (_scope.hasFocus) return;
      _close();
    });
  }

  void _close() {
    _hideTimer?.cancel();
    if (!_out) return;
    setState(() => _out = false);
    _sync();
  }

  Future<void> _openSection(AppSection section) async {
    setState(() => _current = section);
    await openSection(context, ref, section);
    if (mounted) setState(() => _current = AppSection.map);
  }

  @override
  Widget build(BuildContext context) {
    final pinned = _pinned;
    final open = _open;
    final overlay = open && !pinned;
    final auth = ref.watch(authControllerProvider);
    final signedIn = auth is AuthAuthenticated;
    final system = MediaQuery.paddingOf(context);

    Widget item(AppSection section, IconData icon, String label) => _SideItem(
      key: Key('nav-${section.name}'),
      icon: icon,
      label: label,
      reveal: _t,
      selected: _current == section,
      onTap: () => _openSection(section),
    );

    // The content is built once per state change and laid out at the full
    // width; the animation below only moves the clip.
    final content = Padding(
      padding: EdgeInsets.fromLTRB(12, system.top + 14, 12, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SidebarHeader(
            reveal: _t,
            interactive: open,
            pinned: pinned,
            onPin: () => unawaited(SidebarPin.set(!pinned)),
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 40,
            child: Stack(
              children: [
                // The rail's search icon fades out as the field fades in.
                Positioned(
                  left: 0,
                  top: 0,
                  child: FadeTransition(
                    opacity: ReverseAnimation(
                      CurvedAnimation(
                        parent: _t,
                        curve: const Interval(0, 0.45),
                      ),
                    ),
                    child: IgnorePointer(
                      ignoring: open,
                      child: KeyedSubtree(
                        key: _searchKey,
                        child: _SideItem(
                          key: const Key('nav-search'),
                          icon: LucideIcons.search,
                          label: 'Search',
                          reveal: const AlwaysStoppedAnimation<double>(0),
                          selected: false,
                          onTap: () {
                            _focusSearch.value++;
                            _openOut();
                          },
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: FadeTransition(
                    opacity: CurvedAnimation(
                      parent: _t,
                      curve: const Interval(0.25, 1),
                    ),
                    child: IgnorePointer(
                      ignoring: !open,
                      child: ExcludeFocus(
                        excluding: !open,
                        child: ExcludeSemantics(
                          excluding: !open,
                          child: AuroraSearchBar(
                            key: const Key('sidebar-search'),
                            focusTrigger: _focusSearch,
                            embedded: true,
                            height: 40,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          item(AppSection.map, LucideIcons.globe, 'Map'),
          item(AppSection.places, LucideIcons.mapPin, 'My places'),
          item(AppSection.spots, LucideIcons.images, 'My spots'),
          item(AppSection.saved, LucideIcons.bookmark, 'Saved'),
          item(AppSection.news, LucideIcons.bell, 'News'),
          const Spacer(),
          const Divider(height: 1, thickness: 1, color: _hairline),
          const SizedBox(height: 10),
          _SideItem(
            key: const Key('nav-account'),
            icon: LucideIcons.user,
            label: signedIn ? auth.identity.email : 'Sign in',
            reveal: _t,
            selected: _current == AppSection.account,
            dot: signedIn,
            onTap: () => _openSection(AppSection.account),
          ),
          _SideItem(
            key: const Key('nav-about'),
            icon: LucideIcons.info,
            label: 'About & map data',
            reveal: _t,
            selected: false,
            onTap: () => AttributionButton.showAttributionDialog(context),
          ),
        ],
      ),
    );

    final bar = RepaintBoundary(
      child: AnimatedBuilder(
        animation: _t,
        child: ClipRect(
          child: OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: AppLayout.sidebar,
            maxWidth: AppLayout.sidebar,
            child: content,
          ),
        ),
        builder: (context, child) {
          final t = _t.value;
          // Snap width to whole pixels so the 1 px right border never aliases.
          final width =
              (AppLayout.rail + (AppLayout.sidebar - AppLayout.rail) * t)
                  .roundToDouble();
          return Container(
            key: const Key('app-sidebar'),
            width: width,
            decoration: const BoxDecoration(
              color: _chromeSurface,
              border: Border(right: BorderSide(color: _hairline, width: 1)),
            ),
            child: child,
          );
        },
      ),
    );

    // Touch has no hover: a tap on the folded rail opens it (the tap does
    // not also hit what is under the finger). The mouse region wraps both
    // so the tap layer never hides the hover.
    final stack = Stack(
      children: [
        bar,
        if (!open)
          Positioned.fill(
            child: GestureDetector(
              key: const Key('rail-tap'),
              behavior: HitTestBehavior.opaque,
              onTapUp: (d) {
                final box = _searchKey.currentContext?.findRenderObject();
                if (box is RenderBox && box.attached) {
                  final local = box.globalToLocal(d.globalPosition);
                  if (box.paintBounds.contains(local)) _focusSearch.value++;
                }
                _openOut();
              },
            ),
          ),
      ],
    );

    // The mouse: over the rail or the open sidebar. One region that grows
    // with the sidebar, so sliding out never counts as leaving.
    final rail = MouseRegion(
      onEnter: (_) {
        _hover = true;
        if (!_escaped) _openOut();
      },
      onExit: (_) {
        _hover = false;
        _escaped = false;
        if (_out && !_pinned) _scheduleHide();
      },
      child: FocusScope(node: _scope, child: stack),
    );

    return Stack(
      children: [
        // Tap outside closes the overlay (touch; the mouse leaves anyway).
        if (overlay)
          Positioned.fill(
            child: GestureDetector(
              key: const Key('sidebar-barrier'),
              behavior: HitTestBehavior.translucent,
              onTapDown: (_) => _close(),
            ),
          ),
        // Web: block the HTML street map beneath the slid-out overlay strip so
        // clicks on search, pin, and nav items never fall through to MapLibre
        // (kept stationary so no platform view moves during the slide).
        if (kIsWeb && overlay)
          Positioned(
            left: AppLayout.rail,
            top: 0,
            bottom: 0,
            width: AppLayout.sidebar - AppLayout.rail,
            child: PointerInterceptor(child: const SizedBox.expand()),
          ),
        // Soft multi-stop shadow beside the sliding overlay (zero GPU blur cost).
        if (overlay)
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _t,
                builder: (context, _) {
                  final t = _t.value;
                  final left =
                      (AppLayout.rail +
                              (AppLayout.sidebar - AppLayout.rail) * t)
                          .roundToDouble();
                  return Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: EdgeInsets.only(left: left),
                      child: SizedBox(
                        width: 44,
                        height: double.infinity,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                Color.fromRGBO(0, 0, 0, (0.42 * t).clamp(0, 1)),
                                Color.fromRGBO(0, 0, 0, (0.20 * t).clamp(0, 1)),
                                Color.fromRGBO(0, 0, 0, (0.08 * t).clamp(0, 1)),
                                Color.fromRGBO(
                                  0,
                                  0,
                                  0,
                                  (0.02 * t).clamp(0, 1),
                                ),
                                const Color(0x00000000),
                              ],
                              stops: const [0.0, 0.24, 0.52, 0.78, 1.0],
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        Positioned(left: 0, top: 0, bottom: 0, child: rail),
      ],
    );
  }
}

/// The sidebar's top row: the logo (it does not move between rail and
/// sidebar), then the name and the pin / close button, which fade in.
class _SidebarHeader extends StatelessWidget {
  const _SidebarHeader({
    required this.reveal,
    this.interactive = true,
    this.pinned = false,
    this.onPin,
    this.onClose,
  });

  final Animation<double> reveal;

  /// Whether the buttons take taps (not while folded to the rail).
  final bool interactive;
  final bool pinned;
  final VoidCallback? onPin;

  /// The phone drawer: a close button instead of the pin.
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final logo = SizedBox(
      width: _railIcon,
      height: _railIcon,
      child: Center(
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            borderRadius: const BorderRadius.all(Radius.circular(10)),
            border: Border.all(
              color: const Color(0x16FFFFFF),
              width: 1,
              strokeAlign: BorderSide.strokeAlignInside,
            ),
          ),
          child: const ClipRRect(
            borderRadius: BorderRadius.all(Radius.circular(9)),
            child: Image(
              image: AssetImage('assets/brand/veromaps_icon.png'),
              width: 32,
              height: 32,
              isAntiAlias: true,
              filterQuality: FilterQuality.high,
            ),
          ),
        ),
      ),
    );

    final Widget action;
    if (onClose != null) {
      action = _HeaderIconButton(
        buttonKey: const Key('drawer-close'),
        icon: LucideIcons.x,
        label: 'Close menu',
        onTap: onClose!,
      );
    } else {
      action = _HeaderIconButton(
        buttonKey: const Key('sidebar-pin'),
        icon: LucideIcons.panelLeft,
        label: pinned ? 'Unpin sidebar' : 'Pin sidebar open',
        toggled: pinned,
        onTap: onPin!,
      );
    }

    return Row(
      children: [
        logo,
        const SizedBox(width: 6),
        Expanded(
          child: FadeTransition(
            opacity: CurvedAnimation(
              parent: reveal,
              curve: const Interval(0.25, 1),
            ),
            child: IgnorePointer(
              ignoring: !interactive,
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'VeroMaps',
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.clip,
                      style: TextStyle(
                        color: _ink,
                        fontSize: 16.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.25,
                      ),
                    ),
                  ),
                  action,
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _HeaderIconButton extends StatefulWidget {
  const _HeaderIconButton({
    required this.buttonKey,
    required this.icon,
    required this.label,
    required this.onTap,
    this.toggled = false,
  });

  final Key buttonKey;
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool toggled;

  @override
  State<_HeaderIconButton> createState() => _HeaderIconButtonState();
}

class _HeaderIconButtonState extends State<_HeaderIconButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final active = widget.toggled;
    return Semantics(
      button: true,
      toggled: active,
      label: widget.label,
      child: Tooltip(
        message: widget.label,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            key: widget.buttonKey,
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOut,
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: active
                    ? _activePillFill
                    : (_hover
                          ? AppColors.neutralRaised
                          : const Color(0x00FFFFFF)),
                borderRadius: BorderRadius.circular(9),
                border: active
                    ? Border.all(
                        color: _activePillRim,
                        width: 1,
                        strokeAlign: BorderSide.strokeAlignInside,
                      )
                    : null,
              ),
              alignment: Alignment.center,
              child: Icon(
                widget.icon,
                size: AppIcon.small,
                color: active ? _accent : (_hover ? _inkHover : _inkSoft),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The icon column of the rail: icons are centred in this width (the rail is
/// 12 + 40 + 12), in the rail and in the full sidebar alike.
const double _railIcon = 40;

/// A sidebar row: the icon never moves; the name fades in as the row grows
/// from the rail's 40 px to the full width ([reveal] 0 → 1). The row is a
/// fixed [expandedWidth] wide or, when null, fills what it is given.
class _SideItem extends StatefulWidget {
  const _SideItem({
    super.key,
    required this.icon,
    required this.label,
    required this.reveal,
    required this.selected,
    required this.onTap,
    this.dot = false,
    this.expandedWidth = AppLayout.sidebar - 24,
  });

  final IconData icon;
  final String label;
  final Animation<double> reveal;
  final bool selected;
  final bool dot;
  final VoidCallback onTap;
  final double? expandedWidth;

  @override
  State<_SideItem> createState() => _SideItemState();
}

class _SideItemState extends State<_SideItem> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    final iconColor = selected ? _accent : (_hover ? _inkHover : _inkSoft);
    final labelColor = selected ? _ink : (_hover ? _ink : const Color(0xFFD4D4D2));
    final icon = SizedBox(
      width: _railIcon,
      child: Center(
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Icon(widget.icon, size: AppIcon.nav, color: iconColor),
            if (widget.dot) const Positioned(right: -2, top: -2, child: _Dot()),
          ],
        ),
      ),
    );
    final label = Expanded(
      child: FadeTransition(
        opacity: CurvedAnimation(
          parent: widget.reveal,
          curve: const Interval(0.3, 1),
        ),
        child: Padding(
          padding: const EdgeInsets.only(left: 4, right: 10),
          child: Text(
            widget.label,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: labelColor,
              fontSize: 13.5,
              letterSpacing: -0.1,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
    final w = widget.expandedWidth;
    final row = AnimatedBuilder(
      animation: widget.reveal,
      builder: (context, _) {
        final width = w == null
            ? null
            : (_railIcon + (w - _railIcon) * widget.reveal.value)
                  .roundToDouble();
        final inner = Row(children: [icon, label]);
        final box = Container(
          width: width,
          height: 40,
          margin: const EdgeInsets.only(bottom: 4),
          decoration: BoxDecoration(
            color: selected
                ? _activePillFill
                : (_hover ? AppColors.neutralRaised : const Color(0x00FFFFFF)),
            borderRadius: BorderRadius.circular(10),
            border: selected
                ? Border.all(
                    color: _activePillRim,
                    width: 1,
                    strokeAlign: BorderSide.strokeAlignInside,
                  )
                : null,
          ),
          child: ClipRect(
            child: w == null
                ? inner
                : OverflowBox(
                    alignment: Alignment.centerLeft,
                    minWidth: w,
                    maxWidth: w,
                    child: inner,
                  ),
          ),
        );
        return width == null
            ? box
            : Align(alignment: Alignment.centerLeft, child: box);
      },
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
      // The rail's icons say what they are on hover; the open sidebar names
      // them already.
      child: AnimatedBuilder(
        animation: widget.reveal,
        child: hit,
        builder: (context, child) => TooltipVisibility(
          visible: widget.reveal.value < 0.5,
          child: Tooltip(message: widget.label, child: child),
        ),
      ),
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

// ----------------------------------------------------------- phone drawer

/// Phones: the menu button opens the same sidebar as the PC one, as a drawer
/// sliding in from the left over a dimmed map: logo and name, the sections,
/// and at the bottom the account and About. A tap outside, the close button,
/// Esc or the system back closes it.
Future<void> showPhoneDrawer(BuildContext context, WidgetRef ref) {
  FocusManager.instance.primaryFocus?.unfocus();
  DrawerOpen.count.value++;
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close menu',
    barrierColor: const Color(0x8C000000),
    transitionDuration: const Duration(milliseconds: 240),
    // No fade of the page: the barrier fades itself, the panel slides.
    transitionBuilder: (context, animation, secondary, child) => child,
    pageBuilder: (sheet, animation, _) {
      final media = MediaQuery.of(sheet);
      final width = math.min(AppLayout.sidebar + 20, media.size.width * 0.84);
      Future<void> go(AppSection section) async {
        Navigator.of(sheet).pop();
        if (section == AppSection.map) return;
        // Let the drawer start leaving, then open the section over the map.
        await Future<void>.delayed(const Duration(milliseconds: 120));
        if (context.mounted) await openSection(context, ref, section);
      }

      // The panel slides (a transform of a cached layer); the page that
      // catches pointers on the web stays still, so no platform view moves
      // while it animates.
      return Stack(
        children: [
          Positioned.fill(
            child: kIsWeb
                ? PointerInterceptor(child: const SizedBox.expand())
                : const SizedBox.shrink(),
          ),
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.of(sheet).maybePop(),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: SlideTransition(
              position:
                  Tween<Offset>(
                    begin: const Offset(-1, 0),
                    end: Offset.zero,
                  ).animate(
                    CurvedAnimation(
                      parent: animation,
                      curve: const Cubic(0.16, 1.0, 0.3, 1.0),
                      reverseCurve: Curves.easeInOutCubic,
                    ),
                  ),
              child: RepaintBoundary(
                child: SizedBox(
                  width: width,
                  child: _PhoneDrawerPanel(
                    onSection: go,
                    onAbout: () {
                      Navigator.of(sheet).pop();
                      AttributionButton.showAttributionDialog(context);
                    },
                    onClose: () => Navigator.of(sheet).pop(),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  ).whenComplete(() => DrawerOpen.count.value--);
}

class _PhoneDrawerPanel extends ConsumerWidget {
  const _PhoneDrawerPanel({
    required this.onSection,
    required this.onAbout,
    required this.onClose,
  });

  final ValueChanged<AppSection> onSection;
  final VoidCallback onAbout;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authControllerProvider);
    final signedIn = auth is AuthAuthenticated;
    final system = MediaQuery.paddingOf(context);

    Widget item(AppSection section, IconData icon, String label) => _SideItem(
      key: Key('drawer-${section.name}'),
      icon: icon,
      label: label,
      reveal: kAlwaysCompleteAnimation,
      expandedWidth: null,
      selected: section == AppSection.map,
      onTap: () => onSection(section),
    );

    return Material(
      key: const Key('phone-drawer'),
      type: MaterialType.transparency,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          color: _chromeSurface,
          border: Border(right: BorderSide(color: _hairline, width: 1)),
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            12,
            system.top + 14,
            12,
            system.bottom + 14,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _SidebarHeader(
                reveal: kAlwaysCompleteAnimation,
                onClose: onClose,
              ),
              const SizedBox(height: 22),
              item(AppSection.map, LucideIcons.globe, 'Map'),
              item(AppSection.places, LucideIcons.mapPin, 'My places'),
              item(AppSection.spots, LucideIcons.images, 'My spots'),
              item(AppSection.saved, LucideIcons.bookmark, 'Saved'),
              item(AppSection.news, LucideIcons.bell, 'News'),
              const Spacer(),
              const Divider(height: 1, thickness: 1, color: _hairline),
              const SizedBox(height: 10),
              _SideItem(
                key: const Key('drawer-account'),
                icon: LucideIcons.user,
                label: signedIn ? auth.identity.email : 'Sign in',
                reveal: kAlwaysCompleteAnimation,
                expandedWidth: null,
                selected: false,
                dot: signedIn,
                onTap: () => onSection(AppSection.account),
              ),
              _SideItem(
                key: const Key('drawer-about'),
                icon: LucideIcons.info,
                label: 'About & map data',
                reveal: kAlwaysCompleteAnimation,
                expandedWidth: null,
                selected: false,
                onTap: onAbout,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
