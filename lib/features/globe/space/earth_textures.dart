import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show rootBundle;

import 'gpu_caps.dart';

/// Resolution tier of the Earth texture set.
enum EarthTextureTier {
  /// 4096 px colour/sky atlases (~6.5 MB download, ~110 MB GPU).
  high('high', 4096),

  /// 8192 px atlases (~23 MB download, ~450 MB GPU).
  ultra('ultra', 8192);

  const EarthTextureTier(this.prefix, this.width);
  final String prefix;
  final double width;
}

/// GPU images for the space view; see `tool/earth_textures.py`.
class EarthTextures {
  EarthTextures._(this.tier, this.color, this.sky, this.relief, this.stars);

  final EarthTextureTier tier;
  final ui.Image color;
  final ui.Image sky;
  final ui.Image relief;
  final ui.Image stars;

  static const double starsWidth = 4096;

  static Future<EarthTextures> load(
    EarthTextureTier tier, {
    ui.Image? stars,
  }) async {
    final images = await Future.wait(<Future<ui.Image>>[
      _decode('assets/earth/${tier.prefix}_color.jpg'),
      _decode('assets/earth/${tier.prefix}_sky.jpg'),
      _decode('assets/earth/${tier.prefix}_relief.png'),
      if (stars == null) _decode('assets/earth/stars.jpg'),
    ]);
    return EarthTextures._(
      tier,
      images[0],
      images[1],
      images[2],
      stars ?? images[3],
    );
  }

  /// The tier this device should end up with.
  static EarthTextureTier get bestTier =>
      supportsUltraTextures() ? EarthTextureTier.ultra : EarthTextureTier.high;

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
  /// over to a higher tier.
  void dispose({bool keepStars = false}) {
    color.dispose();
    sky.dispose();
    relief.dispose();
    if (!keepStars) stars.dispose();
  }
}
