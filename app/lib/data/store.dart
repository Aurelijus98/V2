// Duomenys: mūsų API (PostGIS + Gorse) arba demo režimas (pavyzdinės vietos; balsai ir komentarai lieka telefone).
// Tas pats elgesys kaip svetainės web/src/spots/store.ts.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../format.dart';
import '../models.dart';

class StoreError implements Exception {
  final String message;
  StoreError(this.message);
  @override
  String toString() => message;
}

abstract class Store {
  bool get online; // true – mūsų serveris; false – demo
  Future<int> count();
  Future<FeedPage> feed({required Sort sort, String? category, double? lat, double? lon, String? cursor, int limit = 8});
  Future<Map<String, int>> myVotes(List<String> ids) async => {};
  Future<Spot> get(String id);
  Future<({int score, int myVote})> vote(String id, int value);
  Future<List<Comment>> comments(String id);
  Future<Comment> comment(String id, String body);
  Future<void> report(String id, String reason);
  /// Žemėlapio klaida (kind 'error') arba trūkstama vieta ('place') – moderatoriui
  Future<void> mapReport({required String kind, required String topic, required String name, required String note, required double lat, required double lon});
  /// „For you“ signalai: read (sekundės ekrane), open, share, navigate, like, comment
  void track(String type, String id, [num? value]);
  /// Paieška pagal pavadinimą (paieškos laukas žemėlapyje)
  Future<List<Spot>> search(String q, {int limit = 6});
  /// Kiek vietų kiekvienoje kategorijoje (Explore → Groups)
  Future<Map<String, int>> categoryCounts();
  /// Nauja vieta (Add Spot). [jpeg] – nuotrauka (API ją dar kartą apdoroja ir nuima EXIF).
  Future<Spot> addSpot(NewSpot n);
  /// Pokalbiai (Matrix): ar serveris juos turi, ir prisijungimo žetonas
  Future<ChatLogin?> chatLogin() async => null;
  Future<List<Map<String, dynamic>>> chatChannels() async => [];
  Future<({String userId, String name})?> chatContact(String commentId) async => null;
  String shareUrl(Spot s) => mapBase.replace(queryParameters: {'spot': s.id}).toString();
}

class NewSpot {
  final String title, description, category;
  final double lat, lon;
  final bool approx;
  final DateTime? takenAt;
  final Uint8List photo; // originalas (API)
  final Uint8List? small; // demo: sumažinta kopija telefonui
  final int width, height;
  final String mime;
  const NewSpot({this.mime = 'image/jpeg', required this.title, required this.description, required this.category, required this.lat, required this.lon,
      required this.approx, required this.photo, this.takenAt, this.small, this.width = 0, this.height = 0});
}

class ChatLogin {
  final String jwt, userId, server, homeserver, name;
  const ChatLogin({required this.jwt, required this.userId, required this.server, required this.homeserver, required this.name});
}

// ---- vardas (rodomas prie balsų, komentarų ir nuotraukų) ----
late SharedPreferences prefs;
String myName() => prefs.getString('terra:author') ?? '';
Future<void> setMyName(String n) => prefs.setString('terra:author', n.trim().substring(0, math.min(40, n.trim().length)));

// ---- šios sesijos veiksmai (anonimui – serverio sesijos rekomendacijoms; demo – rikiavimui telefone) ----
const _sessionKey = 'vm-feed-session';
List<Map<String, dynamic>> sessionLog() {
  try { return (jsonDecode(prefs.getString(_sessionKey) ?? '[]') as List).cast<Map<String, dynamic>>(); } catch (_) { return []; }
}
void logEvent(String type, String id, num? value) {
  if (type == 'read' && (value ?? 0) < 6) return; // trumpas žvilgsnis – ne signalas „patinka“
  final l = sessionLog().where((x) => !(x['id'] == id && x['type'] == type)).toList()
    ..add({'type': type, 'id': id, 'value': value, 't': DateTime.now().millisecondsSinceEpoch});
  prefs.setString(_sessionKey, jsonEncode(l.length > 60 ? l.sublist(l.length - 60) : l));
}

