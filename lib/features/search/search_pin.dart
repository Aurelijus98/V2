import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../core/geo/geo_point.dart';
import '../map/web/aurora_web.dart';
import '../places/my_places.dart';
import '../places/pin_icons.dart';

/// The searched place: where it is, which search it belongs to, and whether
/// the flight there has landed (the pin then drops in).
@immutable
class SearchPinState {
  const SearchPinState(this.point, this.id, {this.dropped = false});

  final GeoPoint point;
  final int id;
  final bool dropped;

  @override
  bool operator ==(Object other) =>
      other is SearchPinState &&
      other.point == point &&
      other.id == id &&
      other.dropped == dropped;

  @override
  int get hashCode => Object.hash(point, id, dropped);
}

/// One pin for the latest search, shared by the search bar (sets and
/// clears it) and the map (draws it). Web: a MapLibre marker pair in
/// web/js/aurora_pin.js. MapLibre Native: [SearchPinMarker] in the map's
/// widget layer. Both stay on the exact coordinate when the map tilts,
/// turns or zooms.
abstract final class SearchPin {
  static final ValueNotifier<SearchPinState?> state =
      ValueNotifier<SearchPinState?>(null);

  /// Longest wait for a landing before the pin drops anyway.
  static const Duration safety = Duration(seconds: 9);

  static int _seq = 0;
  static Timer? _safety;

  /// A new searched place: replaces the old pin, hidden until [land].
  static int show(GeoPoint point) {
    final id = ++_seq;
    _safety?.cancel();
    state.value = SearchPinState(point, id);
    setWebSearchPin(point.latitude, point.longitude);
    _safety = Timer(safety, () => land(id));
    return id;
  }

  /// The flight to search [id] has landed: drop its pin in (a newer search
  /// or a cleared one is left alone).
  static void land(int id) {
    final current = state.value;
    if (current == null || current.id != id || current.dropped) return;
    _safety?.cancel();
    state.value = SearchPinState(current.point, id, dropped: true);
    dropWebSearchPin();
  }

  static void clear() {
    _safety?.cancel();
    state.value = null;
    clearWebSearchPin();
  }
}

/// The pin for MapLibre Native's widget layer: a polished emerald teardrop
/// with a white core, a soft shadow and glow, a bounce drop-in and a gentle
/// pulse ring on the ground. The coordinate sits at [tip].
class SearchPinMarker extends StatefulWidget {
  const SearchPinMarker({super.key, required this.dropped});

  final bool dropped;

  static const Size size = Size(80, 100);
  static const Offset tip = Offset(40, 78);

  /// Places [tip] on the marker's map point (see maplibre's WidgetLayer).
  static Alignment get alignment => Alignment(0, 2 * tip.dy / size.height - 1);

  @override
  State<SearchPinMarker> createState() => _SearchPinMarkerState();
}

class _SearchPinMarkerState extends State<SearchPinMarker>
    with TickerProviderStateMixin {
  late final AnimationController _drop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 950),
  );
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );

  @override
  void initState() {
    super.initState();
    if (widget.dropped) _start();
  }

  @override
  void didUpdateWidget(SearchPinMarker old) {
    super.didUpdateWidget(old);
    if (widget.dropped && !old.dropped) _start();
    if (!widget.dropped && old.dropped) {
      _drop.value = 0;
      _pulse.stop();
    }
  }

  void _start() {
    _drop.forward(from: 0);
    Future<void>.delayed(const Duration(milliseconds: 750), () {
      if (mounted && widget.dropped) _pulse.repeat();
    });
  }

  @override
  void dispose() {
    _drop.dispose();
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        size: SearchPinMarker.size,
        painter: _PinPainter(drop: _drop, pulse: _pulse),
      ),
    );
  }
}

/// Colours of a teardrop pin: light top, body, deep bottom.
typedef PinColors = ({Color top, Color mid, Color deep});

/// The search pin (emerald accent), a private pin (obsidian monochrome) and the car (blue).
const PinColors searchPinColors = (
  top: Color(0xFF5BF0A8),
  mid: Color(0xFF19CC74),
  deep: Color(0xFF0B8F50),
);
const PinColors privatePinColors = (
  top: Color(0xFF2E333A),
  mid: Color(0xFF1B1E23),
  deep: Color(0xFF0E1013),
);
const PinColors carPinColors = (
  top: Color(0xFF9CCBFF),
  mid: Color(0xFF3D8BFF),
  deep: Color(0xFF1557C0),
);

