// Srautas (kaip svetainės web/src/ui/feed.ts): vertikalus slinkimas po vieną nuotrauką, ✨ For you / 🔥 Hot / 🆕 New / 🏆 Top / 📍 Near me,
// kategorijos, ▲▼, komentarai, dalinimasis, „Map“. Dvigubas bakstelėjimas ant nuotraukos = ▲. Kiek laiko vieta buvo ekrane → „For you“.
import 'dart:async';

import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';

import '../data/local.dart';
import '../data/store.dart';
import '../format.dart';
import '../models.dart';
import 'photo.dart';
import 'place_sheet.dart';
import 'widgets.dart';

class FeedScreen extends StatefulWidget {
  final Store store;
  final void Function(Spot s) onMap;
  final void Function(Spot s, bool comments) onOpen;
  const FeedScreen({super.key, required this.store, required this.onMap, required this.onOpen});
  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen> {
  Sort _sort = Sort.foryou;
  String? _cat;
  final _items = <Spot>[];
  String? _next = '';
  bool _busy = false;
  int _gen = 0, _page = 0;
  ({double lat, double lon})? _loc;
  final _pages = PageController();
  // kiek laiko kortelė buvo ekrane
  String? _shownId;
  DateTime? _shownAt;

  Store get store => widget.store;

  @override
  void initState() {
    super.initState();
    _more();
  }

  @override
  void dispose() { _flushRead(); _pages.dispose(); super.dispose(); }

  void _flushRead() {
    if (_shownId != null && _shownAt != null) {
      final secs = DateTime.now().difference(_shownAt!).inMilliseconds / 1000;
      if (secs >= 1) store.track('read', _shownId!, secs.round());
    }
    _shownId = null; _shownAt = null;
  }

  void _onPage(int i) {
    _flushRead();
    _page = i;
    if (i < _items.length) { _shownId = _items[i].id; _shownAt = DateTime.now(); }
    if (i >= _items.length - 3) _more();
  }

  Future<void> _more() async {
    if (_busy || _next == null) return;
    _busy = true;
    final my = _gen;
    try {
      final r = await store.feed(sort: _sort, category: _cat, lat: _loc?.lat, lon: _loc?.lon, cursor: _next!.isEmpty ? null : _next, limit: 8);
      if (my != _gen || !mounted) return;
      // stranica vieša ir kešuojama; mano balsai ateina atskirai ir uždega rodykles
      store.myVotes([for (final s in r.items) s.id]).then((v) {
        for (final s in r.items) { final m = v[s.id]; if (m != null) voteBus.add((s.id, s.score, m)); }
      });
      setState(() { _items.addAll(r.items); _next = r.next; });
      if (_shownId == null && _items.isNotEmpty) _onPage(_page);
    } catch (e) {
      if (mounted) toast(context, 'Could not load the feed: $e');
    } finally {
      _busy = false;
    }
  }

  Future<void> _reset() async {
    _flushRead();
    _gen++;
    setState(() { _items.clear(); _next = ''; _busy = false; _page = 0; });
    if (_pages.hasClients) _pages.jumpToPage(0);
    if (_sort == Sort.near && _loc == null) _loc = await _locate();
    _more();
  }

  Future<({double lat, double lon})?> _locate() async {
    try {
      var p = await Geolocator.checkPermission();
      if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
      final pos = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(timeLimit: Duration(seconds: 8)));
      return (lat: pos.latitude, lon: pos.longitude);
    } catch (_) {
      if (mounted) toast(context, 'Location unavailable – showing all places');
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return Container(
      color: C.bg,
      child: Stack(children: [
        if (_items.isEmpty && _next == null)
          const Center(child: Text('No places here yet.\nBe the first to add one with ＋', textAlign: TextAlign.center, style: TextStyle(color: C.muted, fontSize: 16)))
        else if (_items.isEmpty)
          const Center(child: CircularProgressIndicator())
        else
          PageView.builder(
            controller: _pages,
            scrollDirection: Axis.vertical,
            onPageChanged: _onPage,
            itemCount: _items.length + (_next == null ? 1 : 0),
            itemBuilder: (_, i) => i >= _items.length
                ? const Center(child: Text('You reached the end · add your own place ＋', style: TextStyle(color: C.muted)))
                : FeedCard(key: ValueKey(_items[i].id), spot: _items[i], store: store, onMap: widget.onMap, onOpen: widget.onOpen),
          ),
        // rikiavimas ir kategorijos
        Positioned(
          top: top + 64, left: 0, right: 0,
          child: Column(children: [
            _chips([for (final s in Sort.values) ChipButton(s.label, on: _sort == s, onTap: () { if (_sort != s) { setState(() => _sort = s); _reset(); } })]),
            const SizedBox(height: 8),
            _chips([
              ChipButton('All', on: _cat == null, onTap: () { if (_cat != null) { setState(() => _cat = null); _reset(); } }),
              for (final c in categories.where((c) => c.id != 'other'))
                ChipButton('${c.icon} ${c.label}', on: _cat == c.id, onTap: () { if (_cat != c.id) { setState(() => _cat = c.id); _reset(); } }),
            ]),
          ]),
        ),
      ]),
    );
  }

  Widget _chips(List<Widget> c) => SizedBox(
        height: 38,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          itemCount: c.length,
          separatorBuilder: (_, _) => const SizedBox(width: 8),
          itemBuilder: (_, i) => c[i],
        ),
      );
}

