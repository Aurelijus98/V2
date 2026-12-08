import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/glass_panel.dart';
import '../../core/ui/measure_size.dart';
import 'globe_controller.dart';
import 'globe_strings.dart';
import 'globe_layer.dart';
import 'widgets/globe_hud.dart';
import 'widgets/quick_jump_bar.dart';
import 'widgets/time_panel.dart';

/// Builds the globe layer from the insets the HUD occupies.
typedef GlobeMapLayerBuilder = Widget Function(
  ValueListenable<EdgeInsets> ornamentInsets,
);

/// The globe layer. Overridable in widget and golden tests, which cannot
/// compile runtime shaders.
final globeMapLayerProvider = Provider<GlobeMapLayerBuilder>(
  (ref) =>
      (ornamentInsets) => buildGlobeLayer(ornamentInsets),
);

/// Main globe screen.
///
/// Layer stack, bottom → top:
///  1. 3D globe (GPU shader, built once)
///  2. [mapOverlays]  — stage 2: photo pins, secret spots, group presence
///  3. load veil + legibility scrims (non-interactive)
///  4. top HUD
///  5. [sideRail]     — stage 2: vertical control rail on the right edge
///  6. time panel, quick jumps and [bottomDock] — stage 2: chat / photo tray
///
/// The HUD measures itself and publishes the occupied insets, which both
/// position the side rail and centre the globe between the glass panels.
class GlobeScreen extends ConsumerStatefulWidget {
  const GlobeScreen({
    super.key,
    this.mapOverlays = const <Widget>[],
    this.sideRail,
    this.bottomDock,
  });

  /// Full-screen layers between the map and the HUD.
  final List<Widget> mapOverlays;

  /// Vertical rail centred on the right edge, between the HUD panels.
  final Widget? sideRail;

  /// Dock below the quick-jump row.
  final Widget? bottomDock;

  @override
  ConsumerState<GlobeScreen> createState() => _GlobeScreenState();
}

class _GlobeScreenState extends ConsumerState<GlobeScreen> {
  static const double _margin = 16;
  static const double _gap = 10;

  final ValueNotifier<EdgeInsets> _hudInsets = ValueNotifier(EdgeInsets.zero);
  double _topExtent = 0;
  double _bottomExtent = 0;

  /// Every overlay hidden: only the globe and a "show" button remain.
  bool _hidden = false;

  void _setHidden(bool hidden) => setState(() => _hidden = hidden);

  /// Fades an overlay with [_hidden]. [PointerInterceptor] keeps clicks on
  /// the glass from reaching the close-up map's HTML element underneath.
  Widget _overlay(Widget child) => IgnorePointer(
    ignoring: _hidden,
    child: AnimatedOpacity(
      opacity: _hidden ? 0 : 1,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      child: _hidden ? child : PointerInterceptor(child: child),
    ),
  );

  // Built once: the globe must never be recreated by rebuilds.
  late final Widget _map = ref.read(globeMapLayerProvider)(_hudInsets);

  @override
  void dispose() {
    _hudInsets.dispose();
    super.dispose();
  }

  void _publishInsets(EdgeInsets system) {
    _hudInsets.value = EdgeInsets.fromLTRB(
      system.left,
      _topExtent,
      system.right,
      _bottomExtent,
    );
  }

  @override
  Widget build(BuildContext context) {
    final system = MediaQuery.viewPaddingOf(context);

    return Scaffold(
      backgroundColor: AppColors.oled,
      resizeToAvoidBottomInset: false,
      body: BackdropGroup(
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(child: _map),
            for (final overlay in widget.mapOverlays)
              Positioned.fill(child: overlay),
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _hidden ? 0 : 1,
                  duration: const Duration(milliseconds: 260),
                  child: const _LegibilityScrims(),
                ),
              ),
            ),
            const Positioned.fill(child: _LoadVeil()),

            // Top HUD.
            Positioned(
              top: system.top + 8,
              left: system.left + _margin,
              right: system.right + _margin,
              child: MeasureSize(
                onChange: (size) {
                  _topExtent = system.top + 8 + size.height;
                  _publishInsets(system);
                },
                child: _overlay(GlobeHud(onHide: () => _setHidden(true))),
              ),
            ),

