import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/ui/glass_controls.dart';
import '../../home/aurora_strings.dart';
import '../../timeline/timeline_controller.dart';
import 'location_service.dart';

/// Round glass My Location button beside the search bar: flies straight to
/// the device's precise position (geolocator) and follows it with the
/// compass heading (flutter_compass). Lit while Follow Mode is on; a manual
/// map drag turns it off, tapping again recenters on the puck.
class MyLocationButton extends ConsumerWidget {
  const MyLocationButton({super.key});

  static final ValueNotifier<bool> _notFollowing = ValueNotifier<bool>(false);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(locationServiceProvider);
    // Rebuild when a scene attaches so the live follow listenable is picked up.
    ref.watch(timelineControllerProvider.select((s) => s.cameraReady));
    final following =
        ref.read(timelineControllerProvider.notifier).followingUser ??
        _notFollowing;

    ref.listen<String?>(locationServiceProvider.select((s) => s.error), (
      _,
      error,
    ) {
      if (error == null || !context.mounted) return;
      ref.read(locationServiceProvider.notifier).clearError();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error),
          backgroundColor: const Color(0xF01B212C),
          behavior: SnackBarBehavior.floating,
          width: 320,
        ),
      );
    });

    return ValueListenableBuilder<bool>(
      valueListenable: following,
      builder: (context, isFollowing, _) {
        final active = isFollowing && !state.locating;
        return Semantics(
          button: true,
          label: AuroraStrings.myLocation,
          child: Tooltip(
            message: state.locating
                ? AuroraStrings.locating
                : AuroraStrings.myLocation,
            child: GlassSurface(
              radius: 21,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: state.locating
                    ? null
                    : () {
                        HapticFeedback.selectionClick();
                        ref.read(locationServiceProvider.notifier).locate();
                      },
                child: SizedBox.square(
                  dimension: 42,
                  child: Center(
                    child: state.locating
                        ? const SizedBox.square(
                            dimension: 17,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.6,
                              color: AppColors.live,
                            ),
                          )
                        : Icon(
                            Icons.my_location_rounded,
                            size: 19,
                            color: active
                                ? AppColors.live
                                : const Color(0xE6F5F7FA),
                          ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}