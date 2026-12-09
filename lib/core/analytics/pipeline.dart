import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'analytics.dart';
import 'consent.dart';
import 'identity.dart';
import 'session.dart';
import 'store.dart';
import 'transport.dart';

/// Everything that is the same for every event of this device / run.
class AnalyticsEnvelope {
  const AnalyticsEnvelope({
    required this.identity,
    required this.platform,
    required this.appVersion,
    required this.screen,
    required this.locale,
    required this.tz,
    required this.device,
    this.flags = const {},
    this.test = false,
  });

  final AnalyticsIdentity identity;
  final String platform;
  final String appVersion;
  final Map<String, Object?> screen;
  final String locale;
  final String tz;
  final Map<String, Object?> device;

  /// Client-reported automation hints: {webdriver, headless}.
  final Map<String, Object?> flags;

  /// Our own verification runs (`?vm_test=1`): tagged traffic_type = test.
  final bool test;
}

class PipelineConfig {
  const PipelineConfig({
    this.flushInterval = const Duration(seconds: 30),
    this.flushAt = 40,
    this.maxPerRequest = 200,
    this.maxQueue = 500,
    this.maxRequestBytes = 200 * 1024,
    this.persistDelay = const Duration(seconds: 3),
  });

  final Duration flushInterval;

  /// Flush as soon as this many events are waiting.
  final int flushAt;
  final int maxPerRequest;

  /// Offline queue cap (oldest dropped first).
  final int maxQueue;
  final int maxRequestBytes;
  final Duration persistDelay;
}

class _Queued {
  _Queued(this.json, this.name);
  final Map<String, Object?> json;
  final String name;
}

/// Consent-gated, batching analytics sink with a persisted offline queue.
///
/// Nothing is recorded (not even in memory, apart from two timing values)
/// until consent is granted; declining records and sends nothing at all.
class AnalyticsPipeline implements Analytics {
  AnalyticsPipeline({
    required this.transport,
    required this.store,
    required this.envelope,
    required this.sessionId,
    this.config = const PipelineConfig(),
    DateTime Function()? clock,
    this.inputCount,
  }) : _clock = clock ?? DateTime.now,
       _session = SessionTracker(newId: sessionId);

  final EventTransport transport;
  final AnalyticsStore store;
  final AnalyticsEnvelope envelope;
  final String Function() sessionId;
  final PipelineConfig config;
  final DateTime Function() _clock;

  /// Pointer / touch events seen so far (bot signal, sent as `input.pointer`).
  final int Function()? inputCount;

  final SessionTracker _session;
  final List<_Queued> _queue = [];
  final List<Map<String, Object?>> _pending = []; // pre-consent timings only
  ConsentRecord _consent = ConsentRecord.unknown;
  Timer? _timer;
  Timer? _persistTimer;
  bool _flushing = false;
  int _seq = 0;
  int _dropped = 0;

  static const _timingOnly = {
    AnalyticsEvents.appLoad,
    AnalyticsEvents.globeFirstRender,
  };

  ConsentRecord get consent => _consent;
  bool get enabled => _consent.status == ConsentStatus.granted;
  int get queued => _queue.length;
  int get dropped => _dropped;
  String? get currentSessionId => _session.id;

  /// Loads the saved offline queue and starts the flush timer if consent is on.
  Future<void> start(ConsentRecord consent) async {
    _consent = consent;
    if (enabled) {
      await _loadQueue();
      _arm();
    }
  }

  Future<void> setConsent(ConsentRecord next) async {
    _consent = next;
    if (next.status == ConsentStatus.granted) {
      await _loadQueue();
      _arm();
      track(AnalyticsEvents.consentGranted, {'decision_ms': next.decisionMs});
      for (final p in _pending) {
        _enqueue(
          p['name']! as String,
          p['props'] as AnalyticsProps?,
          at: p['at'] as DateTime,
        );
      }
      _pending.clear();
    } else {
      _pending.clear();
      _queue.clear();
      _timer?.cancel();
      _persistTimer?.cancel();
      await store.remove('queue');
    }
  }

  void _arm() {
    _timer?.cancel();
    _timer = Timer.periodic(config.flushInterval, (_) => unawaited(flush()));
  }

  @override
  void track(String name, [AnalyticsProps? props]) {
    switch (_consent.status) {
      case ConsentStatus.granted:
        _enqueue(name, props);
      case ConsentStatus.unknown:
        // Only two timing numbers wait in memory for the user's answer.
        if (_timingOnly.contains(name) && _pending.length < 4) {
          _pending.add({'name': name, 'props': props, 'at': _clock()});
        }
      case ConsentStatus.declined:
        break;
    }
  }

  void _enqueue(String name, AnalyticsProps? props, {DateTime? at}) {
    final now = at ?? _clock();
    for (final s in _session.onEvent(now, name)) {
      _add(s.name, s.props, s.at);
    }
    _add(name, props, now);
    if (_queue.length >= config.flushAt) unawaited(flush());
  }