Future<Store> connectStore() async {
  prefs = await SharedPreferences.getInstance();
  if (apiBase.isNotEmpty) {
    try {
      final r = await http.get(apiRoot.resolve('api/health')).timeout(const Duration(seconds: 4));
      if (r.statusCode == 200 && (jsonDecode(r.body) as Map)['ok'] == true) return ApiStore();
    } catch (_) {/* nėra serverio → demo */}
  }
  return DemoStore();
}

// ================= API =================
class ApiStore extends Store {
  @override
  bool get online => true;
  String? _token = prefs.getString('terra:token');

  Uri _u(String path) => apiRoot.resolve('api$path');

  Future<String> _auth() async {
    if (_token != null) return _token!;
    final r = await http.post(_u('/auth/guest'), headers: {'content-type': 'application/json'}, body: jsonEncode({'display_name': myName()}));
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode != 200) throw StoreError('${j['error'] ?? 'Sign in failed'}');
    _token = j['token'] as String;
    await prefs.setString('terra:token', _token!);
    return _token!;
  }

  Future<dynamic> _req(String path, {String method = 'GET', Object? body, bool auth = false}) async {
    Future<http.Response> send(String? tok) {
      final h = {if (body != null) 'content-type': 'application/json', if (tok != null) 'authorization': 'Bearer $tok'};
      final req = http.Request(method, _u(path))..headers.addAll(h);
      if (body != null) req.body = jsonEncode(body);
      return http.Client().send(req).then(http.Response.fromStream).timeout(const Duration(seconds: 20));
    }
    var r = await send(auth ? await _auth() : _token);
    if (r.statusCode == 401 && auth) { _token = null; await prefs.remove('terra:token'); r = await send(await _auth()); }
    final j = r.statusCode == 204 || r.body.isEmpty ? null : jsonDecode(utf8.decode(r.bodyBytes));
    if (r.statusCode >= 400) throw StoreError(j is Map ? '${j['error'] ?? 'Request failed'}' : 'Request failed');
    return j;
  }

  Spot _spot(dynamic j) => Spot.fromJson((j as Map).cast<String, dynamic>(), apiRoot);

  @override
  Future<int> count() async => ((await _req('/stats')) as Map)['spots'] as int;

  @override
  Future<FeedPage> feed({required Sort sort, String? category, double? lat, double? lon, String? cursor, int limit = 8}) async {
    Map j;
    if (sort == Sort.foryou) {
      final session = sessionLog().reversed.take(40).toList().reversed.map((e) => {'type': e['type'], 'id': e['id']}).toList();
      j = await _req('/feed/foryou', method: 'POST', body: {'cursor': cursor ?? '', 'limit': limit, 'category': ?category, 'session': session}) as Map;
    } else {
      final q = {'sort': sort.api, 'limit': '$limit', 'cursor': ?cursor, 'category': ?category,
        if (lat != null) 'lat': lat.toStringAsFixed(3), if (lon != null) 'lon': lon.toStringAsFixed(3)};
      j = await _req('/feed?${Uri(queryParameters: q).query}') as Map;
    }
    return FeedPage([for (final s in j['items'] as List) _spot(s)..myVote = 0], j['next'] as String?);
  }

  @override
  Future<Map<String, int>> myVotes(List<String> ids) async {
    if (_token == null || ids.isEmpty) return {};
    try { return ((await _req('/me/votes?ids=${ids.join(',')}')) as Map).map((k, v) => MapEntry('$k', (v as num).toInt())); } catch (_) { return {}; }
  }

  @override
  Future<Spot> get(String id) async => _spot(await _req('/spots/${Uri.encodeComponent(id)}', auth: false));

  @override
  Future<({int score, int myVote})> vote(String id, int value) async {
    final j = await _req('/spots/$id/vote', method: 'POST', body: {'value': value}, auth: true) as Map;
    return (score: (j['score'] as num).toInt(), myVote: (j['my_vote'] as num).toInt());
  }

  @override
  Future<List<Comment>> comments(String id) async => [for (final c in await _req('/spots/$id/comments') as List) Comment.fromJson((c as Map).cast())];

  @override
  Future<Comment> comment(String id, String body) async {
    if (_token != null) await _req('/me', method: 'PATCH', body: {'display_name': myName()}, auth: true).catchError((_) => null);
    return Comment.fromJson((await _req('/spots/$id/comments', method: 'POST', body: {'body': body}, auth: true) as Map).cast());
  }

  @override
  Future<void> report(String id, String reason) async => _req('/report', method: 'POST', body: {'spot_id': id, 'reason': reason});
  @override
  Future<void> mapReport({required String kind, required String topic, required String name, required String note, required double lat, required double lon}) async =>
      _req('/map-report', method: 'POST', body: {'kind': kind, 'topic': topic, 'name': name, 'note': note, 'lat': lat, 'lon': lon});

  @override
  Future<List<Spot>> search(String q, {int limit = 6}) async =>
      [for (final s in ((await _req('/search?${Uri(queryParameters: {'q': q, 'limit': '$limit'}).query}')) as Map)['items'] as List) _spot(s)];

  @override
  Future<Map<String, int>> categoryCounts() async =>
      (((await _req('/stats')) as Map)['categories'] as Map? ?? {}).map((k, v) => MapEntry('$k', (v as num).toInt()));

  @override
  Future<Spot> addSpot(NewSpot n) async {
    Future<http.StreamedResponse> send(String tok) {
      final req = http.MultipartRequest('POST', _u('/spots'))
        ..headers['authorization'] = 'Bearer $tok'
        ..fields.addAll({
          'title': n.title, 'description': n.description, 'category': n.category, 'author': myName(),
          'lat': n.lat.toStringAsFixed(6), 'lon': n.lon.toStringAsFixed(6), 'approx': n.approx ? '1' : '0',
          if (n.takenAt != null) 'taken_at': n.takenAt!.toIso8601String(),
        })
        ..files.add(http.MultipartFile.fromBytes('photo', n.photo, filename: 'photo.${n.mime.split('/').last}', contentType: MediaType.parse(n.mime)));
      return req.send().timeout(const Duration(seconds: 90));
    }
    var r = await send(await _auth());
    if (r.statusCode == 401) { _token = null; await prefs.remove('terra:token'); r = await send(await _auth()); }
    final body = await r.stream.bytesToString();
    final j = body.isEmpty ? null : jsonDecode(body);
    if (r.statusCode >= 400) throw StoreError(j is Map ? '${j['error'] ?? 'Upload failed'}' : 'Upload failed');
    return _spot(j);
  }

  @override
  Future<ChatLogin?> chatLogin() async {
    final st = await _req('/chat/status') as Map;
    if (st['enabled'] != true) return null;
    if (_token != null) await _req('/me', method: 'PATCH', body: {'display_name': myName()}, auth: true).catchError((_) => null);
    final j = await _req('/chat/login', method: 'POST', body: {}, auth: true) as Map;
    final hs = '${j['homeserver'] ?? ''}';
    return ChatLogin(jwt: '${j['jwt']}', userId: '${j['user_id']}', server: '${j['server']}', name: '${j['name'] ?? ''}',
        homeserver: hs.isEmpty ? apiRoot.replace(path: '/').toString() : hs);
  }

  @override
  Future<List<Map<String, dynamic>>> chatChannels() async => [for (final c in await _req('/chat/channels') as List) (c as Map).cast()];

  @override
  Future<({String userId, String name})?> chatContact(String commentId) async {
    final j = await _req('/chat/contact', method: 'POST', body: {'comment_id': commentId}, auth: true) as Map;
    return (userId: '${j['user_id']}', name: '${j['name']}');
  }

  final _evq = <Map<String, dynamic>>[];
  Timer? _evT;
  @override
  void track(String type, String id, [num? value]) {
    logEvent(type, id, value);
    if (_token == null || type == 'like' || type == 'comment') return; // balsai ir komentarai Gorse pasiekia per serverį
    _evq.add({'type': type, 'id': id, 'value': ?value});
    _evT?.cancel();
    _evT = Timer(const Duration(seconds: 4), flushEvents);
  }

  void flushEvents() {
    if (_evq.isEmpty || _token == null) return;
    final events = _evq.take(60).toList();
    _evq.removeRange(0, events.length);
    http.post(_u('/feed/events'), headers: {'content-type': 'application/json', 'authorization': 'Bearer $_token'}, body: jsonEncode({'events': events}))
        .catchError((_) => http.Response('', 0));
  }
}

