import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/physics.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';

import '../theme/app_theme.dart';
import 'layout.dart';

/// A bottom sheet that follows the finger down and closes when swiped down
/// far or fast enough, or springs back. The drag can start on any part that
/// does not scroll (the handle, the header) and, inside a scroll view, once
/// its content is at the top: there a downward pull moves the sheet instead
/// of overscrolling. Scroll views inside should use [physics].
class SwipeDismissSheet extends StatefulWidget {
  const SwipeDismissSheet({
    super.key,
    required this.child,
    required this.onDismiss,
    this.open = true,
  });

  final Widget child;

  /// Called once the sheet has slid off the screen.
  final VoidCallback onDismiss;

  /// The sheet is out; turning true again puts it back in place.
  final bool open;

  /// Scroll physics for content inside: clamped (the pull at the top goes
  /// to the sheet) and always draggable, even when the content fits.
  static const ScrollPhysics physics = AlwaysScrollableScrollPhysics(
    parent: ClampingScrollPhysics(),
  );

  @override
  State<SwipeDismissSheet> createState() => _SwipeDismissSheetState();
}

class _SwipeDismissSheetState extends State<SwipeDismissSheet>
    with SingleTickerProviderStateMixin {
  late final AnimationController _offset = AnimationController.unbounded(
    vsync: this,
  );
  bool _dismissing = false;

  static const SpringDescription _spring = SpringDescription(
    mass: 1,
    stiffness: 520,
    damping: 34,
  );

  @override
  void didUpdateWidget(SwipeDismissSheet old) {
    super.didUpdateWidget(old);
    if (widget.open && !old.open) {
      _offset.stop();
      _offset.value = 0;
      _dismissing = false;
    }
  }

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  double get _height => context.size?.height ?? 400;

  void _dragBy(double delta) {
    if (_dismissing) return;
    _offset.stop();
    _offset.value = math.max(0, _offset.value + delta);
  }

  void _release(double velocity) {
    if (_dismissing) return;
    if (_offset.value <= 0) return;
    final h = _height;
    if (_offset.value > h * 0.28 || velocity > 700) {
      _dismissing = true;
      final distance = h + 48 - _offset.value;
      final speed = math.max(velocity, 1400.0);
      _offset
          .animateTo(
            h + 48,
            duration: Duration(
              milliseconds: (1000 * distance / speed).clamp(120, 320).round(),
            ),
            curve: Curves.easeOutCubic,
          )
          .whenCompleteOrCancel(() {
            if (mounted) widget.onDismiss();
          });
    } else {
      _offset.animateWith(
        SpringSimulation(_spring, _offset.value, 0, -velocity / 1000)
          ..tolerance = const Tolerance(distance: 0.5, velocity: 5),
      );
    }
  }

  bool _onScroll(ScrollNotification n) {
    if (n.metrics.axis != Axis.vertical) return false;
    if (n is OverscrollNotification &&
        n.dragDetails != null &&
        n.overscroll < 0) {
      _dragBy(-n.overscroll);
    } else if (n is ScrollUpdateNotification &&
        n.dragDetails != null &&
        _offset.value > 0 &&
        (n.scrollDelta ?? 0) > 0) {
      // Pulling back up while the sheet is lowered: raise the sheet first.
      _dragBy(-(n.scrollDelta ?? 0));
    } else if (n is ScrollEndNotification && _offset.value > 0) {
      _release(n.dragDetails?.velocity.pixelsPerSecond.dy ?? 0);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _offset,
      builder: (context, child) =>
          Transform.translate(offset: Offset(0, _offset.value), child: child),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragUpdate: (d) => _dragBy(d.delta.dy),
        onVerticalDragEnd: (d) => _release(d.velocity.pixelsPerSecond.dy),
        onVerticalDragCancel: () => _release(0),
        child: NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: widget.child,
        ),
      ),
    );
  }
}

/// The sheets' drag handle.
class SheetHandle extends StatelessWidget {
  const SheetHandle({super.key});

