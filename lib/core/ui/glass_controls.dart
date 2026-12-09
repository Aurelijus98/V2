import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Dark glass for the small map controls: a translucent dark gradient, a
/// hairline rim and a soft drop shadow. No backdrop blur: over the web's
/// map and HTML overlays it costs whole frames (the app stopped answering).
class GlassSurface extends StatelessWidget {
  const GlassSurface({super.key, required this.child, required this.radius});

  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final shape = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: shape,
        boxShadow: const [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 18,
            spreadRadius: -4,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: shape,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: shape,
            gradient: const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xCC1B212C), Color(0xDB0A0D13)],
            ),
            border: Border.all(color: const Color(0x30FFFFFF), width: 0.8),
          ),
          child: child,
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
        onPointerDown: (_) {
          setState(() => _pressed = true);
          widget.onDown?.call();
        },
        onPointerUp: (_) => _release(inside: true),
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
    this.size = 40,
    this.iconSize = 19,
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
            child: Icon(icon, size: iconSize, color: const Color(0xE6F5F7FA)),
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
  static const double _width = 42;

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
        child: Icon(icon, size: 21, color: const Color(0xF2F5F7FA)),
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
          _half(1, Icons.add_rounded, widget.zoomInLabel),
          Container(width: 20, height: 0.8, color: const Color(0x33FFFFFF)),
          _half(-1, Icons.remove_rounded, widget.zoomOutLabel),
        ],
      ),
    );
  }
}

/// One choice of a [GlassSegmentedToggle].
typedef GlassSegment<T> = ({T value, String label, IconData icon});

/// A compact glass pill of two or three choices, the chosen one lit.
class GlassSegmentedToggle<T> extends StatelessWidget {
  const GlassSegmentedToggle({
    super.key,
    required this.value,
    required this.segments,
    required this.onChanged,
    this.semanticLabel,
  });

  final T value;
  final List<GlassSegment<T>> segments;
  final ValueChanged<T> onChanged;
  final String? semanticLabel;

  static const double height = 38;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: semanticLabel,
      child: GlassSurface(
        radius: height / 2,
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final s in segments)
                _GlassSegmentButton(
                  label: s.label,
                  icon: s.icon,
                  selected: s.value == value,
                  onTap: () {
                    if (s.value == value) return;
                    HapticFeedback.selectionClick();
                    onChanged(s.value);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GlassSegmentButton extends StatefulWidget {
  const _GlassSegmentButton({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_GlassSegmentButton> createState() => _GlassSegmentButtonState();
}

class _GlassSegmentButtonState extends State<_GlassSegmentButton> {
  bool _hover = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    final fill = selected
        ? const Color(0x33FFFFFF)
        : _pressed
        ? const Color(0x24FFFFFF)
        : _hover
        ? const Color(0x14FFFFFF)
        : const Color(0x00FFFFFF);
    final ink = selected ? const Color(0xFFF5F7FA) : const Color(0xB3D5DCE6);
    return Semantics(
      button: true,
      selected: selected,
      label: widget.label,
      excludeSemantics: true,
      child: MouseRegion(
        cursor: selected ? MouseCursor.defer : SystemMouseCursors.click,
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
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            height: GlassSegmentedToggle.height - 6,
            padding: const EdgeInsets.symmetric(horizontal: 11),
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: selected
                    ? const Color(0x29FFFFFF)
                    : const Color(0x00FFFFFF),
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
                  style: TextStyle(
                    color: ink,
                    fontSize: 12.5,
                    height: 1,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    letterSpacing: 0.2,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
