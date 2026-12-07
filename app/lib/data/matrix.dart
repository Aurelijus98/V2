// Mažas Matrix klientas (be SDK): prisijungimas per mūsų API (JWT), /sync, kanalai, asmeninės žinutės, draugų grupės.
// Serveris – mūsų Synapse (žr. matrix/start.sh, api/chat.js). Šifravimas išjungtas – tai vieši miestų / temų kanalai ir paprasti pokalbiai.
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'store.dart';

class MxError implements Exception {
  final int status;
  final String code, message;
  MxError(this.status, this.code, this.message);
  @override
  String toString() => message;
}

class Ev {
  final String id, sender, type, body;
  final int ts;
  final Map<String, dynamic> content;
  const Ev({required this.id, required this.sender, required this.type, required this.body, required this.ts, this.content = const {}});
  factory Ev.from(Map j) {
    final c = ((j['content'] as Map?) ?? {}).cast<String, dynamic>();
    return Ev(id: '${j['event_id'] ?? ''}', sender: '${j['sender'] ?? ''}', type: '${j['type'] ?? ''}', body: '${c['body'] ?? ''}',
        ts: (j['origin_server_ts'] as num?)?.toInt() ?? 0, content: c);
  }
  bool get isMessage => type == 'm.room.message' && body.isNotEmpty;
}

class Room {
  final String id;
  String name = '', topic = '', alias = '';
  bool direct = false;
  int unread = 0, members = 0;
  List<String> heroes = [];
  final timeline = <Ev>[]; // seniausi pirmi
  String? prevBatch;
  bool atStart = false;
  final names = <String, String>{}; // userId → rodomas vardas
  String inviter = '';
  Room(this.id);
  Ev? get last { for (var i = timeline.length - 1; i >= 0; i--) { if (timeline[i].isMessage) return timeline[i]; } return null; }
}

class Mx extends ChangeNotifier {
  Store? store;
  String hs = '', token = '', userId = '', server = '', loginName = '';
  String state = 'idle'; // idle | connecting | ready | off | error
  String error = '';
  final rooms = <String, Room>{};
  final invites = <String, Room>{};
  final channels = <Map<String, dynamic>>[]; // oficialūs kanalai
  String? _since;
  bool _loop = false;
  Set<String> _directIds = {};
  final _events = StreamController<(String room, Ev ev)>.broadcast();
  Stream<(String room, Ev ev)> get events => _events.stream;

  String alias(String slug) => '#$slug:$server';
  String nameOf(String room, String user) => rooms[room]?.names[user] ?? _profiles[user] ?? _short(user);
  static String _short(String u) => u.startsWith('@') ? u.substring(1).split(':').first : u;
  final _profiles = <String, String>{};

  Future<dynamic> _call(String method, String path, {Object? body, Map<String, String>? query, Duration timeout = const Duration(seconds: 25)}) async {
    final u = Uri.parse('${hs.endsWith('/') ? hs.substring(0, hs.length - 1) : hs}/_matrix/client/v3$path').replace(queryParameters: query);
    final req = http.Request(method, u)..headers['authorization'] = 'Bearer $token';
    if (body != null) { req.headers['content-type'] = 'application/json'; req.body = jsonEncode(body); }
    final r = await http.Response.fromStream(await http.Client().send(req).timeout(timeout));
    final j = r.body.isEmpty ? null : jsonDecode(utf8.decode(r.bodyBytes));
    if (r.statusCode == 429 && j is Map && j['retry_after_ms'] is num) {
      await Future.delayed(Duration(milliseconds: (j['retry_after_ms'] as num).toInt() + 200));
      return _call(method, path, body: body, query: query, timeout: timeout);
    }
    if (r.statusCode >= 400) throw MxError(r.statusCode, j is Map ? '${j['errcode'] ?? ''}' : '', j is Map ? '${j['error'] ?? 'Chat error'}' : 'Chat error ${r.statusCode}');
    return j;
  }

  /// Prisijungiam (jei reikia) ir paleidžiam /sync
  Future<void> start(Store s) async {
    store = s;
    if (state == 'ready' || state == 'connecting') return;
    state = 'connecting'; error = ''; notifyListeners();
    try {
      if (!s.online) { state = 'off'; notifyListeners(); return; }
      final saved = prefs.getString('mx:session');
      if (saved != null) {
        final j = jsonDecode(saved) as Map;
        hs = '${j['hs']}'; token = '${j['token']}'; userId = '${j['user']}'; server = '${j['server']}';
        try { await _call('GET', '/account/whoami'); } catch (e) { if (e is MxError && e.status == 401) { token = ''; } else { rethrow; } }
      }
      if (token.isEmpty) await _login();
      await setName(myName().isNotEmpty ? myName() : loginName);
      try { channels..clear()..addAll(await s.chatChannels()); } catch (_) {}
      await _sync(initial: true);
      state = 'ready'; notifyListeners();
      _run();
    } catch (e) {
      state = e is _ChatOff ? 'off' : 'error'; error = '$e'; notifyListeners();
    }
  }

