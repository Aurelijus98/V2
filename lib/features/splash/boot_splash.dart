import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/app_icons.dart';

/// The one loading screen after the native one (Android / iOS): the same
/// black screen with the same logo in the same place as the platform's
/// launch screen, so the two read as ONE continuous splash. When the globe is
/// [ready] it fades out once (~300 ms) and calls [onComplete]. If the globe
/// failed to start it shows [error] under the logo.
///
/// On the web the HTML splash in `index.html` plays this part (it stays
/// until the first globe frame is ready, then fades out) and this widget is
/// only shown for an [error].
class BootSplash extends StatefulWidget {
  const BootSplash({
    super.key,
    this.ready = false,
    this.error,
    this.onComplete,
  });

  /// The globe is ready to be revealed.
  final bool ready;

  /// A fatal start-up error to show instead of waiting.
  final String? error;

  final VoidCallback? onComplete;

  /// The logo's size on every platform's splash.
  static const double logoSize = 96;

  static const Duration fade = Duration(milliseconds: 300);

  @override
  State<BootSplash> createState() => _BootSplashState();
}

class _BootSplashState extends State<BootSplash>
    with SingleTickerProviderStateMixin {
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: BootSplash.fade,
  );
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _fade.addStatusListener((status) {
      if (status == AnimationStatus.completed && !_done) {
        _done = true;
        widget.onComplete?.call();
      }
    });
    if (widget.ready) _fade.forward();
  }

  @override
  void didUpdateWidget(BootSplash old) {
    super.didUpdateWidget(old);
    if (widget.ready && !old.ready) _fade.forward();
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final error = widget.error;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: AnimatedBuilder(
        animation: _fade,
        builder: (context, child) => IgnorePointer(
          ignoring: _fade.value > 0,
          child: Opacity(
            opacity: 1 - Curves.easeOut.transform(_fade.value),
            child: child,
          ),
        ),
        child: ColoredBox(
          key: const Key('boot-splash'),
          color: AppColors.neutral,
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Image(
                  image: AssetImage('assets/brand/veromaps_icon.png'),
                  width: BootSplash.logoSize,
                  height: BootSplash.logoSize,
                  filterQuality: FilterQuality.medium,
                ),
                if (error != null) ...[
                  const SizedBox(height: 22),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 36),
                    child: Text(
                      error,
                      textAlign: TextAlign.center,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.4,
                        color: AppIcon.idle,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
