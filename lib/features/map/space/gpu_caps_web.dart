import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Web: needs WebGL MAX_TEXTURE_SIZE >= 8192 and desktop-class RAM/display.
bool supportsUltraTextures() {
  try {
    final canvas =
        web.document.createElement('canvas') as web.HTMLCanvasElement;
    final gl = canvas.getContext('webgl2') as web.WebGL2RenderingContext?;
    if (gl == null) return false;
    final max = (gl.getParameter(
      web.WebGLRenderingContext.MAX_TEXTURE_SIZE,
    ) as JSNumber?)?.toDartInt;
    final lose = gl.getExtension('WEBGL_lose_context');
    if (lose != null) (lose as web.WEBGL_lose_context).loseContext();
    if (max == null || max < 8192) return false;
    final navigator = web.window.navigator as _Navigator;
    final memory = navigator.deviceMemory?.toDartDouble ?? 8;
    final screen = web.window.screen;
    final pixels =
        screen.width *
        screen.height *
        web.window.devicePixelRatio *
        web.window.devicePixelRatio;
    return memory >= 8 && pixels >= 2.5e6;
  } catch (_) {
    return false;
  }
}

extension type _Navigator(JSObject _) implements JSObject {
  external JSNumber? get deviceMemory;
}