  Future<void> _login() async {
    final l = await store!.chatLogin();
    if (l == null) throw _ChatOff();
    hs = l.homeserver; server = l.server; loginName = l.name;
    final r = await http.post(Uri.parse('${hs.endsWith('/') ? hs.substring(0, hs.length - 1) : hs}/_matrix/client/v3/login'),
        headers: {'content-type': 'application/json'},
        body: jsonEncode({'type': 'org.matrix.login.jwt', 'token': l.jwt, 'initial_device_display_name': 'VeroMaps app'}));
    final j = jsonDecode(r.body) as Map;
    if (r.statusCode != 200) throw MxError(r.statusCode, '${j['errcode']}', '${j['error'] ?? 'Chat sign-in failed'}');
    token = '${j['access_token']}'; userId = '${j['user_id']}';
    await prefs.setString('mx:session', jsonEncode({'hs': hs, 'token': token, 'user': userId, 'server': server}));
  }

  static const _filter = '{"room":{"timeline":{"limit":30},"state":{"lazy_load_members":true}},"presence":{"types":[]}}';

  Future<void> _run() async {
    if (_loop) return;
    _loop = true;
    var backoff = 2;
    while (_loop) {
      try {
        await _sync();
        backoff = 2;
      } catch (e) {
        if (e is MxError && e.status == 401) {
          try { token = ''; await _login(); continue; } catch (_) {}
        }
        await Future.delayed(Duration(seconds: backoff));
        backoff = (backoff * 2).clamp(2, 60);
      }
    }
  }

  void stop() => _loop = false;

  /// Rodomas vardas pokalbiuose = vardas programėlėje
  Future<void> setName(String name) async {
    if (name.trim().isEmpty || token.isEmpty) return;
    final path = '/profile/${Uri.encodeComponent(userId)}/displayname';
    try { if ((await _call('GET', path) as Map)['displayname'] == name.trim()) return; } catch (_) {}
    await _call('PUT', path, body: {'displayname': name.trim()}).catchError((_) => null);
  }

  Future<void> _sync({bool initial = false}) async {
    final j = await _call('GET', '/sync', query: {'filter': _filter, 'timeout': initial ? '0' : '30000', 'since': ?_since},
        timeout: const Duration(seconds: 45)) as Map;
    _since = '${j['next_batch']}';
    // kurie kambariai – asmeniniai pokalbiai
    for (final ev in ((j['account_data']?['events'] as List?) ?? const [])) {
      if (ev['type'] == 'm.direct') {
        _directIds = {for (final l in ((ev['content'] as Map?) ?? {}).values) ...(l as List).map((x) => '$x')};
      }
    }
    final join = (j['rooms']?['join'] as Map?) ?? {};
    join.forEach((id, r) {
      final room = rooms[id] ??= Room('$id');
      invites.remove(id);
      for (final e in [...(r['state']?['events'] as List? ?? const []), ...(r['timeline']?['events'] as List? ?? const [])]) {
        _state(room, e as Map);
      }
      final s = (r['summary'] as Map?) ?? {};
      if (s['m.heroes'] is List) room.heroes = (s['m.heroes'] as List).map((x) => '$x').toList();
      if (s['m.joined_member_count'] is num) room.members = (s['m.joined_member_count'] as num).toInt();
      final tl = (r['timeline'] as Map?) ?? {};
      if (tl['limited'] == true) { room.timeline.clear(); room.prevBatch = '${tl['prev_batch']}'; room.atStart = false; }
      room.prevBatch ??= tl['prev_batch'] as String?;
      for (final e in (tl['events'] as List? ?? const [])) {
        final ev = Ev.from(e as Map);
        if (room.timeline.any((x) => x.id == ev.id)) continue;
        room.timeline.add(ev);
        if (!initial && ev.isMessage) _events.add((room.id, ev));
      }
      room.unread = ((r['unread_notifications']?['notification_count']) as num?)?.toInt() ?? room.unread;
      room.direct = _directIds.contains(id);
    });
    final inv = (j['rooms']?['invite'] as Map?) ?? {};
    inv.forEach((id, r) {
      final room = invites[id] ??= Room('$id');
      for (final e in (r['invite_state']?['events'] as List? ?? const [])) {
        _state(room, e as Map);
        if (e['type'] == 'm.room.member' && e['state_key'] == userId) {
          room.inviter = '${e['sender']}';
          room.direct = e['content']?['is_direct'] == true;
        }
      }
    });
    for (final id in ((j['rooms']?['leave'] as Map?) ?? {}).keys) { rooms.remove(id); invites.remove(id); }
    notifyListeners();
  }

  void _state(Room room, Map e) {
    final c = (e['content'] as Map?) ?? {};
    switch (e['type']) {
      case 'm.room.name': room.name = '${c['name'] ?? ''}';
      case 'm.room.topic': room.topic = '${c['topic'] ?? ''}';
      case 'm.room.canonical_alias': room.alias = '${c['alias'] ?? ''}';
      case 'm.room.member':
        final dn = c['displayname'];
        if (dn is String && dn.isNotEmpty) room.names['${e['state_key']}'] = dn;
    }
  }