/// A saved place's pin (no bounce, no pulse), showing the chosen monochrome
/// icon inside the teardrop head and an optional compact title pill beneath.
class SavedPinMarker extends StatelessWidget {
  const SavedPinMarker({
    super.key,
    required this.car,
    this.icon = PinIcon.pin,
    this.title,
  });

  final bool car;
  final PinIcon icon;
  final String? title;

  static const Size size = Size(148, 108);
  static const Offset tip = Offset(74, 78);
  static const double _scale = 0.86;

  /// Places [tip] on the marker's map point (see maplibre's WidgetLayer).
  static Alignment get alignment => Alignment(0, 2 * tip.dy / size.height - 1);

  @override
  Widget build(BuildContext context) {
    final label = title?.trim();
    final customIcon = !car && icon != PinIcon.pin;
    // Head center of the teardrop scaled by _scale above [tip].
    final headCenterY = tip.dy - 34.5 * _scale;
    return RepaintBoundary(
      child: SizedBox(
        width: size.width,
        height: size.height,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.topCenter,
          children: [
            CustomPaint(
              size: size,
              painter: _PinPainter(
                drop: const AlwaysStoppedAnimation<double>(1),
                pulse: const AlwaysStoppedAnimation<double>(0),
                colors: car ? carPinColors : privatePinColors,
                car: car,
                darkCore: !car,
                hideCenterDot: customIcon,
                scale: _scale,
                tip: tip,
              ),
            ),
            if (customIcon)
              Positioned(
                top: headCenterY - 8,
                child: Icon(
                  pinIconData(icon),
                  size: 16,
                  color: const Color(0xFFF5F5F4),
                ),
              ),
            if (label != null && label.isNotEmpty)
              Positioned(
                top: tip.dy + 4,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 136),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xE6121417),
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(
                        color: const Color(0x29FFFFFF),
                        width: 1,
                        strokeAlign: BorderSide.strokeAlignInside,
                      ),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x73000000),
                          blurRadius: 8,
                          offset: Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          height: 1.25,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFFF5F5F4),
                          decoration: TextDecoration.none,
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

class _PinPainter extends CustomPainter {
  _PinPainter({
    required this.drop,
    required this.pulse,
    this.colors = searchPinColors,
    this.car = false,
    this.darkCore = false,
    this.hideCenterDot = false,
    this.scale = 1,
    this.tip = SearchPinMarker.tip,
  }) : super(repaint: Listenable.merge([drop, pulse]));

  final Animation<double> drop;
  final Animation<double> pulse;
  final PinColors colors;
  final bool car;
  final bool darkCore;
  final bool hideCenterDot;
  final double scale;
  final Offset tip;

  /// Height offset (up is negative) and squash of the bounce at time [t].
  static (double, double, double) _bounce(double t) {
    // Keyframes matching aurora_pin.js: fall, squash, two small hops.
    const keys = <(double, double, double, double)>[
      (0.00, -90, 0.92, 0.92),
      (0.46, 0, 1.08, 0.88),
      (0.62, -14, 0.97, 1.04),
      (0.78, 0, 1.03, 0.97),
      (0.89, -3, 1, 1),
      (1.00, 0, 1, 1),
    ];
    for (var i = 1; i < keys.length; i++) {
      final (t1, y1, sx1, sy1) = keys[i];
      if (t <= t1) {
        final (t0, y0, sx0, sy0) = keys[i - 1];
        final u = Curves.easeInOut.transform(
          ((t - t0) / (t1 - t0)).clamp(0, 1),
        );
        return (
          y0 + (y1 - y0) * u,
          sx0 + (sx1 - sx0) * u,
          sy0 + (sy1 - sy0) * u,
        );
      }
    }
    return (0, 1, 1);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final t = drop.value;
    if (t <= 0) return;
    final tip = this.tip;
    final appear = (t / 0.14).clamp(0.0, 1.0);

    // Pulse ring on the ground (an ellipse: the ground seen at an angle).
    final p = pulse.value;
    final pulsing = pulse is AnimationController
        ? (pulse as AnimationController).isAnimating
        : false;
    if (pulsing && p > 0) {
      final r = 36 * (0.18 + 0.82 * Curves.easeOutCubic.transform(p));
      final a = p < 0.7 ? 0.95 - 0.7 * p / 0.7 : 0.25 * (1 - (p - 0.7) / 0.3);
      final rect = Rect.fromCenter(center: tip, width: 2 * r, height: 0.9 * r);
      canvas.drawOval(
        rect,
        Paint()
          ..color = colors.mid.withValues(alpha: 0.22 * a)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
      );
      canvas.drawOval(
        rect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = const Color(0xFF6EE7B7).withValues(alpha: a),
      );
    }

    final (dy, sx, sy) = _bounce(t);
    // Contact shadow: grows as the pin lands.
    final land = (1 - (-dy / 90)).clamp(0.0, 1.0);
    canvas.drawOval(
      Rect.fromCenter(center: tip, width: 26 * (0.3 + 0.7 * land), height: 9),
      Paint()
        ..color = const Color(0xFF000000).withValues(alpha: 0.42 * land)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.5),
    );

    canvas.save();
    canvas.translate(tip.dx, tip.dy + dy);
    canvas.scale(sx * scale, sy * scale);
    // Teardrop 40 x 56 with its tip at the origin.
    final body = Path()
      ..moveTo(0, 0)
      ..cubicTo(0, 0, -17, -20.5, -17, -34.5)
      ..arcToPoint(const Offset(17, -34.5), radius: const Radius.circular(17))
      ..cubicTo(17, -20.5, 0, 0, 0, 0)
      ..close();
    // Glow and drop shadow.
    canvas.drawPath(
      body.shift(const Offset(0, 4)),
      Paint()
        ..color = const Color(0xFF000000).withValues(alpha: 0.35 * appear)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
    );
    canvas.drawPath(
      body,
      Paint()
        ..color = colors.mid.withValues(alpha: 0.5 * appear)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );
    final bounds = body.getBounds();
    canvas.drawPath(
      body,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: const Alignment(0.35, 1),
          colors: [
            colors.top.withValues(alpha: appear),
            colors.mid.withValues(alpha: appear),
            colors.deep.withValues(alpha: appear),
          ],
          stops: const [0, 0.55, 1],
        ).createShader(bounds),
    );
    canvas.drawPath(
      body,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..color = const Color(0xFFFFFFFF).withValues(alpha: 0.92 * appear),
    );
    if (darkCore) {
      if (!hideCenterDot) {
        canvas.drawCircle(
          const Offset(0, -34.5),
          5.6,
          Paint()..color = const Color(0xFF1FC774).withValues(alpha: appear),
        );
        canvas.drawCircle(
          const Offset(0, -34.5),
          2.2,
          Paint()..color = const Color(0xFF08140E).withValues(alpha: appear),
        );
      }
    } else {
      canvas.drawCircle(
        const Offset(0, -34.5),
        car ? 8.6 : 6.6,
        Paint()..color = const Color(0xFFFFFFFF).withValues(alpha: appear),
      );
      if (car) {
        _paintCar(canvas, colors.deep.withValues(alpha: appear));
      } else {
        canvas.drawCircle(
          const Offset(0, -34.5),
          3.1,
          Paint()..color = colors.deep.withValues(alpha: appear),
        );
      }
    }
    // Soft highlight on the upper left.
    canvas.drawCircle(
      const Offset(-6, -42),
      7,
      Paint()
        ..color = const Color(0xFFFFFFFF).withValues(
          alpha: (darkCore ? 0.10 : 0.22) * appear,
        )
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
    canvas.restore();
  }

  /// A small car seen from the side, centred in the white core.
  static void _paintCar(Canvas canvas, Color color) {
    final paint = Paint()..color = color;
    final body = RRect.fromRectAndRadius(
      const Rect.fromLTWH(-6.8, -36.4, 13.6, 4.6),
      const Radius.circular(1.2),
    );
    canvas.drawRRect(body, paint);
    final roof = Path()
      ..moveTo(-4.6, -36.2)
      ..lineTo(-3.2, -39.6)
      ..lineTo(3.2, -39.6)
      ..lineTo(4.6, -36.2)
      ..close();
    canvas.drawPath(roof, paint);
    canvas.drawCircle(const Offset(-3.9, -31.6), 1.5, paint);
    canvas.drawCircle(const Offset(3.9, -31.6), 1.5, paint);
  }

  @override
  bool shouldRepaint(_PinPainter old) =>
      old.colors != colors ||
      old.car != car ||
      old.darkCore != darkCore ||
      old.hideCenterDot != hideCenterDot ||
      old.scale != scale ||
      old.tip != tip;
}

/// Distance in km between two points (great circle).
double searchDistanceKm(GeoPoint a, GeoPoint b) =>
    a.angularDistanceTo(b) * math.pi / 180 * 6371.0;
