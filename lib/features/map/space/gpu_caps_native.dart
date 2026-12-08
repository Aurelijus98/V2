import 'dart:ui' show PlatformDispatcher;

/// Native: 8K atlases only on large, high-density screens (tablets/desktops);
/// phones keep the crisp 4K set to save GPU VRAM.
bool supportsUltraTextures() {
  final views = PlatformDispatcher.instance.views;
  if (views.isEmpty) return false;
  final size = views.first.physicalSize;
  return size.shortestSide >= 1600;
}