// ================= DEMO (be serverio) =================
class DemoStore extends Store {
  @override
  bool get online => false;
  List<Spot>? _spots;
  late final Map<String, int> _votes = _read('terra:votes').map((k, v) => MapEntry(k, (v as num).toInt()));
  late final Map<String, List<Comment>> _cmts = _read('terra:comments')
      .map((k, v) => MapEntry(k, [for (final c in v as List) Comment.fromJson((c as Map).cast())]));
  final _base = <String, int>{};
  List<Spot>? _fy;

  Map<String, dynamic> _read(String k) { try { return (jsonDecode(prefs.getString(k) ?? '{}') as Map).cast(); } catch (_) { return {}; } }

  Future<List<Spot>> _load() async {
    if (_spots != null) return _spots!;
    final r = await http.get(mapBase.resolve('seed-spots.json'));
    final seed = jsonDecode(utf8.decode(r.bodyBytes)) as List;
    final out = <Spot>[];
    for (var i = 0; i < seed.length; i++) {
      final s = (seed[i] as Map).cast<String, dynamic>();
      final title = '${s['title']}';
      final day = DateTime.utc(2025, 1, 1).add(Duration(days: (i * 7919) % 300));
      final sp = Spot.fromJson({...s, 'id': 'seed-${i + 1}', 'n': i + 1, 'created_at': day.toIso8601String()}, mapBase);
      _base[sp.id] = 4 + ((title.length * 37 + i * 13) % 60); // pavyzdiniai balsai, kad demo srautas nebūtų tuščias (kaip svetainėje)
      _apply(sp);
      out.add(sp);
    }
    for (final m in _mine) { final sp = Spot.fromJson(m, mapBase); _apply(sp); out.insert(0, sp); }
    return _spots = out;
  }

