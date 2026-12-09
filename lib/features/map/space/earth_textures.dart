import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show ByteData, rootBundle;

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
    this.stars, {
    this.hasClouds = true,
  });

  final EarthTextureTier tier;
  final ui.Image color;
  final ui.Image clouds;
  final ui.Image lights;
  final ui.Image relief;
  final ui.Image stars;

  /// False for the stylized globe: [clouds] is a blank pixel and the cloud
  /// maps (the largest files) were never downloaded.
  final bool hasClouds;

  static Future<EarthTextures> load(
    EarthTextureTier tier, {
    ui.Image? stars,
    bool clouds = true,
  }) async {
    String path(String name) => 'assets/earth/$name.webp';
    // Boot (`low`): download all 5 compressed WebPs in parallel, then decode
    // with tiny yields on Web so single-threaded Skwasm never freezes the boot
    // spinner while decompressing 40 MB of RGBA pixels.
    if (tier == EarthTextureTier.low) {
      final assetPaths = <String>[
        path('${tier.prefix}_color'),
        if (clouds) path('${tier.prefix}_clouds'),
        path('${tier.prefix}_lights'),
        path('${tier.prefix}_relief'),
        if (stars == null) path(tier.stars),
      ];
      final bytes = await Future.wait(assetPaths.map(_loadBytes));
      final images = <ui.Image>[];
      for (final data in bytes) {
        images.add(await _decodeBytes(data));
        if (kIsWeb) await Future<void>.delayed(const Duration(milliseconds: 8));
      }
      if (!clouds) images.insert(1, _blank());
      return EarthTextures._(
        tier,
        images[0],
        images[1],
        images[2],
        images[3],
        stars ?? images[4],
        hasClouds: clouds,
      );
    }

    const yieldFrame = Duration(milliseconds: 48);
    final color = await _decode(path('${tier.prefix}_color'));
    await Future<void>.delayed(yieldFrame);
    final cloudMap = clouds
        ? await _decode(path('${tier.prefix}_clouds'))
        : _blank();
    if (clouds) await Future<void>.delayed(yieldFrame);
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
      cloudMap,
      lights,
      relief,
      resolvedStars,
      hasClouds: clouds,
    );
  }

  /// The same set with its cloud map (for the photo); this set's blank
  /// pixel is then released with [disposeBlankClouds].
  Future<EarthTextures> withClouds() async {
    if (hasClouds) return this;
    final map = await _decode('assets/earth/${tier.prefix}_clouds.webp');
    return EarthTextures._(tier, color, map, lights, relief, stars);
  }

  /// Releases the blank cloud pixel of a set replaced by [withClouds].
  void disposeBlankClouds() {
    if (!hasClouds) clouds.dispose();
  }

  static ui.Image _blank() {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder)
        .drawPaint(ui.Paint()..color = const ui.Color(0xFF000000));
    final picture = recorder.endRecording();
    try {
      return picture.toImageSync(1, 1);
    } finally {
      picture.dispose();
    }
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
  static final bool ultraAllowed = supportsUltraTextures();

  static Future<ByteData> _loadBytes(String asset) async {
    try {
      return await rootBundle.load(asset).timeout(const Duration(seconds: 15));
    } catch (_) {
      return rootBundle.load(asset).timeout(const Duration(seconds: 15));
    }
  }

  static Future<ui.Image> _decodeBytes(ByteData data) async {
    final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  static Future<ui.Image> _decode(String asset) async =>
      _decodeBytes(await _loadBytes(asset));

  void dispose({bool keepStars = false}) {
    color.dispose();
    clouds.dispose();
    lights.dispose();
    relief.dispose();
    if (!keepStars) stars.dispose();
  }
}
