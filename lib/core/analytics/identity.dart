import 'dart:math';

import 'store.dart';

String randomId([int bytes = 12, Random? rng]) {
  final r = rng ?? Random.secure();
  const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
  return List.generate(bytes * 2, (_) => chars[r.nextInt(chars.length)]).join();
}

/// Random, anonymous ids. Nothing here is derived from the person or device.
///  * anonId: per browser / app data. Cleared with site data.
///  * installId: Android only (null on web). Created on first launch, stored
///    outside Auto Backup, so a reinstall shows up as a NEW install.
///  * installTime: when the ids were first created (churn / "last seen").
class AnalyticsIdentity {
  const AnalyticsIdentity({
    required this.anonId,
    required this.installId,
    required this.installTime,
  });

  final String anonId;
  final String? installId;
  final DateTime installTime;

  static Future<AnalyticsIdentity> load(
    AnalyticsStore store, {
    required bool isAndroid,
    DateTime Function()? clock,
    Random? rng,
  }) async {
    final now = (clock ?? DateTime.now)();
    var anon = await store.read('anon_id');
    if (anon == null || anon.length < 8) {
      anon = randomId(12, rng);
      await store.write('anon_id', anon);
    }
    String? install;
    if (isAndroid) {
      install = await store.read('install_id');
      if (install == null || install.length < 8) {
        install = randomId(12, rng);
        await store.write('install_id', install);
      }
    }
    final rawTime = await store.read('install_time');
    var time = rawTime == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(
            int.tryParse(rawTime) ?? 0,
            isUtc: true,
          );
    if (time == null || time.millisecondsSinceEpoch <= 0) {
      time = DateTime.fromMillisecondsSinceEpoch(
        now.millisecondsSinceEpoch,
        isUtc: true,
      );
      await store.write('install_time', '${time.millisecondsSinceEpoch}');
    }
    return AnalyticsIdentity(
      anonId: anon,
      installId: install,
      installTime: time,
    );
  }
}