  // demo režime pridėtos vietos – telefone (nuotrauka sumažinta, kad tilptų)
  late final List<Map<String, dynamic>> _mine = [
    for (final m in (() { try { return jsonDecode(prefs.getString('vm:my-spots') ?? '[]') as List; } catch (_) { return const []; } })())
      (m as Map).cast<String, dynamic>()
  ];

  @override
  Future<List<Spot>> search(String q, {int limit = 6}) async {
    final t = q.trim().toLowerCase();
    if (t.length < 2) return [];
    final all = (await _load()).where((s) => s.title.toLowerCase().contains(t)).toList()
      ..sort((a, b) {
        final pa = a.title.toLowerCase().startsWith(t) ? 0 : 1, pb = b.title.toLowerCase().startsWith(t) ? 0 : 1;
        return pa != pb ? pa - pb : b.score.compareTo(a.score);
      });
    return all.take(limit).toList();
  }

  @override
  Future<Map<String, int>> categoryCounts() async {
    final m = <String, int>{};
    for (final s in await _load()) { m[s.category] = (m[s.category] ?? 0) + 1; }
    return m;
  }

  @override
  Future<Spot> addSpot(NewSpot n) async {
    final all = await _load();
    final img = toDataUrlBytes(n.small ?? n.photo);
    final approx = n.approx || n.category == 'secret';
    var lat = n.lat, lon = n.lon;
    if (approx) { // kaip serveryje: 150–400 m poslinkis
      final rnd = math.Random(), r = (150 + rnd.nextDouble() * 250) / 111320, a = rnd.nextDouble() * 2 * math.pi;
      lat += r * math.sin(a); lon += r * math.cos(a) / math.cos(n.lat * math.pi / 180);
    }
    final j = {
      'id': 'local-${DateTime.now().millisecondsSinceEpoch}', 'n': 0, 'title': n.title, 'description': n.description, 'category': n.category,
      'color': '#556677', 'photo': img, 'thumb': img, 'width': n.width, 'height': n.height, 'lat': lat, 'lon': lon, 'approx': approx,
      'author': myName(), 'taken_at': n.takenAt?.toIso8601String(), 'created_at': DateTime.now().toUtc().toIso8601String(), 'mine': true,
    };
    _mine.insert(0, j);
    try {
      await prefs.setString('vm:my-spots', jsonEncode(_mine));
    } catch (_) {
      _mine.removeAt(0);
      throw StoreError('No space left on this device for more photos');
    }
    final sp = Spot.fromJson(j, mapBase);
    _apply(sp);
    all.insert(0, sp);
    _fy = null;
    return sp;
  }

