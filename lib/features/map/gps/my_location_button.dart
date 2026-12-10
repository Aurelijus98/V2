import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/ui/app_icons.dart';
import '../../../core/ui/aurora_snack.dart';
import '../../../core/ui/glass_controls.dart';
import '../../home/aurora_strings.dart';
import '../../timeline/timeline_controller.dart';
import 'location_service.dart';

/// My Location button: flies straight to the device's precise position
/// (geolocator) and follows it with the compass heading (flutter_compass).
/// One tap starts GPS and follows the user (filled emerald). Panned away,
/// the button shows an emerald icon only and a tap re-centres; tapped while
/// centred, GPS turns off (grey, puck gone). See [MyLocationMode].
///
/// When [embedded] is true, renders cleanly inside the search pill beside the
/// microphone instead of as a separate floating glass circle.
class MyLocationButton extends ConsumerStatefulWidget {
  const MyLocationButton({
    super.key,
    this.embedded = false,
    this.grouped = false,
  });

  final bool embedded;

  /// One button inside a [GlassGroup] (the PC's map controls): no surface of
  /// its own.
  final bool grouped;

  static final ValueNotifier<bool> _notFollowing = ValueNotifier<bool>(false);

  @override
  ConsumerState<MyLocationButton> createState() => _MyLocationButtonState();
}

class _MyLocationButtonState extends ConsumerState<MyLocationButton>
    with SingleTickerProviderStateMixin {
  static const Color _emerald = AppIcon.active;
  bool _hover = false;

  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  void _syncPulse(bool locating) {
    if (locating) {
      if (!_pulse.isAnimating) _pulse.repeat(reverse: true);
    } else if (_pulse.isAnimating) {
      _pulse.stop();
      _pulse.value = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(locationServiceProvider);
    _syncPulse(state.locating);
    // Rebuild when a scene attaches so the live follow listenable is picked up.
    ref.watch(timelineControllerProvider.select((s) => s.cameraReady));
    final following =
        ref.read(timelineControllerProvider.notifier).followingUser ??
        MyLocationButton._notFollowing;

    ref.listen<String?>(locationServiceProvider.select((s) => s.error), (
      _,
      error,
    ) {
      if (error == null || !context.mounted) return;
      ref.read(locationServiceProvider.notifier).clearError();
      AuroraSnack.show(context, error, icon: LucideIcons.mapPinOff);
    });

    return ValueListenableBuilder<bool>(
      valueListenable: following,
      builder: (context, isFollowing, _) {
        final mode = state.mode(following: isFollowing);
        final active = mode == MyLocationMode.centered;
        final lit = active || mode == MyLocationMode.away;
        final tooltip = state.locating
            ? AuroraStrings.locating
            : active
            ? AuroraStrings.stopLocation
            : AuroraStrings.myLocation;

        void onTap() {
          if (state.locating) return;
          if (!kIsWeb) HapticFeedback.selectionClick();
          ref.read(locationServiceProvider.notifier).tap();
        }

        // Always keep the locateFixed crosshair icon (never swap it out for a
        // spinner): while acquiring GPS, pulse it smoothly in emerald.
        final iconChild = state.locating
            ? AnimatedBuilder(
                animation: _pulse,
                builder: (context, _) {
                  final alpha = (0.45 + 0.55 * _pulse.value).clamp(0.0, 1.0);
                  return Icon(
                    LucideIcons.locateFixed,
                    size: AppIcon.small,
                    color: _emerald.withValues(alpha: alpha),
                  );
                },
              )
            : Icon(
                LucideIcons.locateFixed,
                size: AppIcon.small,
                color: lit ? _emerald : AppIcon.idle,
              );

        if (widget.embedded) {
          final bg = active
              ? _emerald.withValues(alpha: 0.16)
              : (_hover ? const Color(0x1CFFFFFF) : Colors.transparent);
          return Semantics(
            button: true,
            label: AuroraStrings.myLocation,
            child: Tooltip(
              message: tooltip,
              child: MouseRegion(
                cursor: state.locating
                    ? SystemMouseCursors.basic
                    : SystemMouseCursors.click,
                onEnter: (_) => setState(() => _hover = true),
                onExit: (_) => setState(() => _hover = false),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: state.locating ? null : onTap,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: bg,
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: iconChild,
                  ),
                ),
              ),
            ),
          );
        }

        if (widget.grouped) {
          return GlassGroupItem(
            tooltip: tooltip,
            onTap: state.locating ? null : onTap,
            child: iconChild,
          );
        }

        return Semantics(
          button: true,
          label: AuroraStrings.myLocation,
          child: Tooltip(
            message: tooltip,
            child: GlassSurface(
              radius: kGlassButton / 2,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: state.locating ? null : onTap,
                child: SizedBox.square(
                  dimension: kGlassButton,
                  child: Center(child: iconChild),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
