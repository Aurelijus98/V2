import 'events.dart';

export 'events.dart';

typedef AnalyticsProps = Map<String, Object?>;

/// The one place the app reports to. Everything else (batching, consent,
/// offline queue) lives behind this interface.
abstract class Analytics {
  /// Replaced at start-up by the live pipeline. A no-op in tests and debug
  /// builds unless analytics is enabled with `--dart-define=ANALYTICS=1`.
  static Analytics instance = const NoopAnalytics();

  void track(String name, [AnalyticsProps? props]);
}

class NoopAnalytics implements Analytics {
  const NoopAnalytics();

  @override
  void track(String name, [AnalyticsProps? props]) {}
}

/// Records calls, for tests.
class RecordingAnalytics implements Analytics {
  final List<({String name, AnalyticsProps props})> events = [];

  @override
  void track(String name, [AnalyticsProps? props]) =>
      events.add((name: name, props: props ?? const {}));

  List<String> get names => [for (final e in events) e.name];
}

/// Search funnel helper used by the search bar (4 one-line hooks there).
class SearchAnalytics {
  SearchAnalytics([Analytics? sink, DateTime Function()? clock])
    : _sink = sink,
      _clock = clock ?? DateTime.now;

  final Analytics? _sink;
  final DateTime Function() _clock;
  DateTime? _resultsAt;
  int _lastCount = 0;
  String _lastQuery = '';

  Analytics get _a => _sink ?? Analytics.instance;

  void focus() => _a.track(AnalyticsEvents.searchFocus);

  void results(String query, int count) {
    _resultsAt = _clock();
    _lastCount = count;
    _lastQuery = query;
    _a.track(AnalyticsEvents.searchQuery, {
      'q_len': query.length,
      'q': query.length > 120 ? query.substring(0, 120) : query,
      'result_count': count,
    });
  }

  void failed(String query) => _a.track(AnalyticsEvents.searchQuery, {
    'q_len': query.length,
    'q': query.length > 120 ? query.substring(0, 120) : query,
    'result_count': 0,
    'failed': true,
  });

  void select(String name, int rank) {
    final at = _resultsAt;
    _a.track(AnalyticsEvents.searchSelect, {
      'q': _lastQuery,
      'chosen': name.length > 120 ? name.substring(0, 120) : name,
      'rank': rank,
      'result_count': _lastCount,
      'ms_to_choose': at == null
          ? null
          : _clock().difference(at).inMilliseconds,
    });
  }
}

final SearchAnalytics searchAnalytics = SearchAnalytics();
