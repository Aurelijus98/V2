import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';

import '../../core/geo/geo_point.dart';
import '../../core/platform/boot_splash.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/aurora_snack.dart';
import '../../core/ui/glass_controls.dart';
import '../../core/ui/layout.dart';
import '../../core/ui/measure_size.dart';
import '../../core/ui/swipe_dismiss_sheet.dart';
import '../map/space_globe_view.dart';
import '../moon/moon_panel.dart';
import '../places/my_places.dart';
import '../places/place_menus.dart';
import '../search/search_bar.dart';
import '../splash/boot_splash.dart';
import '../timeline/timeline_controller.dart';
import '../timeline/widgets/timeline_bar.dart';
import 'app_chrome.dart';

/// Builds the full-screen map stack from the symmetric HUD insets.
/// Overridable in widget tests where GPU shaders / native FFI are stubbed.
typedef AuroraMapLayerBuilder = Widget Function(
  ValueListenable<EdgeInsets> ornamentInsets,
);

final auroraMapLayerProvider = Provider<AuroraMapLayerBuilder>(
  (ref) =>
      (ornamentInsets) => AuroraMapView(ornamentInsets: ornamentInsets),
);

/// Main Aurora Globe screen (0-lag mandate: ZERO `BackdropFilter`, ZERO
/// Flutter Widget markers over the map).
///
/// Layout like a modern chat app. Wide screens ([AppLayout.wideFrom] and
/// up): a foldable left sidebar (logo, search, sections, account, About),
/// the map beside it, details in right side panels, the map controls at the
/// bottom right and the LIVE chip / timeline centred at the bottom. Phones:
/// only the menu at the top, the search pill and a nav bar at the bottom,
/// the map controls on the right above them, details in bottom sheets. The
/// 3D Earth stays strictly centered in the map area.
class AuroraHomeScreen extends ConsumerStatefulWidget {
  const AuroraHomeScreen({super.key, this.bottomDock});

  /// Optional extra dock below the timeline bar.
  final Widget? bottomDock;

  @override
  ConsumerState<AuroraHomeScreen> createState() => _AuroraHomeScreenState();
}

class _AuroraHomeScreenState extends ConsumerState<AuroraHomeScreen> {
  static const double _margin = 14;
  static const double _gap = 10;

  final ValueNotifier<EdgeInsets> _hudInsets = ValueNotifier(EdgeInsets.zero);

  double _timelineHeight = 30;

  late final Widget _map = ref.read(auroraMapLayerProvider)(_hudInsets);

  StreamSubscription<GeoPoint>? _longPress;

  @override
  void initState() {
    super.initState();
    // The user's pins and parked car, back from the device.
    unawaited(MyPlaces.load());
    // The sidebar pin (wide layout), back from the device.
    unawaited(SidebarPin.load());
    SidebarPin.pinned.addListener(_pinChanged);
    // A long press on the street map: the coordinates of that point.
    _longPress = MapLongPress.events.listen(MapTool.coordinates);
  }

