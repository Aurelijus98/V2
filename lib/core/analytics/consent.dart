import 'store.dart';

enum ConsentStatus { unknown, granted, declined }

/// The user's analytics choice. Stored as `granted:<ms to decide>:<epoch ms>`
/// or `declined`. Nothing is tracked until it is `granted`.
class ConsentRecord {
  const ConsentRecord(this.status, {this.decisionMs, this.at});

  static const unknown = ConsentRecord(ConsentStatus.unknown);

  final ConsentStatus status;

  /// Milliseconds between the prompt appearing and the tap (bot signal).
  final int? decisionMs;
  final DateTime? at;

  String encode() => switch (status) {
    ConsentStatus.granted =>
      'granted:${decisionMs ?? -1}:${(at ?? DateTime.now()).millisecondsSinceEpoch}',
    ConsentStatus.declined => 'declined',
    ConsentStatus.unknown => 'unknown',
  };

  static ConsentRecord decode(String? raw) {
    if (raw == null) return unknown;
    if (raw == 'declined') return const ConsentRecord(ConsentStatus.declined);
    final p = raw.split(':');
    if (p.length == 3 && p[0] == 'granted') {
      final ms = int.tryParse(p[1]);
      final at = int.tryParse(p[2]);
      return ConsentRecord(
        ConsentStatus.granted,
        decisionMs: ms == null || ms < 0 ? null : ms,
        at: at == null ? null : DateTime.fromMillisecondsSinceEpoch(at),
      );
    }
    return unknown;
  }
}

class ConsentStore {
  ConsentStore(this._store);

  final AnalyticsStore _store;
  static const _key = 'consent';

  Future<ConsentRecord> load() async =>
      ConsentRecord.decode(await _store.read(_key));

  Future<void> save(ConsentRecord record) =>
      _store.write(_key, record.encode());
}