  /// Kambario pavadinimas sąraše
  String title(Room r) {
    if (r.name.isNotEmpty) return r.name;
    final others = r.heroes.where((h) => h != userId).map((h) => nameOf(r.id, h)).toList();
    if (others.isNotEmpty) return others.join(', ');
    if (r.inviter.isNotEmpty) return nameOf(r.id, r.inviter);
    return 'Chat';
  }

  bool isChannel(Room r) => r.alias.isNotEmpty && channels.any((c) => c['alias'] == r.alias);

  Future<String> join(String idOrAlias) async {
    final j = await _call('POST', '/join/${Uri.encodeComponent(idOrAlias)}', body: {}) as Map;
    final id = '${j['room_id']}';
    if (!rooms.containsKey(id)) await _sync(initial: true).catchError((_) {});
    return id;
  }

  Future<void> leave(String id) async {
    await _call('POST', '/rooms/${Uri.encodeComponent(id)}/leave', body: {});
    rooms.remove(id); invites.remove(id);
    notifyListeners();
  }

  /// Senesnės žinutės (slenkant į viršų)
  Future<void> older(String id) async {
    final room = rooms[id];
    if (room == null || room.atStart) return;
    final j = await _call('GET', '/rooms/${Uri.encodeComponent(id)}/messages', query: {
      'dir': 'b', 'limit': '40', 'from': ?room.prevBatch, 'filter': '{"lazy_load_members":true}',
    }) as Map;
    for (final e in (j['state'] as List? ?? const [])) { _state(room, e as Map); }
    final chunk = [for (final e in (j['chunk'] as List? ?? const [])) Ev.from(e as Map)];
    for (final e in (j['chunk'] as List? ?? const [])) { if (e['type'] == 'm.room.member') _state(room, e as Map); }
    final have = room.timeline.map((e) => e.id).toSet();
    room.timeline.insertAll(0, chunk.reversed.where((e) => !have.contains(e.id)));
    room.prevBatch = j['end'] as String?;
    if (room.prevBatch == null || chunk.isEmpty) room.atStart = true;
    notifyListeners();
  }

  int _txn = DateTime.now().millisecondsSinceEpoch;
  Future<void> send(String id, String text) async {
    await _call('PUT', '/rooms/${Uri.encodeComponent(id)}/send/m.room.message/vm${_txn++}', body: {'msgtype': 'm.text', 'body': text});
  }

  Future<void> markRead(String id) async {
    final room = rooms[id];
    final last = room?.timeline.lastOrNull;
    if (room == null || last == null || room.unread == 0) return;
    room.unread = 0; notifyListeners();
    await _call('POST', '/rooms/${Uri.encodeComponent(id)}/receipt/m.read/${Uri.encodeComponent(last.id)}', body: {}).catchError((_) => null);
  }

  /// Asmeninis pokalbis: jei jau yra – tas pats kambarys
  Future<String> dm(String user) async {
    for (final r in rooms.values) {
      if (r.direct && r.heroes.contains(user)) return r.id;
    }
    final j = await _call('POST', '/createRoom', body: {'preset': 'trusted_private_chat', 'is_direct': true, 'invite': [user]}) as Map;
    final id = '${j['room_id']}';
    // m.direct – kad kiti klientai irgi žinotų, jog tai asmeninis pokalbis
    final direct = <String, List<String>>{};
    try {
      final cur = await _call('GET', '/user/${Uri.encodeComponent(userId)}/account_data/m.direct') as Map;
      cur.forEach((k, v) => direct['$k'] = [for (final x in v as List) '$x']);
    } catch (_) {}
    (direct[user] ??= []).add(id);
    await _call('PUT', '/user/${Uri.encodeComponent(userId)}/account_data/m.direct', body: direct).catchError((_) => null);
    _directIds.add(id);
    await _sync(initial: true).catchError((_) {});
    return id;
  }

  /// Draugų grupė (privati, tik su pakvietimu)
  Future<String> group(String name, List<String> invite) async {
    final j = await _call('POST', '/createRoom', body: {'preset': 'private_chat', 'name': name, 'invite': invite}) as Map;
    await _sync(initial: true).catchError((_) {});
    return '${j['room_id']}';
  }

  Future<void> invite(String room, String user) => _call('POST', '/rooms/${Uri.encodeComponent(room)}/invite', body: {'user_id': user});

  Future<List<({String id, String name})>> people(String q) async {
    final j = await _call('POST', '/user_directory/search', body: {'search_term': q, 'limit': 12}) as Map;
    return [
      for (final u in (j['results'] as List? ?? const []))
        if (u['user_id'] != userId && !'${u['user_id']}'.startsWith('@veromaps:'))
          (id: '${u['user_id']}', name: '${u['display_name'] ?? _short('${u['user_id']}')}'),
    ];
  }
}

class _ChatOff implements Exception {
  @override
  String toString() => 'Chat is not available on this server';
}

final mx = Mx();