  void _pinChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    SidebarPin.pinned.removeListener(_pinChanged);
    _longPress?.cancel();
    _hudInsets.dispose();
    super.dispose();
  }

  /// Wraps interactive overlays in [PointerInterceptor] on Web only so clicks
  /// don't fall through to the underlying WebGL canvas (zero overhead on mobile).
  Widget _intercept(Widget child) =>
      kIsWeb ? PointerInterceptor(child: child) : child;

  void _publishInsets({
    required EdgeInsets system,
    required double top,
    required double bottom,
    bool defer = false,
  }) {
    // Symmetric insets guarantee the 3D globe and MapLibre camera stay dead
    // center (viewport.width / 2, viewport.height / 2) on every screen size.
    final horizontal = math.max(system.left, system.right);
    final vertical = math.max(top, bottom);
    final next = EdgeInsets.symmetric(
      horizontal: horizontal,
      vertical: vertical,
    );
    if (_hudInsets.value == next) return;
    if (defer) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _hudInsets.value != next) _hudInsets.value = next;
      });
    } else {
      _hudInsets.value = next;
    }
  }

  @override
  Widget build(BuildContext context) {
    final wide = AppLayout.isWide(context);
    final system = MediaQuery.viewPaddingOf(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final typing = !wide && keyboard > 0;

    // Phone: nav bar at the bottom, the search pill above it (above the
    // keyboard while typing), then the LIVE chip / timeline, and the map
    // controls on the right above that. Wide: the sidebar holds search and
    // sections; LIVE and the controls sit at the bottom of the map area.
    final navHeight = AppLayout.navBar + system.bottom;
    final pillBottom = typing ? keyboard + 8 : navHeight + 10;
    final timelineBottom = wide
        ? system.bottom + 16
        : pillBottom + AppLayout.searchPill + 10;
    final aboveTimeline = timelineBottom + _timelineHeight + _gap;
    final topExtent = wide ? system.top + 16 : system.top + 8 + 42;
    // The sidebar slides out over the map; only pinning makes the map give
    // way (once, not per frame), and the rail's width is always kept.
    final mapLeft = wide ? SidebarPin.reserved : 0.0;

    // Snack bars float just above the LIVE chip / timeline, never on it.
    AuroraSnack.bottomClearance.value = aboveTimeline - system.bottom;

    void publish({bool defer = false}) => _publishInsets(
      system: system,
      top: topExtent,
      bottom: timelineBottom + _timelineHeight,
      defer: defer,
    );
    publish(defer: true);

    final mapArea = Stack(
      fit: StackFit.expand,
      children: [
        KeyedSubtree(key: const ValueKey('map'), child: _map),
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          height: wide ? 156 : pillBottom + AppLayout.searchPill + 90,
          child: const IgnorePointer(child: _BottomLegibilityScrim()),
        ),

        // Phone: only the menu button at the top left; it opens the side
        // drawer (the same sidebar as on the PC).
        if (!wide)
          Positioned(
            top: system.top + 8,
            left: system.left + _margin,
            child: _intercept(
              GlassCircleButton(
                key: const Key('top-menu'),
                icon: LucideIcons.menu,
                tooltip: 'Menu',
                onTap: () => showPhoneDrawer(context, ref),
              ),
            ),
          ),

        // Map controls: +, globe, My Location (and the zoom pill on wide).
        Positioned(
          right: system.right + _margin,
          bottom: wide ? system.bottom + 16 : aboveTimeline,
          child: Visibility(
            visible: !typing,
            maintainState: true,
            child: _intercept(MapControls(zoomPill: wide, showLocation: wide)),
          ),
        ),

        // Bottom time control: tiny LIVE chip by default, expands to the
        // Play/Pause timelapse + 24h slider + date picker on tap. Centered
        // in the map area, clear of the controls on the right.
        Positioned(
          left: system.left + (wide ? 74 : _margin),
          right: system.right + (wide ? 74 : _margin),
          bottom: timelineBottom,
          child: Visibility(
            visible: !typing,
            maintainState: true,
            child: MeasureSize(
              onChange: (size) {
                if ((size.height - _timelineHeight).abs() > 0.5) {
                  setState(() => _timelineHeight = size.height);
                }
                publish();
              },
              child: _intercept(
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const RepaintBoundary(child: TimelineBar()),
                    if (widget.bottomDock != null) ...[
                      const SizedBox(height: _gap),
                      widget.bottomDock!,
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),

        // Add Pin / Get coordinates: the centre crosshair and its card.
        Positioned.fill(child: MapToolOverlay(bottom: aboveTimeline)),

        // Phone: the search pill at the bottom, results open upward.
        if (!wide)
          Positioned(
            left: system.left + 12,
            right: system.right + 12,
            bottom: pillBottom,
            child: _intercept(
              const RepaintBoundary(
                child: AuroraSearchBar(
                  key: Key('phone-search'),
                  dropUp: true,
                  height: AppLayout.searchPill,
                ),
              ),
            ),
          ),

        // Phone: the bottom nav bar.
        if (!wide)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: _intercept(const PhoneNavBar()),
          ),

        // The Moon panel: a card from the left on wide screens, a bottom
        // sheet on phones.
        _MoonPanelSlot(
          top: topExtent,
          system: system,
          margin: _margin,
          intercept: _intercept,
          bottomClearance: aboveTimeline + 230,
        ),
      ],
    );

    return Scaffold(
      backgroundColor: AppColors.oled,
      resizeToAvoidBottomInset: false,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Not animated: resizing the map every frame of a slide would
          // re-lay out and redraw the whole map; a pin resizes it once.
          Positioned(
            left: mapLeft,
            top: 0,
            right: 0,
            bottom: 0,
            child: mapArea,
          ),
          if (wide) const Positioned.fill(child: AppSidebar()),

          // Full-screen VeroMaps animated splash while the 3D globe loads in
          // parallel underneath; unmounts completely once finished (0 overhead).
          const Positioned.fill(child: _LoadVeil()),
        ],
      ),
    );
  }
}

