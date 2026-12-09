import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/glass_controls.dart';
import '../../core/ui/measure_size.dart';
import '../map/gps/my_location_button.dart';
import '../map/map_imagery.dart';
import '../map/space_globe_view.dart';
import '../map/widgets/attribution_button.dart';
import '../moon/moon_panel.dart';
import '../search/search_bar.dart';
import '../splash/veromaps_minimal_splash.dart';
import '../timeline/timeline_controller.dart';
import '../timeline/widgets/timeline_bar.dart';
import 'aurora_strings.dart';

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
/// Layout: a floating Photon search bar (voice input) with a My Location
/// button at the top, right-edge single imagery toggle (3D Map ⇄ Satellite),
/// globe, `+ / −` & compact `i` attribution controls, and a bottom
/// `TimelineBar` that is a tiny LIVE chip by default (real sun) and expands
/// to the solar scrubber on tap. The 3D Earth stays strictly centered on
/// every screen size.
class AuroraHomeScreen extends ConsumerStatefulWidget {
  const AuroraHomeScreen({super.key, this.sideRail, this.bottomDock});

  /// Optional extra vertical rail on the right edge (between HUD and controls).
  final Widget? sideRail;

  /// Optional extra dock below the timeline bar.
  final Widget? bottomDock;

  @override
  ConsumerState<AuroraHomeScreen> createState() => _AuroraHomeScreenState();
}

class _AuroraHomeScreenState extends ConsumerState<AuroraHomeScreen> {
  static const double _margin = 14;
  static const double _gap = 10;

  final ValueNotifier<EdgeInsets> _hudInsets = ValueNotifier(EdgeInsets.zero);

  double _topExtent = 56;
  double _timelineHeight = 30;

  late final Widget _map = ref.read(auroraMapLayerProvider)(_hudInsets);

  @override
  void dispose() {
    _hudInsets.dispose();
    super.dispose();
  }

  /// Wraps interactive overlays in [PointerInterceptor] on Web only so clicks
  /// don't fall through to the underlying WebGL canvas (zero overhead on mobile).
  Widget _intercept(Widget child) =>
      kIsWeb ? PointerInterceptor(child: child) : child;

  void _publishInsets({required EdgeInsets system, bool defer = false}) {
    // Symmetric insets guarantee the 3D globe and MapLibre camera stay dead
    // center (viewport.width / 2, viewport.height / 2) on every screen size.
    final horizontal = math.max(system.left, system.right);
    final bottom = system.bottom + 12 + _timelineHeight;
    final vertical = math.max(_topExtent, bottom);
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
    final system = MediaQuery.viewPaddingOf(context);
    final bottomControlsClearance = system.bottom + 12 + _timelineHeight;

    _publishInsets(system: system, defer: true);

    return Scaffold(
      backgroundColor: AppColors.oled,
      resizeToAvoidBottomInset: false,
      body: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(child: _map),
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            height: 156,
            child: const IgnorePointer(child: _BottomLegibilityScrim()),
          ),

          // Floating place search (voice input) + My Location button.
          Positioned(
            top: system.top + 8,
            left: system.left + _margin,
            right: system.right + _margin,
            child: MeasureSize(
              onChange: (size) {
                final nextTop = system.top + 8 + size.height;
                if ((nextTop - _topExtent).abs() > 0.5) {
                  setState(() => _topExtent = nextTop);
                }
                _publishInsets(system: system);
              },
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final width = math.max(
                    120.0,
                    math.min(420.0, constraints.maxWidth - 52),
                  );
                  return Align(
                    alignment: Alignment.topLeft,
                    child: _intercept(
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: width,
                            child: const RepaintBoundary(
                              child: AuroraSearchBar(),
                            ),
                          ),
                          const SizedBox(width: 10),
                          const MyLocationButton(),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),

          // Optional right-edge side rail.
          if (widget.sideRail case final rail?)
            ValueListenableBuilder<EdgeInsets>(
              valueListenable: _hudInsets,
              builder: (context, insets, child) => Positioned(
                top: insets.top + _gap,
                bottom: insets.bottom + 120,
                right: system.right + _margin,
                child: Center(child: child),
              ),
              child: _intercept(rail),
            ),

          // Compact right-edge controls: single 3D Map ⇄ Satellite toggle,
          // globe, zoom (+/-) and attribution (`i`).
          Positioned(
            right: system.right + _margin,
            bottom: bottomControlsClearance + _gap,
            child: _intercept(
              const Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  _ImageryToggle(),
                  SizedBox(height: 10),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _ZoomButtons(),
                      SizedBox(height: 10),
                      AttributionButton(),
                    ],
                  ),
                ],
              ),
            ),
          ),

          // Bottom time control: tiny LIVE chip by default, expands to the
          // Play/Pause timelapse + 24h slider + date picker on tap.
          Positioned(
            left: system.left + _margin,
            right: system.right + _margin,
            bottom: system.bottom + 12,
            child: MeasureSize(
              onChange: (size) {
                if ((size.height - _timelineHeight).abs() > 0.5) {
                  setState(() => _timelineHeight = size.height);
                }
                _publishInsets(system: system);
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

          // The Moon panel: a card from the left on wide screens, a bottom
          // sheet on phones.
          _MoonPanelSlot(
            top: system.top + _margin,
            system: system,
            margin: _margin,
            intercept: _intercept,
            bottomClearance: bottomControlsClearance + _gap + 230,
          ),

          // Full-screen VeroMaps animated splash while the 3D globe loads in
          // parallel underneath; unmounts completely once finished (0 overhead).
          const Positioned.fill(child: _LoadVeil()),
        ],
      ),
    );
  }
}

/// Bottom-right map controls: the globe button, a glass `+ / −` pill (click
/// for one eased step, hold to zoom smoothly) and the `i` button. Phones and
/// narrow windows (< 768 px) zoom with their fingers, so the pill is hidden.
/// One imagery button: shows the active layer — the satellite photo
/// (always the default) — and flips to the stylized "3D Map" on tap.
class _ImageryToggle extends ConsumerWidget {
  const _ImageryToggle();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vector = ref.watch(mapImageryProvider) == MapImagery.vector;
    return GlassToggleButton(
      icon: vector
          ? Icons.view_in_ar_rounded
          : Icons.satellite_alt_rounded,
      label: vector ? AuroraStrings.map3d : AuroraStrings.mapSatellite,
      tooltip: vector
          ? AuroraStrings.switchToSatellite
          : AuroraStrings.switchTo3dMap,
      onTap: () => ref.read(mapImageryProvider.notifier).toggle(),
    );
  }
}

class _ZoomButtons extends ConsumerWidget {
  const _ZoomButtons();

  static const double _wide = 768;
  static const double _holdRate = 1.7;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final timeline = ref.read(timelineControllerProvider.notifier);
    final wide = MediaQuery.sizeOf(context).width >= _wide;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        GlassCircleButton(
          icon: Icons.public_rounded,
          tooltip: AuroraStrings.backToGlobe,
          size: 42,
          onTap: timeline.returnToGlobe,
        ),
        if (wide) ...[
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
    final child = MoonPanel(compact: compact);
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

  @override
  Widget build(BuildContext context) {
    final (ready, error) = ref.watch(
      timelineControllerProvider.select((s) => (s.cameraReady, s.sceneError)),
    );
    if (ready && _dismissed) return const SizedBox.shrink();

    final splash = VeroMapsMinimalSplash(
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
