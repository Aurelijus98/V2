import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import 'app_icons.dart';

/// The surface of the small map controls: a flat, near-opaque dark fill, a
/// crisp 1 px rim and a hard 1 px dark outline for contrast over the map. No
/// gradient, no blurred shadow and no backdrop blur: those are rasterised at
/// a lower resolution (they look blocky on some phones and web builds) and the
/// blur costs whole frames over the web's map. Flat shapes stay sharp at any
/// device pixel ratio.
class GlassSurface extends StatelessWidget {
  const GlassSurface({super.key, required this.child, required this.radius});

  final Widget child;
  final double radius;

  /// The surface fill (also the sidebar's family of darks).
  static const Color fill = AppColors.neutral;

  /// Crisp 1 px hairline rim (drawn inside the shape to avoid subpixel blur).
  static const Color rim = Color(0x1CFFFFFF);

  @override
  Widget build(BuildContext context) {
    final shape = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: shape,
        boxShadow: const [
          // A hard outline, not a blur.
          BoxShadow(color: Color(0x66000000), spreadRadius: 1),
        ],
      ),
      child: ClipRRect(
        borderRadius: shape,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: shape,
            color: fill,
            border: Border.all(
              color: rim,
              width: 1,
              strokeAlign: BorderSide.strokeAlignInside,
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// The size of every round map button and of the groups' columns.
const double kGlassButton = 44;

/// Several map buttons in ONE rounded container, separated by hairlines.
/// Children are [GlassGroupItem]s (or anything 44 px wide).
class GlassGroup extends StatelessWidget {
  const GlassGroup({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      radius: kGlassButton / 2,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              Container(width: 22, height: 1, color: const Color(0x1FFFFFFF)),
            children[i],
          ],
        ],
      ),
    );
  }
}

/// One button of a [GlassGroup]: a [kGlassButton] square with a centred icon
/// (or [child]), a highlight on hover and a press effect.
class GlassGroupItem extends StatelessWidget {
  const GlassGroupItem({
    super.key,
    this.icon,
    this.child,
    required this.tooltip,
    required this.onTap,
  }) : assert(icon != null || child != null);

  final IconData? icon;
  final Widget? child;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: tooltip,
      child: Tooltip(
        message: tooltip,
        child: _GlassHit(
          size: const Size.square(kGlassButton),
          onTap: onTap == null
              ? null
              : () {
                  HapticFeedback.selectionClick();
                  onTap!();
                },
          child: child ?? Icon(icon, size: AppIcon.small, color: AppIcon.idle),
        ),
      ),
    );
  }
}

/// A press target inside glass: a soft highlight on hover, a brighter one
/// and a slight shrink while pressed.
class _GlassHit extends StatefulWidget {
  const _GlassHit({
    required this.child,
    required this.size,
    this.onTap,
    this.onDown,
    this.onUp,
    this.onCancel,
  });

  final Widget child;
  final Size size;
  final VoidCallback? onTap;
  final VoidCallback? onDown;
  final VoidCallback? onUp;
  final VoidCallback? onCancel;

  @override
  State<_GlassHit> createState() => _GlassHitState();
}

class _GlassHitState extends State<_GlassHit> {
  bool _hover = false;
  bool _pressed = false;

  /// Where the press went down: a finger that travels further than a tap
  /// (a drag that happened to start on the button) is not a tap.
  Offset? _downAt;