class _MoonPanelSlot extends ConsumerWidget {
  const _MoonPanelSlot({
    required this.top,
    required this.system,
    required this.margin,
    required this.intercept,
    required this.bottomClearance,
  });

  final double top;
  final double bottomClearance;
  final EdgeInsets system;
  final double margin;
  final Widget Function(Widget) intercept;

  static const double _wide = 768;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (:open, :right) = ref.watch(moonPanelProvider);
    final size = MediaQuery.sizeOf(context);
    final compact = size.width < _wide;
    final hidden = compact
        ? const Offset(0, 1.08)
        : Offset(right ? 1.12 : -1.12, 0);
    // Phones: a bottom sheet that also closes with a swipe down (from the
    // handle, the header, or the content once it is scrolled to the top).
    final child = compact
        ? SwipeDismissSheet(
            open: open,
            onDismiss: ref.read(moonPanelProvider.notifier).close,
            child: const MoonPanel(compact: true),
          )
        : const MoonPanel();
    final panel = IgnorePointer(
      ignoring: !open,
      child: AnimatedSlide(
        offset: open ? Offset.zero : hidden,
        duration: const Duration(milliseconds: 460),
        curve: open ? Curves.easeOutQuint : Curves.easeInCubic,
        child: AnimatedOpacity(
          opacity: open ? 1 : 0,
          duration: Duration(milliseconds: open ? 260 : 340),
          curve: Curves.easeOut,
          // Only mount the PointerInterceptor HTML PlatformView while open so
          // Flutter Web does not slice extra overlay canvases above MapLibre.
          child: open ? intercept(child) : child,
        ),
      ),
    );
    if (compact) {
      return Positioned(
        left: system.left + 8,
        right: system.right + 8,
        bottom: system.bottom + 8,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: size.height * 0.78),
          child: panel,
        ),
      );
    }
    // On the right it stops above the zoom controls.
    return Positioned(
      top: top,
      left: right ? null : system.left + margin,
      right: right ? system.right + margin : null,
      width: 440,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: size.height - top - (right ? bottomClearance : 24),
        ),
        child: panel,
      ),
    );
  }
}

class _BottomLegibilityScrim extends StatelessWidget {
  const _BottomLegibilityScrim();

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [Color(0x66000000), Color(0x00000000)],
        ),
      ),
    );
  }
}

class _LoadVeil extends ConsumerStatefulWidget {
  const _LoadVeil();

  @override
  ConsumerState<_LoadVeil> createState() => _LoadVeilState();
}

class _LoadVeilState extends ConsumerState<_LoadVeil> {
  bool _dismissed = false;
  bool _htmlHidden = false;

  /// Web: the HTML splash fades out once the globe is ready (or failed).
  void _hideHtmlSplash() {
    if (_htmlHidden) return;
    _htmlHidden = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => hideBootSplash());
  }

  @override
  Widget build(BuildContext context) {
    final (ready, error) = ref.watch(
      timelineControllerProvider.select((s) => (s.cameraReady, s.sceneError)),
    );
    if (ready && _dismissed) return const SizedBox.shrink();

    if (kIsWeb) {
      // The HTML splash is the only loading screen on the web: it stays
      // until the first globe frame, then fades out. Flutter draws nothing
      // of its own, except an error.
      if (error == null) {
        if (ready) _hideHtmlSplash();
        return const SizedBox.shrink();
      }
      _hideHtmlSplash();
    }

    final splash = BootSplash(
      ready: ready,
      error: error,
      onComplete: () {
        if (mounted && !_dismissed) {
          setState(() => _dismissed = true);
        }
      },
    );
    return kIsWeb ? PointerInterceptor(child: splash) : splash;
  }
}
