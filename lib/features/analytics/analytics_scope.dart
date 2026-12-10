import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/analytics/analytics.dart';
import '../../core/analytics/consent.dart';
import '../../core/analytics/runtime.dart';
import '../../core/analytics/tap_recognizer.dart';
import '../map/analytics_map_bridge.dart';
import '../map/gps/location_service.dart';
import '../map/map_imagery.dart';
import '../moon/moon_panel.dart';
import 'consent_card.dart';

/// Wraps the app (MaterialApp.builder). Costs nothing when analytics is off
/// (tests, debug builds): it then returns the child untouched.
///
/// It observes, without touching the screens themselves:
///  * every pointer: button taps (by their semantics label), map / globe taps,
///    rage taps and gestures on the globe (the close-up reports itself),
///  * app lifecycle (flush + session end when hidden),
///  * providers: moon sheet, My Location on / off / error, imagery changes,
///  * the consent card on first launch.
class AnalyticsScope extends ConsumerStatefulWidget {
  const AnalyticsScope({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<AnalyticsScope> createState() => _AnalyticsScopeState();
}

class _AnalyticsScopeState extends ConsumerState<AnalyticsScope>
    with WidgetsBindingObserver {
  final TapRecognizer _taps = TapRecognizer();
  final Map<int, String?> _buttonAt = {};
  final Map<int, bool> _onMap = {};
  bool _multiTouch = false;
  DateTime _shownAt = DateTime.now();

  AnalyticsRuntime? get _rt => AnalyticsRuntime.instance;
  AnalyticsMapBridge get _bridge => AnalyticsMapBridge.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) AnalyticsBoot.markFirstFrame();
    });
    ref.listenManual(moonPanelProvider.select((s) => s.open), (prev, next) {
      if (prev == null || prev == next) return;
      Analytics.instance.track(
        next ? AnalyticsEvents.sheetOpen : AnalyticsEvents.sheetClose,
        {'id': 'moon'},
      );
    });
    ref.listenManual(
      locationServiceProvider.select((s) => s.location != null),
      (prev, next) {
        if (prev == null || prev == next) return;
        Analytics.instance.track(
          next ? AnalyticsEvents.locationOn : AnalyticsEvents.locationOff,
        );
      },
    );
    ref.listenManual(locationServiceProvider.select((s) => s.error), (
      prev,
      next,
    ) {
      if (next != null && next != prev) {
        Analytics.instance.track(AnalyticsEvents.locationError, {'msg': next});
      }
    });
    ref.listenManual(mapImageryProvider, (prev, next) {
      if (prev != null && prev != next) {
        Analytics.instance.track(AnalyticsEvents.imageryChange, {
          'to': next.name,
        });
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _rt?.onHidden();
    }
  }

  // ------------------------------------------------------------ pointers

  /// Walks the hit-test path under [event]: a labelled button, and whether the
  /// map is under the finger.
  ({String? button, bool onMap}) _inspect(PointerDownEvent event) {
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(result, event.position, event.viewId);
    final mapBox = _bridge.probe?.box();
    String? button;
    var onMap = false;
    for (final entry in result.path) {
      final t = entry.target;
      if (t is RenderSemanticsAnnotations) {
        final p = t.properties;
        if (button == null && p.button == true && p.label != null) {
          button = p.label;
        }
      }
      if (mapBox != null && identical(t, mapBox)) onMap = true;
    }
    return (button: button, onMap: onMap);
  }

  Offset _local(PointerEvent e) {
    final box = _bridge.probe?.box();
    return box == null ? e.position : box.globalToLocal(e.position);
  }

  void _down(PointerDownEvent e) {
    final rt = _rt;
    if (rt == null) return;
    rt.pointerEvents++;
    if (_taps.down(e.pointer, DateTime.now(), e.position)) _multiTouch = true;
    final info = _inspect(e);
    _buttonAt[e.pointer] = info.button;
    _onMap[e.pointer] = info.onMap && info.button == null;
    if (_onMap[e.pointer]!) _bridge.globeCamera(user: false);
  }

  void _move(PointerMoveEvent e) {
    if (_rt == null) return;
    _taps.move(e.pointer, e.position);
    if (_onMap[e.pointer] == true) _bridge.globeCamera(user: true);
  }

  void _up(PointerUpEvent e) {
    final rt = _rt;
    if (rt == null) return;
    final tap = _taps.up(
      e.pointer,
      DateTime.now(),
      e.position,
      multiTouchSeen: _multiTouch,
    );
    final button = _buttonAt.remove(e.pointer);
    final onMap = _onMap.remove(e.pointer) ?? false;
    if (_taps.activePointers == 0) _multiTouch = false;
    // Only a drag is a gesture (a tap must not look like a pan when the
    // globe is slowly spinning).
    if (onMap && !tap) _bridge.globeCamera(user: true);
    if (!tap) return;
    if (button != null) {
      if (!ConsentCard.semanticsLabels.contains(button)) {
        Analytics.instance.track(AnalyticsEvents.buttonTap, {'id': button});
      }
    } else if (onMap) {
      _bridge.globeTap(_local(e));
    }
  }

  void _cancel(PointerCancelEvent e) {
    _taps.cancel(e.pointer);
    _buttonAt.remove(e.pointer);
    _onMap.remove(e.pointer);
  }

  void _signal(PointerSignalEvent e) {
    final rt = _rt;
    if (rt == null || e is! PointerScrollEvent) return;
    rt.pointerEvents++;
    final box = _bridge.probe?.box();
    if (box == null) return;
    final local = box.globalToLocal(e.position);
    if (local.dx >= 0 &&
        local.dy >= 0 &&
        local.dx <= box.size.width &&
        local.dy <= box.size.height) {
      _bridge.globeWheel();
    }
  }

  // --------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    // The tree shape never changes (the app below must not be rebuilt when
    // analytics finishes loading); handlers do nothing until the runtime exists.
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _down,
      onPointerMove: _move,
      onPointerUp: _up,
      onPointerCancel: _cancel,
      onPointerSignal: _signal,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          widget.child,
          ValueListenableBuilder<AnalyticsRuntime?>(
            valueListenable: AnalyticsRuntime.current,
            builder: (context, rt, _) {
              if (rt == null) return const SizedBox.shrink();
              return ValueListenableBuilder<ConsentStatus>(
                valueListenable: rt.consent,
                builder: (context, status, _) {
                  if (status != ConsentStatus.unknown) {
                    return const SizedBox.shrink();
                  }
                  return ConsentCard(
                    onShown: () => _shownAt = DateTime.now(),
                    onDecision: (allow) =>
                        allow ? rt.grant(_shownAt) : rt.decline(),
                  );
                },
              );
            },
          ),
        ],
      ),
    );
  }
}
