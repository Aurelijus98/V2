import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/ui/glass_controls.dart';
import '../../home/aurora_strings.dart';
import '../../timeline/timeline_controller.dart';
import 'location_service.dart';

/// My Location button: flies straight to the device's precise position
/// (geolocator) and follows it with the compass heading (flutter_compass).
/// Lit in VeroMaps emerald while Follow Mode is on; a manual map drag turns it
/// off, tapping again recenters on the puck.
///
/// When [embedded] is true, renders cleanly inside the search pill beside the
/// microphone instead of as a separate floating glass circle.
class MyLocationButton extends ConsumerStatefulWidget {
  const MyLocationButton({super.key, this.embedded = false});

  final bool embedded;

  static final ValueNotifier<bool> _notFollowing = ValueNotifier<bool>(false);

  @override
  ConsumerState<MyLocationButton> createState() => _MyLocationButtonState();
}

class _MyLocationButtonState extends ConsumerState<MyLocationButton> {
  static const Color _emerald = Color(0xFF19CC74);
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(locationServiceProvider);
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error),
          backgroundColor: const Color(0xF011161E),
          behavior: SnackBarBehavior.floating,
          width: 320,
        ),
      );
    });

    return ValueListenableBuilder<bool>(
      valueListenable: following,
      builder: (context, isFollowing, _) {
        final active = isFollowing && !state.locating;
        final tooltip = state.locating
            ? AuroraStrings.locating
            : AuroraStrings.myLocation;

        void onTap() {
          if (state.locating) return;
          if (!kIsWeb) HapticFeedback.selectionClick();
          ref.read(locationServiceProvider.notifier).locate();
        }

        final iconChild = state.locating
            ? SizedBox.square(
                dimension: widget.embedded ? 15 : 17,
                child: const CircularProgressIndicator(
                  strokeWidth: 1.6,
                  color: _emerald,
                ),
              )
            : Icon(
                Icons.my_location_rounded,
                size: widget.embedded ? 17.5 : 19,
                color: active
                    ? _emerald
                    : (widget.embedded
                        ? const Color(0xB8D5DCE6)
                        : const Color(0xE6F5F7FA)),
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

        return Semantics(
          button: true,
          label: AuroraStrings.myLocation,
          child: Tooltip(
            message: tooltip,
            child: GlassSurface(
              radius: 21,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: state.locating ? null : onTap,
                child: SizedBox.square(
                  dimension: 42,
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
