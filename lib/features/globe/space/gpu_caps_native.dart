import 'dart:ui' show PlatformDispatcher;

/// Native: 8K atlases (~450 MB of GPU memory) only on large, high-density
/// screens such as tablets and desktops; phones keep the 4K set.
bool supportsUltraTextures() {
  final views = PlatformDispatcher.instance.views;
  if (views.isEmpty) return false;
  final size = views.first.physicalSize;
  return size.shortestSide >= 1600;
}
