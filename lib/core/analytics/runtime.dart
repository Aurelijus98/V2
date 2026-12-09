import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import 'analytics.dart';
import 'consent.dart';
import 'device.dart';
import 'identity.dart';
import 'pipeline.dart';
import 'store.dart';
import 'transport.dart';
import 'web_env_stub.dart' if (dart.library.js_interop) 'web_env_web.dart';

/// Analytics is on in release builds. Debug builds and tests stay silent
/// unless started with `--dart-define=ANALYTICS=1`.
const bool kAnalyticsEnabled = bool.fromEnvironment(
  'ANALYTICS',
  defaultValue: !kDebugMode,
);
const String kAnalyticsEndpoint = String.fromEnvironment(
  'ANALYTICS_ENDPOINT',
  defaultValue: 'https://v2-events-751570540627.europe-west4.run.app/v1/events',
);
const String kAppVersion = String.fromEnvironment(
  'APP_VERSION',
  defaultValue: '2.0.0+1',
);

/// Timings measured before the pipeline exists (it loads asynchronously).
abstract final class AnalyticsBoot {
  static final Stopwatch _clock = Stopwatch()..start();
  static double? firstFrameMs;
  static double? globeMs;

  static double get _nowMs => webPerfNowMs ?? _clock.elapsedMicroseconds / 1000;

  /// First Flutter frame drawn, ms since the page started (web) or main().
  static void markFirstFrame() {
    if (firstFrameMs != null) return;
    firstFrameMs = _nowMs;
    Analytics.instance.track(AnalyticsEvents.appLoad, {
      'ms': firstFrameMs!.round(),
    });
  }

  /// The space globe painted its first frame.
  static void markGlobeFirstRender() {
    if (globeMs != null) return;
    globeMs = _nowMs;
    Analytics.instance.track(AnalyticsEvents.globeFirstRender, {
      'ms': globeMs!.round(),
    });
  }
}

/// Owns the live pipeline, consent state and the pointer counter.
class AnalyticsRuntime {
  AnalyticsRuntime._(this.pipeline, this.consentStore);

  /// The live runtime once it has started (null until then / when disabled).
  static final ValueNotifier<AnalyticsRuntime?> current = ValueNotifier(null);
  static AnalyticsRuntime? get instance => current.value;

  final AnalyticsPipeline pipeline;
  final ConsentStore consentStore;

  /// Drives the consent card.
  final ValueNotifier<ConsentStatus> consent = ValueNotifier(
    ConsentStatus.unknown,
  );
  int pointerEvents = 0;
  int _errors = 0;

  /// Starts analytics in the background. Never throws, never blocks the UI.
  static Future<void> start({
    bool enabled = kAnalyticsEnabled,
    AnalyticsStore? store,
    EventTransport? transport,
  }) async {
    if (!enabled || instance != null) return;
    try {
      final s = store ?? PrefsAnalyticsStore();
      final isAndroid =
          !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
      final identity = await AnalyticsIdentity.load(s, isAndroid: isAndroid);
      final device = await DeviceDescription.collect();
      final test =
          Uri.base.queryParameters['vm_test'] == '1' ||
          const bool.fromEnvironment('VM_TEST');
      final ua = webUserAgent;
      final locale = ui.PlatformDispatcher.instance.locale;
      late final AnalyticsRuntime rt;
      final url = test ? '$kAnalyticsEndpoint?vm_test=1' : kAnalyticsEndpoint;
      final pipeline = AnalyticsPipeline(
        transport:
            transport ??
            HttpEventTransport(
              url,
              userAgent: kIsWeb
                  ? null
                  : 'V2App/$kAppVersion (${device.platform})',
            ),
        store: s,
        sessionId: () => randomId(10),
        inputCount: () => rt.pointerEvents,
        envelope: AnalyticsEnvelope(
          identity: identity,
          platform: device.platform,
          appVersion: kAppVersion,
          screen: device.screen,
          locale: locale.toLanguageTag(),
          tz: webTimeZone ?? _tzName(),
          device: device.device,
          flags: {
            'webdriver': kIsWeb && webdriverFlag,
            'headless': ua.contains('HeadlessChrome'),
          },
          test: test,
        ),
      );
      rt = AnalyticsRuntime._(pipeline, ConsentStore(s));
      final saved = await rt.consentStore.load();
      await pipeline.start(saved);
      rt.consent.value = saved.status;
      current.value = rt;
      Analytics.instance = pipeline;
      _installErrorHooks(rt);
      // Timings that happened while we were loading.
      final ff = AnalyticsBoot.firstFrameMs, gl = AnalyticsBoot.globeMs;
      if (ff != null) {
        pipeline.track(AnalyticsEvents.appLoad, {'ms': ff.round()});
      }
      if (gl != null) {
        pipeline.track(AnalyticsEvents.globeFirstRender, {'ms': gl.round()});
      }
      if (kIsWeb) webOnPageHide(rt.onHidden);
    } catch (e) {
      if (kDebugMode) debugPrint('[analytics] start failed: $e');
    }
  }

  static String _tzName() {
    // IANA name where the platform exposes it (browsers do via Intl); else the
    // short abbreviation + offset.
    final d = DateTime.now();
    final off = d.timeZoneOffset;
    final sign = off.isNegative ? '-' : '+';
    final h = off.inHours.abs().toString().padLeft(2, '0');
    final m = (off.inMinutes.abs() % 60).toString().padLeft(2, '0');
    return 'UTC$sign$h:$m';
  }

  Future<void> grant(DateTime shownAt) async {
    final record = ConsentRecord(
      ConsentStatus.granted,
      decisionMs: DateTime.now().difference(shownAt).inMilliseconds,
      at: DateTime.now(),
    );
    await consentStore.save(record);
    consent.value = ConsentStatus.granted;
    await pipeline.setConsent(record);
  }

  Future<void> decline() async {
    const record = ConsentRecord(ConsentStatus.declined);
    await consentStore.save(record);
    consent.value = ConsentStatus.declined;
    await pipeline.setConsent(record);
  }

  /// Withdraw consent later (for a settings entry): forgets the queue and ids' use.
  Future<void> withdraw() => decline();

  void onHidden() {
    pipeline.onBackground();
    unawaited(pipeline.flush(beacon: true));
  }

  static void _installErrorHooks(AnalyticsRuntime rt) {
    void report(String where, Object error, StackTrace? stack) {
      if (++rt._errors > 20) return;
      final lines = (stack?.toString() ?? '').split('\n').take(3).join(' | ');
      Analytics.instance.track(AnalyticsEvents.error, {
        'where': where,
        'type': error.runtimeType.toString(),
        'msg': '$error'.length > 200 ? '$error'.substring(0, 200) : '$error',
        'stack': lines.length > 300 ? lines.substring(0, 300) : lines,
      });
    }

    final prevFlutter = FlutterError.onError;
    FlutterError.onError = (details) {
      report('flutter', details.exception, details.stack);
      if (prevFlutter != null) {
        prevFlutter(details);
      } else {
        FlutterError.presentError(details);
      }
    };
    final prevPlatform = ui.PlatformDispatcher.instance.onError;
    ui.PlatformDispatcher.instance.onError = (error, stack) {
      report('platform', error, stack);
      return prevPlatform?.call(error, stack) ?? false;
    };
  }
}