  /// Telefone pridėtos vietos žemėlapiui (žymekliai su nuotrauka)
  List<Map<String, dynamic>> get mineForMap => [
        for (final m in _mine) {'id': m['id'], 'lon': m['lon'], 'lat': m['lat'], 'img': m['thumb'], 'label': m['title']},
      ];

  void _apply(Spot s) {
    s.myVote = _votes[s.id] ?? 0;
    s.score = (_base[s.id] ?? 0) + s.myVote;
    s.commentsCount = (_cmts[s.id] ?? const []).length;
  }

  @override
  Future<int> count() async => (await _load()).length;

  // „For you“ be serverio: patikę / ilgai žiūrėti / atidaryti → mėgstamos kategorijos ir regionai; jau matytos – gale
  List<Spot> _forYou(List<Spot> arr) {
    const w = {'like': 3.0, 'comment': 3.0, 'share': 3.0, 'navigate': 2.5, 'open': 2.0, 'read': 1.0};
    final cat = <String, double>{}, near = <Spot>[], seen = <String>{};
    final all = _spots!;
    for (final e in sessionLog()) {
      final s = all.where((x) => x.id == e['id']).firstOrNull;
      if (s == null) continue;
      seen.add(s.id);
      final k = w[e['type']] ?? 1;
      cat[s.category] = (cat[s.category] ?? 0) + k;
      if (k >= 2) near.add(s);
    }
    _votes.forEach((id, v) {
      final s = all.where((x) => x.id == id).firstOrNull;
      if (s == null) return;
      seen.add(id);
      cat[s.category] = (cat[s.category] ?? 0) + (v > 0 ? 3 : -3);
      if (v > 0) near.add(s);
    });
    final tot = cat.values.fold<double>(0, (a, b) => a + math.max(0, b)), now = DateTime.now();
    final day = now.millisecondsSinceEpoch ~/ 864e5;
    double jitter(String id) { var h = day; for (final c in id.codeUnits) { h = (h * 31 + c) & 0xffffffff; } return (h % 1000) / 1000; }
    double score(Spot s) {
      final pop = math.log(1 + math.max(0, s.score)) / 4, age = now.difference(DateTime.parse(s.createdAt)).inHours / 24;
      final pref = math.max(0, cat[s.category] ?? 0) / (tot == 0 ? 1 : tot) * 2.2;
      final geo = near.isEmpty ? 0 : near.map((n) => 1 - math.min(1, haversine(n.lat, n.lon, s.lat, s.lon) / 800e3)).reduce(math.max) * 0.8;
      return pop + pref + geo + 0.3 / (1 + age / 30) + jitter(s.id) * 0.6 - (seen.contains(s.id) ? 3 : 0);
    }
    final scored = [for (final s in arr) (score(s), s)]..sort((a, b) => b.$1.compareTo(a.$1));
    return [for (final x in scored) x.$2];
  }