  @override
  Widget build(BuildContext context) {
    // A side panel is not dragged: no handle, just the top spacing.
    if (SidePanelScope.of(context)) return const SizedBox(height: 18);
    return Center(
      child: Container(
        width: 38,
        height: 4.5,
        margin: const EdgeInsets.only(top: 10, bottom: 8),
        decoration: BoxDecoration(
          color: const Color(0x66F5F7FA),
          borderRadius: BorderRadius.circular(3),
        ),
      ),
    );
  }
}

/// Marks content shown in a right side panel (wide layout) rather than a
/// bottom sheet.
class SidePanelScope extends InheritedWidget {
  const SidePanelScope({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SidePanelScope>() != null;

  @override
  bool updateShouldNotify(SidePanelScope oldWidget) => false;
}

/// Opens [builder]'s sheet: on phones from the bottom over a dimmed map
/// (swipe it down, tap outside or press back to close); on wide screens
/// ([AppLayout.wideFrom] and up) as a right side panel over the map. On the
/// web the whole screen catches pointers so nothing falls through to the
/// map underneath.
Future<T?> showAuroraSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
}) {
  if (AppLayout.isWide(context)) {
    return _showSidePanel<T>(context, builder: builder);
  }
  return showGeneralDialog<T>(
    context: context,
    // The page catches outside taps itself; this enables Esc (DismissIntent).
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: const Color(0x8C000000),
    transitionDuration: const Duration(milliseconds: 300),
    pageBuilder: (context, _, _) {
      final media = MediaQuery.of(context);
      final width = math.min(media.size.width, 520.0);
      final sheet = SafeArea(
        top: false,
        child: Padding(
          // Above the on-screen keyboard when a field in the sheet has it.
          padding: EdgeInsets.fromLTRB(8, 0, 8, 8 + media.viewInsets.bottom),
          child: SizedBox(
            width: width - 16,
            child: SwipeDismissSheet(
              onDismiss: () => Navigator.of(context).maybePop(),
              child: Material(
                type: MaterialType.transparency,
                child: Builder(builder: builder),
              ),
            ),
          ),
        ),
      );
      final page = Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.of(context).maybePop(),
            ),
          ),
          Align(alignment: Alignment.bottomCenter, child: sheet),
        ],
      );
      return kIsWeb ? PointerInterceptor(child: page) : page;
    },
    transitionBuilder: (context, animation, _, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 1),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      );
    },
  );
}

/// The look of a sheet card: dark, rounded, with a light border.
class SheetCard extends StatelessWidget {
  const SheetCard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [AppColors.neutral, AppColors.neutral],
        ),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0x33FFFFFF), width: 0.9),
        boxShadow: const [
          BoxShadow(
            color: Color(0x99000000),
            blurRadius: 30,
            spreadRadius: -6,
            offset: Offset(0, 12),
          ),
        ],
      ),
      child: child,
    );
  }
}

/// The wide-screen form of [showAuroraSheet]: a panel on the right, the
/// height of the screen, the map still visible beside it.
Future<T?> _showSidePanel<T>(
  BuildContext context, {
  required WidgetBuilder builder,
}) {
  return showGeneralDialog<T>(
    context: context,
    // The page catches outside taps itself; this enables Esc (DismissIntent).
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: const Color(0x33000000),
    transitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (context, _, _) {
      final media = MediaQuery.of(context);
      final panel = Padding(
        padding: EdgeInsets.fromLTRB(
          0,
          media.padding.top + 12,
          media.padding.right + 12,
          media.padding.bottom + 12 + media.viewInsets.bottom,
        ),
        child: SizedBox(
          key: const Key('side-panel'),
          width: AppLayout.sidePanel,
          child: SidePanelScope(
            child: Material(
              type: MaterialType.transparency,
              // A full-height panel; its content starts at the top.
              child: LayoutBuilder(
                builder: (context, box) => ConstrainedBox(
                  constraints: BoxConstraints(minHeight: box.maxHeight),
                  child: Builder(builder: builder),
                ),
              ),
            ),
          ),
        ),
      );
      final page = Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.of(context).maybePop(),
            ),
          ),
          Align(alignment: Alignment.topRight, child: panel),
        ],
      );
      return kIsWeb ? PointerInterceptor(child: page) : page;
    },
    transitionBuilder: (context, animation, _, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0.12, 0),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        ),
      );
    },
  );
}
