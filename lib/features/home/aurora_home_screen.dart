import 'package:flutter/foundation.dart' show ValueListenable, kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/measure_size.dart';
import '../../core/ui/surface_panel.dart';
import '../feed/widgets/feed_panel.dart';
import '../map/space_globe_view.dart';
import '../map/widgets/attribution_button.dart';
import '../timeline/timeline_controller.dart';
import '../timeline/widgets/timeline_bar.dart';
import '../timeline/widgets/top_hud_bar.dart';
import 'aurora_strings.dart';

/// Builds the full-screen map stack from the insets occupied by HUD/feed.
/// Overridable in widget tests where GPU shaders / native FFI are stubbed.
typedef AuroraMapLayerBuilder = Widget Function(
  ValueListenable<EdgeInsets> ornamentInsets,
);

final auroraMapLayerProvider = Provider<AuroraMapLayerBuilder>(
  (ref) =>
      (ornamentInsets) => AuroraMapView(ornamentInsets: ornamentInsets),
);

/// Main responsive Aurora Globe screen (0-lag mandate: ZERO `BackdropFilter`,
/// ZERO Flutter Widget markers over the map).
///
/// Layout:
///  * **Mobile (`width < 840`):** Dark top HUD, compact right-edge `+ / −` &
///    `i` controls, bottom solar `TimelineBar` (Play/Pause + 24h scrubber +
///    LIVE), and a finger-draggable `MobileFeedSheet` (`DraggableScrollableSheet`).
///  * **Desktop / Web (`width >= 840`):** Dark top HUD, floating left
///    `DesktopFeedPanel`, right-edge `+ / −` & `i` controls, and bottom
///    `TimelineBar`.
class AuroraHomeScreen extends ConsumerStatefulWidget {
  const AuroraHomeScreen({
    super.key,
    this.sideRail,
    this.bottomDock,
  });

  /// Optional extra vertical rail on the right edge (between HUD and controls).
  final Widget? sideRail;

  /// Optional extra dock below the timeline bar on desktop.
  final Widget? bottomDock;

  static const double desktopBreakpoint = 840;
  static const double desktopFeedWidth = 332;

  @override
  ConsumerState<AuroraHomeScreen> createState() => _AuroraHomeScreenState();
}

class _AuroraHomeScreenState extends ConsumerState<AuroraHomeScreen> {
  static const double _margin = 14;
  static const double _gap = 10;

  final ValueNotifier<EdgeInsets> _hudInsets = ValueNotifier(EdgeInsets.zero);
  final DraggableScrollableController _sheetController =
      DraggableScrollableController();

  double _topExtent = 60;
  double _timelineHeight = 62;
  bool _hidden = false;

  late final Widget _map = ref.read(auroraMapLayerProvider)(_hudInsets);

  @override
  void dispose() {
    _hudInsets.dispose();
    _sheetController.dispose();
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

  void _publishInsets({
    required EdgeInsets system,
    required bool isDesktop,
    required double mobileCollapsedPeek,
    bool defer = false,
  }) {
    // Keep the globe & map strictly horizontally centered on every screen
    // (including desktop where the left feed panel floats over the canvas).
    final bottom = isDesktop
        ? system.bottom + 12 + _timelineHeight
        : mobileCollapsedPeek + 8 + _timelineHeight;
    final next = EdgeInsets.fromLTRB(
      system.left,
      _topExtent,
      system.right,
      bottom,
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
    final media = MediaQuery.of(context);
    final system = media.viewPadding;
    final viewport = media.size;
    final isDesktop = viewport.width >= AuroraHomeScreen.desktopBreakpoint;

    // Collapsed resting height of the mobile bottom sheet (~68 dp + home bar).
    final mobileCollapsedPeek = 68.0 + system.bottom;
    final mobileInitialFraction =
        (mobileCollapsedPeek / viewport.height.clamp(400.0, 2000.0)).clamp(
          0.08,
          0.16,
        );
    final mobileMinFraction = (mobileInitialFraction - 0.01).clamp(0.07, 0.14);

    final bottomControlsClearance = isDesktop
        ? system.bottom + 12 + _timelineHeight
        : mobileCollapsedPeek + 8 + _timelineHeight;

    _publishInsets(
      system: system,
      isDesktop: isDesktop,
      mobileCollapsedPeek: mobileCollapsedPeek,
      defer: true,
    );

    return Scaffold(
      backgroundColor: AppColors.oled,
      resizeToAvoidBottomInset: false,
      body: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(child: _map),
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: _hidden ? 0 : 1,
                duration: const Duration(milliseconds: 240),
                child: const _LegibilityScrims(),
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
                _publishInsets(
                  system: system,
                  isDesktop: isDesktop,
                  mobileCollapsedPeek: mobileCollapsedPeek,
                );
              },
              child: _overlay(TopHudBar(onHide: () => _setHidden(true))),
            ),
          ),

          // Desktop / Web floating left feed panel.
          if (isDesktop)
            Positioned(
              left: system.left + _margin,
              top: _topExtent + _gap,
              bottom: bottomControlsClearance + _gap,
              width: AuroraHomeScreen.desktopFeedWidth,
              child: _overlay(const DesktopFeedPanel()),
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

          // Compact right-edge controls: Zoom (+/-) + Attribution (`i`).
          Positioned(
            right: system.right + _margin,
            bottom: bottomControlsClearance + _gap,
            child: _overlay(
              const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _ZoomButtons(),
                  SizedBox(height: 8),
                  AttributionButton(),
                ],
              ),
            ),
          ),

