import 'events.dart';

/// An event the session logic wants emitted (with the time it really happened).
typedef SessionEmit = ({String name, Map<String, Object?> props, DateTime at});

/// Sessions with a 30 min inactivity timeout. Pure logic (clock passed in).
///
/// A session ends when the app goes to the background (session_end, so the
/// exit is always recorded) or after 30 min without activity. Coming back
/// within 30 min continues the same session (session_resume).
class SessionTracker {
  SessionTracker({
    required this.newId,
    this.timeout = const Duration(minutes: 30),
  });

  final String Function() newId;
  final Duration timeout;

  String? _id;
  DateTime? _start;
  DateTime? _lastActivity;
  String? _lastAction;
  int _events = 0;
  bool _ended = false;

  String? get id => _id;
  bool get active => _id != null && !_ended;

  List<SessionEmit> _begin(DateTime now, {String? reason}) {
    _id = newId();
    _start = now;
    _lastActivity = now;
    _lastAction = null;
    _events = 0;
    _ended = false;
    return [
      (name: AnalyticsEvents.sessionStart, props: {'reason': ?reason}, at: now),
    ];
  }

  SessionEmit _end(String reason) {
    _ended = true;
    final last = _lastActivity!;
    return (
      name: AnalyticsEvents.sessionEnd,
      props: {
        'duration_s': last.difference(_start!).inSeconds,
        'last_action': _lastAction,
        'events': _events,
        'reason': reason,
      },
      at: last,
    );
  }

  /// Call before recording an event named [name]. Returns session events to
  /// emit first (a timed-out session end and/or a new session start).
  List<SessionEmit> onEvent(DateTime now, String name) {
    final out = <SessionEmit>[];
    if (_id != null && !_ended && now.difference(_lastActivity!) > timeout) {
      out.add(_end('timeout'));
    }
    if (_id == null || _ended && now.difference(_lastActivity!) > timeout) {
      out.addAll(_begin(now, reason: _id == null ? 'launch' : 'timeout'));
    } else if (_ended) {
      _ended = false; // back within the timeout: same session
      out.add((
        name: AnalyticsEvents.sessionResume,
        props: {'away_s': now.difference(_lastActivity!).inSeconds},
        at: now,
      ));
    }
    final isSessionEvent =
        name == AnalyticsEvents.sessionStart ||
        name == AnalyticsEvents.sessionEnd ||
        name == AnalyticsEvents.sessionResume;
    if (!isSessionEvent) {
      _lastActivity = now;
      _events++;
      if (name != AnalyticsEvents.consentGranted) _lastAction = name;
    }
    return out;
  }

  /// App hidden / paused: the exit. Returns the session_end to emit, if any.
  SessionEmit? onBackground(DateTime now) {
    if (_id == null || _ended) return null;
    if (now.difference(_lastActivity!) > timeout) return _end('timeout');
    return _end('background');
  }
}
