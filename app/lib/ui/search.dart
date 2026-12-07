// Paieška: mūsų vietos (pagal pavadinimą) + miestai, gatvės, adresai (Photon). Paskutinės paieškos – telefone.
import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../data/geocode.dart';
import '../data/store.dart';
import '../format.dart';
import '../models.dart';
import 'photo.dart';
import 'widgets.dart';

sealed class SearchHit {}

class SpotHit extends SearchHit { final Spot spot; SpotHit(this.spot); }

class PlaceHit extends SearchHit { final Place place; PlaceHit(this.place); }

Future<SearchHit?> openSearch(BuildContext context, Store store, {double? lat, double? lon}) => Navigator.of(context)
    .push<SearchHit>(PageRouteBuilder(
      opaque: false,
      barrierColor: const Color(0xCC03050B),
      pageBuilder: (_, _, _) => SearchPage(store: store, lat: lat, lon: lon),
      transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
    ));

class SearchPage extends StatefulWidget {
  final Store store;
  final double? lat, lon;
  const SearchPage({super.key, required this.store, this.lat, this.lon});
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _q = TextEditingController();
  Timer? _t;
  int _gen = 0;
  List<Spot> _spots = [];
  List<Place> _places = [];
  bool _busy = false;
  String? _err;

  List<Map<String, dynamic>> get _recent {
    try { return (jsonDecode(prefs.getString('vm:recent-search') ?? '[]') as List).cast<Map<String, dynamic>>(); } catch (_) { return []; }
  }

  void _remember(Map<String, dynamic> m) {
    final l = _recent.where((x) => x['name'] != m['name']).toList()..insert(0, m);
    prefs.setString('vm:recent-search', jsonEncode(l.take(8).toList()));
  }

  @override
  void dispose() { _t?.cancel(); _q.dispose(); super.dispose(); }

  void _changed(String v) {
    _t?.cancel();
    _t = Timer(const Duration(milliseconds: 280), () => _run(v.trim()));
  }

  Future<void> _run(String q) async {
    final my = ++_gen;
    if (q.length < 2) { setState(() { _spots = []; _places = []; _busy = false; _err = null; }); return; }
    setState(() { _busy = true; _err = null; });
    final a = widget.store.search(q).catchError((_) => <Spot>[]);
    final b = searchPlaces(q, lat: widget.lat, lon: widget.lon).then<List<Place>?>((x) => x).catchError((_) => null);
    final spots = await a, places = await b;
    if (my != _gen || !mounted) return;
    setState(() {
      _spots = spots; _places = places ?? []; _busy = false;
      _err = places == null ? 'Place search is not reachable right now – showing VeroMaps places only.' : null;
    });
  }