            // Stage-2 side rail, kept between the top HUD and bottom panels.
            if (widget.sideRail case final rail?)
              ValueListenableBuilder<EdgeInsets>(
                valueListenable: _hudInsets,
                builder: (context, insets, child) => Positioned(
                  top: insets.top + _gap,
                  bottom: insets.bottom + _gap,
                  right: system.right + _margin,
                  child: Center(child: child),
                ),
                child: rail,
              ),

            // Zoom buttons, right edge just above the time panel.
            ValueListenableBuilder<EdgeInsets>(
              valueListenable: _hudInsets,
              builder: (context, insets, child) => Positioned(
                right: system.right + _margin,
                bottom: insets.bottom + _gap,
                child: child!,
              ),
              child: _overlay(const _ZoomButtons()),
            ),

            // Bottom controls.
            Positioned(
              left: system.left,
              right: system.right,
              bottom: system.bottom + 12,
              child: MeasureSize(
                onChange: (size) {
                  _bottomExtent = system.bottom + 12 + size.height;
                  _publishInsets(system);
                },
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: _margin),
                      child: _overlay(const TimePanel()),
                    ),
                    const SizedBox(height: 8),
                    _overlay(const QuickJumpBar()),
                    if (widget.bottomDock case final dock?) ...[
                      const SizedBox(height: _gap),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: _margin,
                        ),
                        child: dock,
                      ),
                    ],
                  ],
                ),
              ),
            ),

            // Brings the interface back while it is hidden.
            Positioned(
              top: system.top + 12,
              right: system.right + _margin,
              child: IgnorePointer(
                ignoring: !_hidden,
                child: AnimatedOpacity(
                  opacity: _hidden ? 1 : 0,
                  duration: const Duration(milliseconds: 260),
                  child: PointerInterceptor(
                    child: GlassPill(
                      semanticLabel: GlobeStrings.showInterface,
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
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Zoom in / out, for mice without a wheel and for one-handed phone use.
/// Routed through the controller to whichever view owns the camera.
class _ZoomButtons extends ConsumerWidget {
  const _ZoomButtons();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void zoom(double delta) {
      HapticFeedback.selectionClick();
      ref.read(globeControllerProvider.notifier).zoomBy(delta);
    }

    Widget button(IconData icon, String tooltip, double delta) => IconButton(
      onPressed: () => zoom(delta),
      tooltip: tooltip,
      icon: Icon(icon, size: 22),
      color: AppColors.textPrimary,
      constraints: const BoxConstraints.tightFor(width: 44, height: 44),
      padding: EdgeInsets.zero,
    );

    return GlassPanel(
      blurSigma: 12,
      borderRadius: const BorderRadius.all(Radius.circular(22)),
      padding: EdgeInsets.zero,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          button(Icons.add_rounded, GlobeStrings.zoomIn, 1),
          Container(width: 24, height: 0.8, color: AppColors.glassBorder),
          button(Icons.remove_rounded, GlobeStrings.zoomOut, -1),
        ],
      ),
    );
  }
}

/// Soft top/bottom darkening so glass panels stay legible over bright snow,
/// desert or daytime cities.
class _LegibilityScrims extends StatelessWidget {
  const _LegibilityScrims();

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: [0.0, 0.12, 0.8, 1.0],
          colors: [
            Color(0x47000000),
            Color(0x00000000),
            Color(0x00000000),
            Color(0x59000000),
          ],
        ),
      ),
    );
  }
}

/// OLED-black veil that hides texture loading, then dissolves once the
/// globe is ready. Shows the reason if the scene cannot load.
class _LoadVeil extends ConsumerWidget {
  const _LoadVeil();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (ready, error) = ref.watch(
      globeControllerProvider.select((s) => (s.cameraReady, s.sceneError)),
    );

    return IgnorePointer(
      ignoring: ready,
      child: AnimatedOpacity(
        opacity: ready ? 0 : 1,
        duration: const Duration(milliseconds: 900),
        curve: Curves.easeOutCubic,
        child: ColoredBox(
          color: AppColors.oled,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 40),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (error == null)
                    const SizedBox.square(
                      dimension: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.6,
                        color: AppColors.sun,
                      ),
                    )
                  else
                    const Icon(Icons.cloud_off_rounded, color: AppColors.live),
                  const SizedBox(height: 14),
                  Text(
                    error ?? GlobeStrings.loadingGlobe,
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