          // Bottom timeline bar (Play/Pause timelapse + 24h slider + LIVE).
          Positioned(
            left: system.left + _margin,
            right: system.right + _margin,
            bottom: isDesktop ? system.bottom + 12 : mobileCollapsedPeek + 8,
            child: MeasureSize(
              onChange: (size) {
                if ((size.height - _timelineHeight).abs() > 0.5) {
                  setState(() => _timelineHeight = size.height);
                }
                _publishInsets(
                  system: system,
                  isDesktop: isDesktop,
                  mobileCollapsedPeek: mobileCollapsedPeek,
                );
              },
              child: _overlay(
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const TimelineBar(),
                    if (isDesktop && widget.bottomDock != null) ...[
                      const SizedBox(height: _gap),
                      widget.bottomDock!,
                    ],
                  ],
                ),
              ),
            ),
          ),

          // Mobile finger-draggable bottom feed sheet (slides cleanly over
          // timeline when expanded; rests below timeline when collapsed).
          // Note: PointerInterceptor is applied inside MobileFeedSheet's dark
          // sheet container only, so the open map above it remains interactive.
          if (!isDesktop)
            Positioned.fill(
              child: IgnorePointer(
                ignoring: _hidden,
                child: AnimatedOpacity(
                  opacity: _hidden ? 0 : 1,
                  duration: const Duration(milliseconds: 240),
                  child: MobileFeedSheet(
                    controller: _sheetController,
                    initialSize: mobileInitialFraction,
                    minSize: mobileMinFraction,
                  ),
                ),
              ),
            ),

          // Restore-UI pill when controls are hidden.
          Positioned(
            top: system.top + 10,
            right: system.right + _margin,
            child: IgnorePointer(
              ignoring: !_hidden,
              child: AnimatedOpacity(
                opacity: _hidden ? 1 : 0,
                duration: const Duration(milliseconds: 240),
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
            ),
          ),
        ],
      ),
    );
  }
}

class _ZoomButtons extends ConsumerWidget {
  const _ZoomButtons();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void zoom(double delta) {
      HapticFeedback.selectionClick();
      ref.read(timelineControllerProvider.notifier).zoomBy(delta);
    }

    Widget button(IconData icon, String tooltip, double delta) => IconButton(
      onPressed: () => zoom(delta),
      tooltip: tooltip,
      icon: Icon(icon, size: 20),
      color: AppColors.textPrimary,
      constraints: const BoxConstraints.tightFor(width: 40, height: 40),
      padding: EdgeInsets.zero,
    );

    return SurfacePanel(
      borderRadius: const BorderRadius.all(Radius.circular(20)),
      padding: EdgeInsets.zero,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          button(Icons.add_rounded, AuroraStrings.zoomIn, 1),
          Container(width: 22, height: 0.8, color: AppColors.glassBorder),
          button(Icons.remove_rounded, AuroraStrings.zoomOut, -1),
        ],
      ),
    );
  }
}

class _LegibilityScrims extends StatelessWidget {
  const _LegibilityScrims();

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: [0.0, 0.14, 0.78, 1.0],
          colors: [
            Color(0x52000000),
            Color(0x00000000),
            Color(0x00000000),
            Color(0x66000000),
          ],
        ),
      ),
    );
  }
}

class _LoadVeil extends ConsumerWidget {
  const _LoadVeil();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (ready, error) = ref.watch(
      timelineControllerProvider.select((s) => (s.cameraReady, s.sceneError)),
    );

    return IgnorePointer(
      ignoring: ready,
      child: AnimatedOpacity(
        opacity: ready ? 0 : 1,
        duration: const Duration(milliseconds: 800),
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