  void _release({required bool inside}) {
    if (!_pressed) return;
    setState(() => _pressed = false);
    if (inside) {
      widget.onUp?.call();
      widget.onTap?.call();
    } else {
      widget.onCancel?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final fill = _pressed
        ? const Color(0x2EFFFFFF)
        : _hover
        ? const Color(0x17FFFFFF)
        : const Color(0x00FFFFFF);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) {
        setState(() => _hover = false);
        _release(inside: false);
      },
      child: Listener(
        onPointerDown: (event) {
          _downAt = event.position;
          setState(() => _pressed = true);
          widget.onDown?.call();
        },
        onPointerMove: (event) {
          final from = _downAt;
          if (!_pressed || from == null) return;
          final slop = event.kind == PointerDeviceKind.mouse ? 8 : 18;
          final outside = !(Offset.zero & widget.size).contains(
            event.localPosition,
          );
          if (outside || (event.position - from).distance > slop) {
            _release(inside: false);
          }
        },
        onPointerUp: (event) => _release(
          inside: (Offset.zero & widget.size).contains(event.localPosition),
        ),
        onPointerCancel: (_) => _release(inside: false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
          width: widget.size.width,
          height: widget.size.height,
          color: fill,
          alignment: Alignment.center,
          child: AnimatedScale(
            scale: _pressed ? 0.86 : 1,
            duration: const Duration(milliseconds: 120),
            curve: Curves.easeOut,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// Small round glass button (globe, info).
class GlassCircleButton extends StatelessWidget {
  const GlassCircleButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.size = kGlassButton,
    this.iconSize = AppIcon.small,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: tooltip,
      child: Tooltip(
        message: tooltip,
        child: GlassSurface(
          radius: size / 2,
          child: _GlassHit(
            size: Size.square(size),
            onTap: () {
              HapticFeedback.selectionClick();
              onTap();
            },
            child: Icon(icon, size: iconSize, color: AppIcon.idle),
          ),
        ),
      ),
    );
  }
}

/// Vertical glass pill: `+` on top, a hairline, `−` below. A click is one
/// eased zoom step; holding zooms continuously until released, then glides.
class GlassZoomPill extends StatefulWidget {
  const GlassZoomPill({
    super.key,
    required this.onStep,
    required this.onHold,
    required this.zoomInLabel,
    required this.zoomOutLabel,
  });

  /// One eased step: +1 or −1.
  final ValueChanged<int> onStep;

  /// Continuous zoom direction while held (+1 / −1), 0 when let go.
  final ValueChanged<int> onHold;

  final String zoomInLabel;
  final String zoomOutLabel;

  @override
  State<GlassZoomPill> createState() => _GlassZoomPillState();
}

class _GlassZoomPillState extends State<GlassZoomPill> {
  static const Duration _holdAfter = Duration(milliseconds: 260);
  static const double _width = kGlassButton;

  Timer? _timer;
  int _holding = 0;

  void _down(int sign) {
    _timer?.cancel();
    HapticFeedback.selectionClick();
    _timer = Timer(_holdAfter, () {
      _holding = sign;
      widget.onHold(sign);
    });
  }

  void _up(int sign) {
    _timer?.cancel();
    if (_holding != 0) {
      _holding = 0;
      widget.onHold(0);
    } else {
      widget.onStep(sign);
    }
  }

  void _cancel() {
    _timer?.cancel();
    if (_holding != 0) {
      _holding = 0;
      widget.onHold(0);
    }
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }

  Widget _half(int sign, IconData icon, String label) => Semantics(
    button: true,
    label: label,
    child: Tooltip(
      message: label,
      waitDuration: const Duration(milliseconds: 600),
      child: _GlassHit(
        size: const Size(_width, 44),
        onDown: () => _down(sign),
        onUp: () => _up(sign),
        onCancel: _cancel,
        child: Icon(icon, size: AppIcon.small, color: AppIcon.idle),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      radius: _width / 2,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _half(1, LucideIcons.plus, widget.zoomInLabel),
          Container(width: 20, height: 1, color: const Color(0x1CFFFFFF)),
          _half(-1, LucideIcons.minus, widget.zoomOutLabel),
        ],
      ),
    );
  }
}

/// A single glass pill button (icon + label) that flips between two modes
/// on every tap. The icon and label always show the ACTIVE mode; the tooltip
/// says what a tap will switch to.
class GlassToggleButton extends StatefulWidget {
  const GlassToggleButton({
    super.key,
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final VoidCallback onTap;

  static const double height = 38;

  @override
  State<GlassToggleButton> createState() => _GlassToggleButtonState();
}

class _GlassToggleButtonState extends State<GlassToggleButton> {
  bool _hover = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final fill = _pressed
        ? const Color(0x2EFFFFFF)
        : _hover
        ? const Color(0x17FFFFFF)
        : const Color(0x00FFFFFF);
    const ink = Color(0xFFF5F7FA);
    return Semantics(
      button: true,
      label: widget.tooltip,
      child: Tooltip(
        message: widget.tooltip,
        child: GlassSurface(
          radius: GlassToggleButton.height / 2,
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              onEnter: (_) => setState(() => _hover = true),
              onExit: (_) => setState(() {
                _hover = false;
                _pressed = false;
              }),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (_) => setState(() => _pressed = true),
                onTapCancel: () => setState(() => _pressed = false),
                onTapUp: (_) => setState(() => _pressed = false),
                onTap: () {
                  HapticFeedback.selectionClick();
                  widget.onTap();
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  curve: Curves.easeOut,
                  height: GlassToggleButton.height - 6,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: fill,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: const Color(0x29FFFFFF),
                      width: 0.8,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(widget.icon, size: 15, color: ink),
                      const SizedBox(width: 6),
                      Text(
                        widget.label,
                        style: const TextStyle(
                          color: ink,
                          fontSize: 12.5,
                          height: 1,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