  @override
  Future<FeedPage> feed({required Sort sort, String? category, double? lat, double? lon, String? cursor, int limit = 8}) async {
    var arr = (await _load()).where((s) => category == null || s.category == category).toList();
    final off = math.max(0, int.tryParse(cursor ?? '0') ?? 0);
    if (sort == Sort.foryou) {
      if (cursor == null || cursor.isEmpty) _fy = _forYou(arr); // tvarka fiksuojama visam slinkimui
      final list = _fy ?? _forYou(arr);
      return FeedPage(list.skip(off).take(limit).toList(), off + limit < list.length ? '${off + limit}' : null);
    }
    final now = DateTime.now();
    double ageH(Spot s) => now.difference(DateTime.parse(s.createdAt)).inMinutes / 60;
    if (lat != null && lon != null) { for (final s in arr) { s.distance = haversine(lat, lon, s.lat, s.lon); } }
    arr = [...arr]..sort(switch (sort) {
        Sort.newest => (a, b) => b.createdAt.compareTo(a.createdAt),
        Sort.top => (a, b) => b.score.compareTo(a.score),
        Sort.near when lat != null => (a, b) => a.distance!.compareTo(b.distance!),
        _ => (a, b) => ((b.score + 1) / math.pow(ageH(b) + 2, 0.4)).compareTo((a.score + 1) / math.pow(ageH(a) + 2, 0.4)),
      });
    return FeedPage(arr.skip(off).take(limit).toList(), off + limit < arr.length ? '${off + limit}' : null);
  }

  @override
  Future<Spot> get(String id) async => (await _load()).firstWhere((s) => s.id == id, orElse: () => throw StoreError('Photo not found'));

  @override
  Future<({int score, int myVote})> vote(String id, int value) async {
    final s = await get(id);
    if (value == 0) { _votes.remove(id); } else { _votes[id] = value; }
    await prefs.setString('terra:votes', jsonEncode(_votes));
    _apply(s);
    return (score: s.score, myVote: s.myVote);
  }

  @override
  Future<List<Comment>> comments(String id) async => List.of(_cmts[id] ?? const []);

  @override
  Future<Comment> comment(String id, String body) async {
    final c = Comment(id: '${DateTime.now().millisecondsSinceEpoch}', body: body.trim().substring(0, math.min(1000, body.trim().length)),
        author: myName().isEmpty ? 'Explorer' : myName(), createdAt: DateTime.now().toUtc().toIso8601String(), mine: true);
    (_cmts[id] ??= []).add(c);
    await prefs.setString('terra:comments', jsonEncode(_cmts.map((k, v) => MapEntry(k, [for (final x in v) x.toJson()]))));
    _apply(await get(id));
    return c;
  }

  @override
  Future<void> report(String id, String reason) async {}

  /// Demo be serverio: pranešimas lieka šiame įrenginyje (vm:map-reports)
  @override
  Future<void> mapReport({required String kind, required String topic, required String name, required String note, required double lat, required double lon}) async {
    final l = (jsonDecode(prefs.getString('vm:map-reports') ?? '[]') as List)
      ..add({'kind': kind, 'topic': topic, 'name': name, 'note': note, 'lat': lat, 'lon': lon, 'at': DateTime.now().toUtc().toIso8601String()});
    await prefs.setString('vm:map-reports', jsonEncode(l.length > 50 ? l.sublist(l.length - 50) : l));
  }

  @override
  void track(String type, String id, [num? value]) => logEvent(type, id, value);
}

String toDataUrlBytes(Uint8List b) => 'data:image/jpeg;base64,${base64Encode(b)}';