  void _pickSpot(Spot s) { _remember({'name': s.title, 'spot': s.id}); Navigator.pop(context, SpotHit(s)); }
  void _pickPlace(Place p) {
    _remember({'name': p.name, 'detail': p.detail, 'kind': p.kind, 'lat': p.lat, 'lon': p.lon, 'bbox': ?p.bbox});
    Navigator.pop(context, PlaceHit(p));
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top, q = _q.text.trim();
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: EdgeInsets.fromLTRB(12, top > 0 ? 6 : 12, 12, 8),
            child: Glass(
              radius: 18,
              padding: const EdgeInsets.fromLTRB(4, 2, 4, 2),
              child: Row(children: [
                IconButton(icon: const Icon(Icons.arrow_back), tooltip: 'Back', onPressed: () => Navigator.pop(context)),
                Expanded(child: TextField(
                  controller: _q, autofocus: true, onChanged: (v) { setState(() {}); _changed(v); },
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) { if (_spots.isNotEmpty) { _pickSpot(_spots.first); } else if (_places.isNotEmpty) { _pickPlace(_places.first); } },
                  style: const TextStyle(fontSize: 17),
                  decoration: const InputDecoration(hintText: 'Search places…', border: InputBorder.none),
                )),
                if (_busy) const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))),
                if (q.isNotEmpty && !_busy) IconButton(icon: const Icon(Icons.close), tooltip: 'Clear', onPressed: () { _q.clear(); _run(''); }),
              ]),
            ),
          ),
          Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 24), children: [
            if (q.length < 2) ..._recentList(),
            if (_spots.isNotEmpty) ...[
              _head('On VeroMaps'),
              for (final s in _spots)
                _row(
                  leading: ClipRRect(borderRadius: BorderRadius.circular(10), child: SizedBox(width: 46, height: 46, child: Container(color: hexColor(s.color), child: Photo(s.thumb)))),
                  title: s.title, sub: '${catOf(s.category).icon} ${catOf(s.category).label}${widget.lat != null ? ' · ${fmtDist(haversine(widget.lat!, widget.lon!, s.lat, s.lon))}' : ''}',
                  onTap: () => _pickSpot(s),
                ),
            ],
            if (_places.isNotEmpty) ...[
              _head('Places'),
              for (final p in _places)
                _row(leading: _icon(p.icon), title: p.name, sub: p.detail.isEmpty ? p.kind : p.detail, onTap: () => _pickPlace(p)),
            ],
            if (_err != null) Padding(padding: const EdgeInsets.all(12), child: Text(_err!, style: const TextStyle(color: C.muted))),
            if (q.length >= 2 && !_busy && _spots.isEmpty && _places.isEmpty && _err == null)
              const Padding(padding: EdgeInsets.all(24), child: Text('Nothing found. Try another name.', textAlign: TextAlign.center, style: TextStyle(color: C.muted))),
            if (_places.isNotEmpty)
              const Padding(padding: EdgeInsets.only(top: 14), child: Text('Place search: Photon · © OpenStreetMap contributors', textAlign: TextAlign.center, style: TextStyle(color: C.muted, fontSize: 12))),
          ])),
        ]),
      ),
    );
  }

  List<Widget> _recentList() {
    final r = _recent;
    if (r.isEmpty) {
      return [const Padding(padding: EdgeInsets.all(28), child: Text('Search for a city, street, address\nor a place shared on VeroMaps',
          textAlign: TextAlign.center, style: TextStyle(color: C.muted, height: 1.4)))];
    }
    return [
      Row(children: [
        _head('Recent'), const Spacer(),
        TextButton(onPressed: () { prefs.remove('vm:recent-search'); setState(() {}); }, child: const Text('Clear')),
      ]),
      for (final m in r)
        _row(leading: _icon(m['spot'] != null ? '📷' : '🕘'), title: '${m['name']}', sub: '${m['detail'] ?? ''}', onTap: () async {
          if (m['spot'] != null) {
            try { final s = await widget.store.get('${m['spot']}'); if (mounted) Navigator.pop(context, SpotHit(s)); } catch (_) { if (mounted) toast(context, 'Photo not found'); }
          } else {
            final b = (m['bbox'] as List?)?.map((x) => (x as num).toDouble()).toList();
            _pickPlace(Place(name: '${m['name']}', detail: '${m['detail'] ?? ''}', kind: '${m['kind'] ?? ''}',
                lat: (m['lat'] as num).toDouble(), lon: (m['lon'] as num).toDouble(), bbox: b));
          }
        }),
    ];
  }

  Widget _head(String t) => Padding(padding: const EdgeInsets.fromLTRB(6, 12, 6, 6),
      child: Text(t.toUpperCase(), style: const TextStyle(color: C.muted, fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: .8)));
  Widget _icon(String e) => Container(width: 46, height: 46, alignment: Alignment.center,
      decoration: BoxDecoration(color: const Color(0x1AFFFFFF), borderRadius: BorderRadius.circular(10)), child: Text(e, style: const TextStyle(fontSize: 20)));
  Widget _row({required Widget leading, required String title, required String sub, required VoidCallback onTap}) => Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Row(children: [
              leading, const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                if (sub.isNotEmpty) Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: C.muted, fontSize: 13)),
              ])),
            ]),
          ),
        ),
      );
}
