import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show rootBundle;

import 'gpu_caps.dart';

/// Progressive resolution tiers for the space globe WebP atlases.
enum EarthTextureTier {
  low('low', 2048, 'stars_low', 2048),
  high('high', 4096, 'stars', 4096),
  ultra('ultra', 8192, 'stars', 4096);

  const EarthTextureTier(this.prefix, this.width, this.stars, this.starsWidth);
  final String prefix;
  final double width;
  final String stars;
  final double starsWidth;
}

/// GPU images for the 3D space globe view.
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
  final ui.Image lights;
  final ui.Image relief;
  final ui.Image stars;

  static Future<EarthTextures> load(
    EarthTextureTier tier, {
    ui.Image? stars,
  }) async {
    String path(String name) => 'assets/earth/$name.webp';
    // Boot (`low`) decodes in parallel for fastest first frame; 4K/8K upgrades
    // yield a frame between each large WebP decode so PC Skwasm stays smooth.
    if (tier == EarthTextureTier.low) {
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

    const yieldFrame = Duration(milliseconds: 24);
    final color = await _decode(path('${tier.prefix}_color'));
    await Future<void>.delayed(yieldFrame);
    final clouds = await _decode(path('${tier.prefix}_clouds'));
    await Future<void>.delayed(yieldFrame);
    final lights = await _decode(path('${tier.prefix}_lights'));
    await Future<void>.delayed(yieldFrame);
    final relief = await _decode(path('${tier.prefix}_relief'));
    ui.Image resolvedStars;
    if (stars != null) {
      resolvedStars = stars;
    } else {
      await Future<void>.delayed(yieldFrame);
      resolvedStars = await _decode(path(tier.stars));
    }
    return EarthTextures._(
      tier,
      color,
      clouds,
      lights,
      relief,
      resolvedStars,
    );
  }

  static Future<ui.Image> loadBorders() => _decode('assets/earth/borders.webp');

  /// The Moon's colour map (NASA SVS CGI Moon Kit, LRO; public domain).
  static Future<ui.Image> loadMoon() => _decode('assets/earth/moon.webp');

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

  /// Cached once: probing WebGL2 capabilities creates and destroys a temporary
  /// GL context on Web, so it must never re-run on camera frames.
  static late final bool ultraAllowed = supportsUltraTextures();

  static Future<ui.Image> _decode(String asset) async {
    final data = await rootBundle.load(asset);
    final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  void dispose({bool keepStars = false}) {
    color.dispose();
    clouds.dispose();
    lights.dispose();
    relief.dispose();
    if (!keepStars) stars.dispose();
  }
}
