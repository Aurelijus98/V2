import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show rootBundle;

import 'gpu_caps.dart';

/// Resolution tier of the Earth texture set (WebP, see
/// `tool/earth_textures.py`). The view shows [low] within a second, swaps
/// to [high] in the background and loads [ultra] only when the user zooms
/// in close on a device that can hold it.
enum EarthTextureTier {
  /// 2048 px atlases (~1 MB): the first frame.
  low('low', 2048, 'stars_low', 2048),

  /// 4096 px atlases (~4 MB): sharp for the whole planet on any screen.
  high('high', 4096, 'stars', 4096),

  /// 8192 px atlases (~15 MB): close orbit on large screens.
  ultra('ultra', 8192, 'stars', 4096);

  const EarthTextureTier(this.prefix, this.width, this.stars, this.starsWidth);
  final String prefix;
  final double width;
  final String stars;
  final double starsWidth;
}

/// GPU images for the space view.
class EarthTextures {
  EarthTextures._(
    this.tier,
    this.color,
    this.clouds,
    this.lights,
    this.relief,
    this.stars,
  );

  final EarthTextureTier tier;
  final ui.Image color;
  final ui.Image clouds;

  /// City lights and the water mask in one greyscale atlas (half width).
  final ui.Image lights;
  final ui.Image relief;
  final ui.Image stars;

  /// Loads [tier]; [stars] reuses a star field already on the GPU.
  static Future<EarthTextures> load(
    EarthTextureTier tier, {
    ui.Image? stars,
  }) async {
    String path(String name) => 'assets/earth/$name.webp';
    final images = await Future.wait(<Future<ui.Image>>[
      _decode(path('${tier.prefix}_color')),
      _decode(path('${tier.prefix}_clouds')),
      _decode(path('${tier.prefix}_lights')),
      _decode(path('${tier.prefix}_relief')),
      if (stars == null) _decode(path(tier.stars)),
    ]);
    return EarthTextures._(
      tier,
      images[0],
      images[1],
      images[2],
      images[3],
      stars ?? images[4],
    );
  }

  /// Distance field of the land borders (see `tool/borders.py`).
  static Future<ui.Image> loadBorders() => _decode('assets/earth/borders.webp');

  /// Stand-in for [loadBorders] while it loads: "far from any border".
  static ui.Image noBorders() {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder)
        .drawPaint(ui.Paint()..color = const ui.Color(0xFFFFFFFF));
    final picture = recorder.endRecording();
    try {
      return picture.toImageSync(1, 1);
    } finally {
      picture.dispose();
    }
  }

  /// Whether this device may load [EarthTextureTier.ultra].
  static bool get ultraAllowed => supportsUltraTextures();

  static Future<ui.Image> _decode(String asset) async {
    final data = await rootBundle.load(asset);
    final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  /// Releases the surface images; [keepStars] when handing the star field
  /// over to the next tier.
  void dispose({bool keepStars = false}) {
    color.dispose();
    clouds.dispose();
    lights.dispose();
    relief.dispose();
    if (!keepStars) stars.dispose();
  }
}
