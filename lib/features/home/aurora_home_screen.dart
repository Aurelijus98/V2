import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/glass_controls.dart';
import '../../core/ui/measure_size.dart';
import '../../core/ui/surface_panel.dart';
import '../map/map_imagery.dart';
import '../map/space_globe_view.dart';
import '../map/widgets/attribution_button.dart';
import '../moon/moon_panel.dart';
import '../timeline/timeline_controller.dart';
import '../timeline/widgets/timeline_bar.dart';
import '../timeline/widgets/top_hud_bar.dart';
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
/// Layout: dark high-contrast `TopHudBar`, right-edge `+ / −` & compact `i`
/// attribution controls, and bottom solar `TimelineBar` (Play/Pause timelapse
/// + 24h gradient scrubber + LIVE), with the 3D Earth strictly centered on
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

  double _topExtent = 60;
  double _timelineHeight = 62;
  bool _hidden = false;

  late final Widget _map = ref.read(auroraMapLayerProvider)(_hudInsets);

  @override
  void dispose() {
    _hudInsets.dispose();
    super.dispose();
  }

  void _setHidden(bool hidden) => setState(() => _hidden = hidden);

  /// Wraps interactive overlays in [PointerInterceptor] on Web only so clicks
  /// don't fall through to the underlying WebGL canvas (zero overhead on mobile).
  Widget _intercept(Widget child) =>
      kIsWeb ? PointerInterceptor(child: child) : child;

  Widget _overlay(Widget child) => IgnorePointer(
    ignoring: _hidden,
    child: AnimatedOpacity(
      opacity: _hidden ? 0 : 1,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      child: _hidden ? child : _intercept(child),
    ),
  );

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
            top: 0,
            left: 0,
            right: 0,
            height: 112,
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: _hidden ? 0 : 1,
                duration: const Duration(milliseconds: 240),
                child: const _TopLegibilityScrim(),
              ),
            ),
          ),
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            height: 156,
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: _hidden ? 0 : 1,
                duration: const Duration(milliseconds: 240),
                child: const _BottomLegibilityScrim(),
              ),
            ),
          ),
          const Positioned.fill(child: _LoadVeil()),

          // Top HUD bar (high-contrast dark surface, short timezone label).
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
              child: _overlay(
                RepaintBoundary(
                  child: TopHudBar(onHide: () => _setHidden(true)),
                ),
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
              child: _overlay(rail),
            ),

          // Compact right-edge controls: 3D Map / Satellite, globe, zoom
          // (+/-) and attribution (`i`).
          Positioned(
            right: system.right + _margin,
            bottom: bottomControlsClearance + _gap,
            child: _overlay(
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

          // Bottom timeline bar (Play/Pause timelapse + 24h slider + LIVE).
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
              child: _overlay(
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
            top: _topExtent + _gap,
            system: system,
            margin: _margin,
            intercept: _intercept,
            bottomClearance: bottomControlsClearance + _gap + 230,
          ),

          // Restore-UI pill when controls are hidden (avoid mounting an idle
          // HTML PointerInterceptor PlatformView while controls are visible).
          if (_hidden)
            Positioned(
              top: system.top + 10,
              right: system.right + _margin,
              child: _intercept(
                SurfacePill(
                  semanticLabel: AuroraStrings.showInterface,
                  padding: const EdgeInsets.all(9),
                  onTap: () => _setHidden(false),
                  child: const Icon(
                    Icons.visibility_outlined,
                    size: 20,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Bottom-right map controls: the globe button, a glass `+ / −` pill (click
/// for one eased step, hold to zoom smoothly) and the `i` button. Phones and
/// narrow windows (< 768 px) zoom with their fingers, so the pill is hidden.
/// "3D Map" / "Satellite": the stylized vector map (default) or the photo.
class _ImageryToggle extends ConsumerWidget {
  const _ImageryToggle();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return GlassSegmentedToggle<MapImagery>(
      semanticLabel: AuroraStrings.mapLayer,
      value: ref.watch(mapImageryProvider),
      onChanged: ref.read(mapImageryProvider.notifier).select,
      segments: const [
        (
          value: MapImagery.vector,
          label: AuroraStrings.map3d,
          icon: Icons.view_in_ar_rounded,
        ),
        (
          value: MapImagery.satellite,
          label: AuroraStrings.mapSatellite,
          icon: Icons.satellite_alt_rounded,
        ),
      ],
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

class _TopLegibilityScrim extends StatelessWidget {
  const _TopLegibilityScrim();

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x52000000), Color(0x00000000)],
        ),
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

    return IgnorePointer(
      ignoring: ready,
      child: AnimatedOpacity(
        opacity: ready ? 0 : 1,
        duration: const Duration(milliseconds: 500),
        curve: Curves.easeOutCubic,
        onEnd: () {
          if (ready && mounted && !_dismissed) {
            setState(() => _dismissed = true);
          }
        },
        child: ColoredBox(
          color: AppColors.oled,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 40),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (error != null)
                    const Icon(Icons.cloud_off_rounded, color: AppColors.live)
                  else if (!ready)
                    const SizedBox.square(
                      dimension: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.6,
                        color: AppColors.sun,
                      ),
                    )
                  else
                    const SizedBox.square(dimension: 22),
                  const SizedBox(height: 14),
                  Text(
                    error ?? AuroraStrings.loadingGlobe,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 12.5,
                      height: 1.4,
                      letterSpacing: 0.4,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