class FeedCard extends StatefulWidget {
  final Spot spot;
  final Store store;
  final void Function(Spot s) onMap;
  final void Function(Spot s, bool comments) onOpen;
  const FeedCard({super.key, required this.spot, required this.store, required this.onMap, required this.onOpen});
  @override
  State<FeedCard> createState() => _FeedCardState();
}

class _FeedCardState extends State<FeedCard> with SingleTickerProviderStateMixin {
  final _vote = GlobalKey<VoteWidgetState>();
  late final _burst = AnimationController(vsync: this, duration: const Duration(milliseconds: 650));
  bool _open = false;
  Spot get s => widget.spot;

  @override
  void dispose() { _burst.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final c = catOf(s.category);
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Stack(fit: StackFit.expand, children: [
      // fonas – ta pati nuotrauka, išplauta (kad vertikalios ir horizontalios atrodytų gražiai)
      Container(color: hexColor(s.color)),
      Opacity(opacity: .45, child: Photo(s.thumb)),
      GestureDetector(
        onDoubleTap: () { _vote.currentState?.upvote(); _burst.forward(from: 0); },
        child: Photo(s.photoM, placeholder: s.thumb, fit: BoxFit.contain),
      ),
      IgnorePointer(
        child: AnimatedBuilder(
          animation: _burst,
          builder: (_, _) => _burst.isAnimating
              ? Center(child: Opacity(opacity: (1 - _burst.value).clamp(0, 1), child: Transform.scale(scale: .6 + _burst.value, child: const Text('▲', style: TextStyle(fontSize: 120, color: C.acc)))))
              : const SizedBox(),
        ),
      ),
      // tamsus gradientas apačioje – tekstas visada įskaitomas
      const IgnorePointer(
        child: DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
            stops: [0, .55, 1], colors: [Color(0x00000000), Color(0x00000000), Color(0xD9000000)]))),
      ),
      Positioned(
        left: 16, right: 84, bottom: bottom + 18,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Wrap(spacing: 6, runSpacing: 6, children: [
            Tag('${c.icon} ${c.label}'),
            if (s.approx) const Tag('≈ approx. location', dim: true),
            if (s.distance != null) Tag(fmtDist(s.distance), dim: true),
          ]),
          const SizedBox(height: 8),
          GestureDetector(
            onTap: () => widget.onOpen(s, false),
            child: Text(s.title, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, height: 1.15, shadows: [Shadow(blurRadius: 12, color: Colors.black)])),
          ),
          const SizedBox(height: 4),
          Text('${(s.author ?? '').isNotEmpty ? '${s.author} · ' : ''}${ago(s.createdAt)}', style: const TextStyle(color: Color(0xFFD5DCEC), fontSize: 14)),
          if ((s.description ?? '').isNotEmpty) ...[
            const SizedBox(height: 6),
            GestureDetector(
              onTap: () => setState(() => _open = !_open),
              child: Text(tidy(s.description!), maxLines: _open ? 12 : 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, height: 1.4)),
            ),
          ],
        ]),
      ),
      // dešinė juosta: ▲▼, komentarai, dalintis, žemėlapis
      Positioned(
        right: 10, bottom: bottom + 18,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          VoteWidget(key: _vote, spot: s, store: widget.store, vertical: true),
          const SizedBox(height: 14),
          _RailBtn(icon: '💬', label: fmtNum(s.commentsCount), onTap: () => widget.onOpen(s, true)),
          ListenableBuilder(listenable: local, builder: (context, _) {
            final on = local.isSaved(s.id);
            return _RailBtn(icon: on ? '★' : '☆', label: on ? 'Saved' : 'Save', onTap: () async {
              final now = await local.toggleSave(s);
              if (now) widget.store.track('like', s.id);
              if (context.mounted) toast(context, now ? 'Saved – find it in Explore → Saved' : 'Removed from Saved');
            });
          }),
          _RailBtn(icon: '↗', label: 'Share', onTap: () { widget.store.track('share', s.id); sharePlace(context, widget.store, s); }),
          _RailBtn(icon: '🌍', label: 'Map', onTap: () => widget.onMap(s)),
        ]),
      ),
    ]);
  }
}

class _RailBtn extends StatelessWidget {
  final String icon, label;
  final VoidCallback onTap;
  const _RailBtn({required this.icon, required this.label, required this.onTap});
  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Column(children: [
            Container(width: 46, height: 46, alignment: Alignment.center,
                decoration: const BoxDecoration(color: Color(0x40000000), shape: BoxShape.circle),
                child: Text(icon, style: const TextStyle(fontSize: 22, color: Colors.white))),
            const SizedBox(height: 3),
            Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, shadows: [Shadow(blurRadius: 6, color: Colors.black)])),
          ]),
        ),
      );
}
