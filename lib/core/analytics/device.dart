import 'dart:ui' as ui;

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';

import 'ua.dart';
import 'web_env_stub.dart' if (dart.library.js_interop) 'web_env_web.dart';

/// Device description sent with every batch (only after consent).
///  Android: manufacturer, model, Android version + SDK, screen size, density.
///  Web: browser, OS and screen from the user agent / UA client hints.
class DeviceDescription {
  const DeviceDescription({
    required this.platform,
    required this.device,
    required this.screenW,
    required this.screenH,
    required this.dpr,
  });

  final String platform; // web | android | ios | other
  final Map<String, Object?> device;
  final int screenW;
  final int screenH;
  final double dpr;

  Map<String, Object?> get screen => {'w': screenW, 'h': screenH, 'dpr': dpr};

  static Future<DeviceDescription> collect() async {
    final view = ui.PlatformDispatcher.instance.views.isEmpty
        ? null
        : ui.PlatformDispatcher.instance.views.first;
    final dpr = view?.devicePixelRatio ?? 1.0;
    final logical = view == null ? ui.Size.zero : view.physicalSize / dpr;
    final device = <String, Object?>{};
    var platform = 'other';
    try {
      if (kIsWeb) {
        platform = 'web';
        final ua = webUserAgent;
        final parsed = parseUserAgent(ua);
        device['browser'] = parsed.browser;
        device['os'] = parsed.os;
        device['os_version'] = parsed.osVersion;
        final hints = await webClientHints();
        if (hints['model'] != null) device['model'] = hints['model'];
        final hp = hints['platformVersion'];
        if (hp is String && parsed.os == 'Android') {
          device['os_version'] = hp.split('.').first;
        }
        if (hints['mobile'] == true) device['mobile'] = true;
      } else if (defaultTargetPlatform == TargetPlatform.android) {
        platform = 'android';
        final info = await DeviceInfoPlugin().androidInfo;
        device['manufacturer'] = info.manufacturer;
        device['model'] = info.model;
        device['os'] = 'Android';
        device['os_version'] =
            '${info.version.release} (SDK ${info.version.sdkInt})';
      } else if (defaultTargetPlatform == TargetPlatform.iOS) {
        platform = 'ios';
        final info = await DeviceInfoPlugin().iosInfo;
        device['manufacturer'] = 'Apple';
        device['model'] = info.utsname.machine;
        device['os'] = 'iOS';
        device['os_version'] = info.systemVersion;
      }
    } catch (_) {
      // Device details are best effort.
    }
    return DeviceDescription(
      platform: platform,
      device: device,
      screenW: logical.width.round(),
      screenH: logical.height.round(),
      dpr: double.parse(dpr.toStringAsFixed(2)),
    );
  }
}