  void _add(String name, Map<String, Object?>? props, DateTime at) {
    _queue.add(
      _Queued({
        'event_id':
            '${envelope.identity.anonId.substring(0, 6)}'
            '${at.microsecondsSinceEpoch.toRadixString(36)}'
            '${(_seq++).toRadixString(36)}'
            '${randomId(3)}',
        'ts': at.toUtc().millisecondsSinceEpoch,
        'session_id': _session.id,
        'name': name,
        if (props != null && props.isNotEmpty) 'props': _clean(props),
      }, name),
    );
    while (_queue.length > config.maxQueue) {
      _queue.removeAt(0);
      _dropped++;
    }
    _persistTimer ??= Timer(config.persistDelay, () {
      _persistTimer = null;
      unawaited(_persist());
    });
  }

  /// Keeps props JSON-safe and small.
  static Map<String, Object?> _clean(Map<String, Object?> p) {
    Object? c(Object? v) {
      if (v == null || v is bool || v is int) return v;
      if (v is double) return v.isFinite ? v : null;
      if (v is String) return v.length > 300 ? v.substring(0, 300) : v;
      if (v is Iterable) return v.take(20).map(c).toList();
      if (v is Map) return {for (final e in v.entries) '${e.key}': c(e.value)};
      return '$v';
    }

    return {for (final e in p.entries) e.key: c(e.value)};
  }

  /// The app went to the background / the page is being hidden.
  void onBackground() {
    if (!enabled) return;
    final end = _session.onBackground(_clock());
    if (end != null) _add(end.name, end.props, end.at);
  }

  Map<String, Object?> _body(List<_Queued> events) => {
    'anon_id': envelope.identity.anonId,
    if (envelope.identity.installId != null)
      'install_id': envelope.identity.installId,
    'install_time': envelope.identity.installTime.millisecondsSinceEpoch,
    'platform': envelope.platform,
    'app_version': envelope.appVersion,
    'screen': envelope.screen,
    'locale': envelope.locale,
    'tz': envelope.tz,
    'device': envelope.device,
    'flags': envelope.flags,
    'input': {'pointer': inputCount?.call() ?? 0},
    'consent': {
      'mode': _consent.decisionMs == null ? 'auto' : 'user',
      'ms': _consent.decisionMs,
    },
    if (envelope.test) 'test': true,
    'events': [for (final e in events) e.json],
  };

  /// Takes as many queued events as fit one request.
  List<_Queued> _take() {
    final batch = <_Queued>[];
    var bytes = 600;
    for (final e in _queue) {
      final size = jsonEncode(e.json).length + 1;
      if (batch.length >= config.maxPerRequest ||
          (batch.isNotEmpty && bytes + size > config.maxRequestBytes)) {
        break;
      }
      batch.add(e);
      bytes += size;
    }
    return batch;
  }

  /// Sends everything queued, in request-sized batches. With [beacon] (page
  /// hide) one browser beacon per batch is used instead of awaiting fetch.
  Future<void> flush({bool beacon = false}) async {
    if (!enabled || (_flushing && !beacon) || _queue.isEmpty) return;
    _flushing = true;
    try {
      var guard = 0;
      while (_queue.isNotEmpty && guard++ < 20) {
        final batch = _take();
        if (batch.isEmpty) break;
        final json = jsonEncode(_body(batch));
        if (beacon && transport.sendBeacon(json)) {
          _queue.removeRange(0, batch.length);
          continue;
        }
        final result = await transport.send(json);
        if (result == SendResult.retry) {
          await _persist();
          return;
        }
        // The batch may have been trimmed from the front while awaiting.
        _queue.removeWhere(batch.contains);
      }
      await _persist();
    } finally {
      _flushing = false;
    }
  }

  Future<void> _persist() async {
    if (!enabled) return;
    if (_queue.isEmpty) {
      await store.remove('queue');
      return;
    }
    final json = jsonEncode([for (final e in _queue) e.json]);
    // Keep the persisted copy under ~256 KB (localStorage is small).
    if (json.length > 256 * 1024) {
      final keep = _queue.sublist(_queue.length ~/ 2);
      await store.write('queue', jsonEncode([for (final e in keep) e.json]));
    } else {
      await store.write('queue', json);
    }
  }

  Future<void> _loadQueue() async {
    final raw = await store.read('queue');
    if (raw == null) return;
    try {
      final list = (jsonDecode(raw) as List).cast<Map<String, Object?>>();
      final old = [for (final j in list) _Queued(j, '${j['name']}')];
      _queue.insertAll(0, old);
      while (_queue.length > config.maxQueue) {
        _queue.removeAt(0);
      }
    } catch (_) {
      await store.remove('queue');
    }
  }

  @visibleForTesting
  Future<void> persistNow() => _persist();

  void dispose() {
    _timer?.cancel();
    _persistTimer?.cancel();
  }
}
