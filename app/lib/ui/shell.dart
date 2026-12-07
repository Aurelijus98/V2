// Pagrindinis ekranas (išvaizda – kaip senajame VeroMaps): gaublys visame ekrane, apačioje meniu
// ▦ (šoninis meniu) · EXPLORE · MAP · CHAT · PROFILE. Žemėlapyje: paieška, orai, įrankių juosta dešinėje, ＋.
// Vietos kortelė – apatinis skydelis (telefone) arba šoninis (plačiame ekrane). Navigacijos metu viskas pasislepia.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';
import 'package:share_plus/share_plus.dart';

import '../config.dart';
import '../data/geocode.dart';
import '../data/local.dart';
import '../data/matrix.dart';
import '../data/store.dart';
import '../data/weather.dart';
import '../format.dart';
import '../map/map_controller.dart';
import '../map/map_view.dart';
import '../models.dart';
import 'add.dart';
import 'chat.dart';
import 'explore.dart';
import 'home.dart';
import 'menu.dart';
import 'place_sheet.dart';
import 'search.dart';
import 'weather_panel.dart';
import 'widgets.dart';

enum Tab { explore, map, chat, profile }

class Shell extends StatefulWidget {
  final Store store;
  /// Ką daryti atėjus iš pagrindinio puslapio (Start exploring / Browse the feed / Add a photo / atspaudas)
  final HomeAction? initial;
  const Shell({super.key, required this.store, this.initial});
  @override
  State<Shell> createState() => _ShellState();
}

class _Pick {
  final String title, button;
  final Completer<({double lat, double lon})?> done = Completer();
  _Pick(this.title, this.button);
}

class _ShellState extends State<Shell> {
  final map = appMap;
  final _scaffold = GlobalKey<ScaffoldState>();
  final _explore = GlobalKey<ExploreScreenState>();
  final _chat = GlobalKey<ChatScreenState>();
  final _sheet = DraggableScrollableController();
  Tab _tab = Uri.base.queryParameters['view'] == 'feed' ? Tab.explore : Tab.map;
  late final Set<Tab> _started = {Tab.map, _tab};
  Spot? _open;
  bool _openComments = false, _fromFeed = false, _showPins = true, _wasReady = false;
  _Pick? _pick;
  Weather? _wx;
  ({double lat, double lon})? _wxAt;
  Timer? _wxT, _tick;
  final _subs = <StreamSubscription>[];
  final _carAlerts = <String>{};

  Store get store => widget.store;
  bool _wide(BuildContext c) => MediaQuery.sizeOf(c).width >= 760;

  @override
  void initState() {
    super.initState();
    map.addListener(_onMap);
    local.addListener(_syncPins);
    _subs.add(map.spotTaps.listen((id) { if (_open?.id != id) _show(id); }));
    _subs.add(map.deselects.listen((_) { if (_open != null && !_fromFeed) _close(deselect: false); }));
    _subs.add(map.pinTaps.listen(_pinTap));
    _sheet.addListener(_onSheet);
    _tick = Timer.periodic(const Duration(seconds: 30), (_) => _carCheck());
    final deep = Uri.base.queryParameters['spot'];
    if (deep != null) WidgetsBinding.instance.addPostFrameCallback((_) => _show(deep, fly: true));
    final first = widget.initial;
    if (first != null) WidgetsBinding.instance.addPostFrameCallback((_) => _fromHome(first));
    _syncPins();
  }

  @override
  void dispose() {
    for (final s in _subs) { s.cancel(); }
    map.removeListener(_onMap);
    local.removeListener(_syncPins);
    _sheet.dispose();
    _wxT?.cancel();
    _tick?.cancel();
    super.dispose();
  }

  void _onMap() {
    if (!mounted) return;
    if (map.ready && !_wasReady) { _wasReady = true; _syncPins(); }
    _weatherSoon();
    setState(() {});
  }

  // ---------- asmeniniai taškai, mašina, telefone pridėtos vietos ----------
  void _syncPins() {
    final s = store;
    map.pins([...local.mapPins(show: _showPins), if (s is DemoStore) ...s.mineForMap]);
    if (mounted) setState(() {});
  }

  Future<void> _pinTap(String id) async {
    if (id.startsWith('local-')) { _show(id); return; }
    if (id == 'car') { _carSheet(); return; }
    final pin = local.pins.where((p) => 'pin:${p.id}' == id).firstOrNull;
    if (pin == null) return;
    final a = await showModalBottomSheet<String>(
      context: context, backgroundColor: const Color(0xFF111626),
      builder: (c) => SafeArea(child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Text(pin.icon, style: const TextStyle(fontSize: 30)), const SizedBox(width: 12),
            Expanded(child: Text(pin.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)))]),
          const SizedBox(height: 4),
          Text('Private pin · ${fmtCoord(pin.lat, pin.lon)}', style: const TextStyle(color: C.muted)),
          const SizedBox(height: 14),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.icon(onPressed: () => Navigator.pop(c, 'go'), icon: const Icon(Icons.near_me_outlined), label: const Text('Directions')),
            OutlinedButton.icon(onPressed: () => Navigator.pop(c, 'copy'), icon: const Icon(Icons.copy), label: const Text('Copy coordinates')),
            OutlinedButton.icon(onPressed: () => Navigator.pop(c, 'del'), icon: const Icon(Icons.delete_outline), label: const Text('Delete')),
          ]),
        ]),
      )),
    );
    if (!mounted) return;
    switch (a) {
      case 'go': await ensureLocationPermission(); map.directions(pin.lon, pin.lat, pin.name, '');
      case 'copy': await Clipboard.setData(ClipboardData(text: '${pin.lat.toStringAsFixed(5)}, ${pin.lon.toStringAsFixed(5)}')); if (mounted) toast(context, 'Coordinates copied');
      case 'del': await local.removePin(pin.id);
    }
  }

  Future<void> _carSheet() async {
    final car = local.car;
    if (car == null) return;
    final a = await showModalBottomSheet<String>(
      context: context, backgroundColor: const Color(0xFF111626),
      builder: (c) => SafeArea(child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('🚗  My car', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(carLeft(car), style: TextStyle(color: car.until != null && car.until!.isBefore(DateTime.now()) ? C.acc2 : C.muted, fontWeight: FontWeight.w600)),
          if (car.note.isNotEmpty) Text(car.note, style: const TextStyle(color: C.muted)),
          const SizedBox(height: 14),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.icon(onPressed: () => Navigator.pop(c, 'go'), icon: const Icon(Icons.directions_walk), label: const Text('Walk to car')),
            OutlinedButton.icon(onPressed: () => Navigator.pop(c, 'left'), icon: const Icon(Icons.check), label: const Text('I left')),
          ]),
        ]),
      )),
    );
    if (!mounted) return;
    if (a == 'go') { await ensureLocationPermission(); map.directions(car.lon, car.lat, 'My car', ''); }
    if (a == 'left') await local.park(null);
  }

  void _carCheck() {
    final car = local.car;
    if (car == null || car.until == null || !mounted) { if (mounted) setState(() {}); return; }
    final left = car.until!.difference(DateTime.now()), key = car.parked.toIso8601String();
    if (left.inMinutes <= 10 && left.inMinutes > 0 && _carAlerts.add('$key-10')) {
      HapticFeedback.heavyImpact();
      toast(context, '⏰ Parking meter: ${left.inMinutes} min left', ms: 6000);
    } else if (left.isNegative && _carAlerts.add('$key-0')) {
      HapticFeedback.heavyImpact();
      toast(context, '⏰ Parking meter expired', ms: 8000);
    }
    setState(() {});
  }

  // ---------- orai (žemėlapio centre) ----------
  void _weatherSoon() {
    if (map.lat == null || map.zoom < 5) { if (_wx != null && map.zoom < 4) setState(() => _wx = null); return; }
    final at = _wxAt;
    if (at != null && haversine(at.lat, at.lon, map.lat!, map.lon!) < 15000 && _wx != null) return;
    _wxT?.cancel();
    _wxT = Timer(const Duration(milliseconds: 1200), () async {
      final la = map.lat!, lo = map.lon!;
      try {
        final w = await fetchWeather(la, lo);
        if (mounted) setState(() { _wx = w; _wxAt = (lat: la, lon: lo); });
      } catch (_) {/* be orų ženkliuko */}
    });
  }

  Future<void> _openWeather() async {
    final la = map.lat ?? _wx?.lat, lo = map.lon ?? _wx?.lon;
    if (la == null || lo == null) return;
    final name = await reversePlace(la, lo).timeout(const Duration(seconds: 3), onTimeout: () => '');
    if (mounted) await showWeather(context, la, lo, name);
  }

  // ---------- vietos kortelė ----------
  Future<void> _show(String id, {bool fly = false, bool comments = false, bool fromFeed = false}) async {
    final Spot s;
    try { s = await store.get(id); } catch (_) { if (mounted) toast(context, 'Photo not found'); return; }
    if (!mounted) return;
    setState(() { _open = s; _openComments = comments; _fromFeed = fromFeed; });
    if (fromFeed) return; // virš srauto: žemėlapis nejudinamas
    final size = MediaQuery.sizeOf(context);
    if (_wide(context)) { map.sheet(0, right: 420); } else { map.sheet(size.height * 0.6); }
    if (id.startsWith('local-')) { if (fly) map.view(s.lon, s.lat, 15.5, pad: true); } else if (fly) { map.open(id, fly: true); }
  }

  void _close({bool deselect = true}) {
    if (_open == null) return;
    final fromFeed = _fromFeed;
    setState(() => _open = null);
    if (!fromFeed && deselect) map.deselect();
  }

  double _lastReported = -1;
  void _onSheet() {
    if (!_sheet.isAttached || _open == null) return;
    final sz = _sheet.size;
    if (sz < 0.22) { _close(); return; }
    final h = MediaQuery.sizeOf(context).height * sz;
    if (!_fromFeed && (h - _lastReported).abs() > 40) { _lastReported = h; map.sheet(h); }
  }

  void _flyTo(Spot s) {
    store.track('navigate', s.id);
    setState(() { _open = null; _tab = Tab.map; });
    map.sheet(0);
    if (s.id.startsWith('local-')) { map.view(s.lon, s.lat, 15.5); return; }
    map.open(s.id); // paryškintas žymeklis lieka – aišku, kur atskridai
    map.fly(s.lon, s.lat);
  }

  Future<void> _directions(Spot s) async {
    store.track('navigate', s.id);
    setState(() { _open = null; _tab = Tab.map; });
    map.sheet(0);
    await ensureLocationPermission();
    map.directions(s.lon, s.lat, s.title, s.id.startsWith('local-') ? '' : s.id);
  }

  void _setTab(Tab t) {
    if (t == _tab) { if (t == Tab.map && _open == null) return; }
    setState(() { _tab = t; _started.add(t); if (_open != null && (t == Tab.map ? _fromFeed : true)) _open = null; });
    if (t != Tab.map) map.deselect();
  }

  // ---------- pagrindinis puslapis (▦ → About VeroMaps, logotipas) ----------
  void _openHome() => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (c) => HomePage(store: store, onEnter: (a) { Navigator.of(c).pop(); _fromHome(a); }),
      ));

  void _fromHome(HomeAction a) {
    if (!mounted) return;
    switch (a) {
      case HomeStart():
        _setTab(Tab.map);
      case HomeFeed():
        _setTab(Tab.explore);
      case HomeAdd():
        _setTab(Tab.map);
        _addSpot(SpotDraft());
      case HomeFly(:final spot):
        _setTab(Tab.map);
        _show(spot.id, fly: true);
    }
  }

  // ---------- vietos parinkimas žemėlapyje (Add Pin, Pick on map, pranešimai apie žemėlapį) ----------
  Future<({double lat, double lon})?> _pickLocation(String title, String button) {
    _pick?.done.complete(null);
    final p = _Pick(title, button);
    setState(() { _pick = p; _open = null; _tab = Tab.map; });
    map.deselect();
    return p.done.future.whenComplete(() { if (mounted && _pick == p) setState(() => _pick = null); });
  }

  // ---------- ＋ ----------
  Future<void> _add() async {
    final a = await showAddMenu(context);
    if (!mounted || a == null) return;
    switch (a) {
      case AddAction.spot:
        await _addSpot(SpotDraft());
      case AddAction.pin:
        final p = await _pickLocation('Move the map to place your pin', 'Place pin here');
        if (p == null || !mounted) return;
        final pin = await pinDialog(context, p.lat, p.lon);
        if (pin != null) { await local.addPin(pin); if (mounted) toast(context, 'Pin saved – only you can see it'); }
      case AddAction.car:
        var at = await currentPosition(context);
        final gps = at != null;
        if (!mounted) return;
        if (at == null) {
          toast(context, 'GPS unavailable – choose the place on the map');
          at = await _pickLocation('Move the map to where your car is', 'Car is here');
          if (at == null || !mounted) return;
        }
        final car = await parkDialog(context, at.lat, at.lon, gps: gps);
        if (car != null) { await local.park(car); map.view(car.lon, car.lat, 17); if (mounted) toast(context, 'Car location saved'); }
      case AddAction.suggest:
      case AddAction.report:
        final p = await _pickLocation(a == AddAction.suggest ? 'Move the map to the missing place' : 'Move the map to the mistake', 'Continue');
        if (p == null || !mounted) return;
        await _report(a == AddAction.suggest, p.lat, p.lon);
    }
  }

  Future<void> _report(bool place, double lat, double lon) async {
    final sent = await mapReportSheet(context, store, place: place, lat: lat, lon: lon);
    if (sent && mounted) toast(context, store.online ? 'Thanks – a moderator will check it' : 'Saved on this device (demo has no server)');
  }

  Future<void> _addSpot(SpotDraft d) async {
    final r = await Navigator.of(context).push<AddSpotResult>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => AddSpotPage(store: store, draft: d)));
    if (!mounted || r == null) return;
    switch (r) {
      case PickOnMap(:final draft):
        if (draft.lat != null) map.view(draft.lon!, draft.lat!, 16);
        final p = await _pickLocation('Move the map to where the photo was taken', 'Use this place');
        if (p != null) { draft.lat = p.lat; draft.lon = p.lon; draft.where = 'Chosen on the map'; }
        if (mounted) await _addSpot(draft);
      case AddedSpot(:final spot):
        toast(context, store.online ? 'Published – thank you!' : 'Saved on this device');
        if (store.online) { map.refresh(); } else { _syncPins(); }
        setState(() => _tab = Tab.map);
        _show(spot.id, fly: true);
    }
  }

  // ---------- įrankiai ----------
  void _layers() => showModalBottomSheet<void>(
        context: context, backgroundColor: const Color(0xFF111626),
        builder: (c) => StatefulBuilder(builder: (c, set) => SafeArea(child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Map layers', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            Row(children: [
              _layerCard('🗺️', 'Map', !map.satellite, () { if (map.satellite) map.toggleSatellite(); Navigator.pop(c); }),
              const SizedBox(width: 10),
              _layerCard('🛰️', 'Satellite', map.satellite, () { if (!map.satellite) map.toggleSatellite(); Navigator.pop(c); }),
            ]),
            if (map.zoom < 12.5) const Padding(padding: EdgeInsets.only(top: 8), child: Text('From far away the globe always shows satellite imagery.', style: TextStyle(color: C.muted, fontSize: 12.5))),
            const SizedBox(height: 8),
            SwitchListTile(contentPadding: EdgeInsets.zero, value: map.photos, title: const Text('Photo places'),
                onChanged: (v) { map.showPhotos(v); set(() {}); }),
            SwitchListTile(contentPadding: EdgeInsets.zero, value: _showPins, title: const Text('My pins & car'),
                onChanged: (v) { _showPins = v; _syncPins(); set(() {}); }),
          ]),
        ))),
      );

  Widget _layerCard(String icon, String label, bool on, VoidCallback onTap) => Expanded(child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 16),
          decoration: BoxDecoration(color: on ? const Color(0x26FFCF5A) : const Color(0x14FFFFFF), borderRadius: BorderRadius.circular(16),
              border: Border.all(color: on ? C.acc : C.line, width: on ? 2 : 1)),
          child: Column(children: [Text(icon, style: const TextStyle(fontSize: 28)), const SizedBox(height: 4), Text(label, style: const TextStyle(fontWeight: FontWeight.w700))]),
        ),
      ));

  void _more() => showModalBottomSheet<void>(
        context: context, backgroundColor: const Color(0xFF111626),
        builder: (c) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(height: 8),
          ListTile(leading: const Text('🌍', style: TextStyle(fontSize: 22)), title: const Text('Whole globe'), onTap: () { Navigator.pop(c); _close(); map.globe(); }),
          if (map.lat != null) ...[
            ListTile(leading: const Text('⛅', style: TextStyle(fontSize: 22)), title: const Text('Weather here'), onTap: () { Navigator.pop(c); _openWeather(); }),
            ListTile(leading: const Text('↗', style: TextStyle(fontSize: 22)), title: const Text('Share this view'), onTap: () {
              Navigator.pop(c);
              final url = '${mapBase.toString()}#at=${map.zoom.toStringAsFixed(1)}/${map.lat!.toStringAsFixed(5)}/${map.lon!.toStringAsFixed(5)}';
              SharePlus.instance.share(ShareParams(uri: Uri.parse(url))).catchError((_) async {
                await Clipboard.setData(ClipboardData(text: url));
                return const ShareResult('', ShareResultStatus.success);
              });
            }),
            ListTile(leading: const Text('⚠️', style: TextStyle(fontSize: 22)), title: const Text('Report a map error here'), onTap: () { Navigator.pop(c); _report(false, map.lat!, map.lon!); }),
          ],
          const SizedBox(height: 8),
        ])),
      );

  Future<void> _search() async {
    final hit = await openSearch(context, store, lat: map.zoom >= 4 ? map.lat : null, lon: map.zoom >= 4 ? map.lon : null);
    if (!mounted || hit == null) return;
    switch (hit) {
      case SpotHit(:final spot): _show(spot.id, fly: true);
      case PlaceHit(:final place):
        _close();
        if (place.bbox != null && place.kind != 'house' && place.kind != 'street') { map.fit(place.bbox!); } else { map.view(place.lon, place.lat, place.zoom); }
    }
  }

  // ---------- sąsaja ----------
  @override
  Widget build(BuildContext context) {
    final wide = _wide(context), nav = map.navigating, pad = MediaQuery.paddingOf(context);
    final cardOnPhone = _open != null && !wide;
    final showBar = !nav && _pick == null && !cardOnPhone;
    const barH = 64.0;
    // turinys po apatiniu meniu neturi lįsti po juo
    final inner = MediaQuery.of(context).copyWith(padding: pad.copyWith(bottom: pad.bottom + (showBar ? barH + 14 : 0)));
    return PopScope(
      canPop: _open == null && _tab == Tab.map && _pick == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_pick != null) { _pick!.done.complete(null); } else if (_open != null) { _close(); } else { _setTab(Tab.map); }
      },
      child: Scaffold(
        key: _scaffold,
        backgroundColor: C.bg,
        resizeToAvoidBottomInset: false,
        drawer: PointerInterceptor(child: AppDrawer(store: store, onAbout: _openHome)),
        onDrawerChanged: (open) => map.block(open),
        body: Stack(children: [
          Positioned.fill(child: MapView(controller: map)),
          if (_tab == Tab.map && !nav && _pick == null) ..._mapUi(context, wide, pad, showBar ? barH + 14 : 0),
          if (_pick != null) ..._pickUi(pad),
          // kitos skiltys – virš žemėlapio (žemėlapis lieka gyvas apačioje)
          for (final t in _started.where((t) => t != Tab.map))
            Positioned.fill(child: Offstage(
              offstage: _tab != t,
              child: TickerMode(enabled: _tab == t, child: PointerInterceptor(child: MediaQuery(data: inner, child: switch (t) {
                Tab.explore => ExploreScreen(
                    key: _explore, store: store,
                    onMap: (s) { setState(() => _tab = Tab.map); _show(s.id, fly: true); },
                    onOpen: (s, comments) => _show(s.id, comments: comments, fromFeed: true),
                    onChat: (slug) { _setTab(Tab.chat); WidgetsBinding.instance.addPostFrameCallback((_) => _chat.currentState?.openChannel(slug)); },
                  ),
                Tab.chat => ChatScreen(key: _chat, store: store),
                Tab.profile => ProfileScreen(
                    store: store,
                    onShow: (lon, lat) { _setTab(Tab.map); map.view(lon, lat, 17); },
                    onSaved: () { _setTab(Tab.explore); WidgetsBinding.instance.addPostFrameCallback((_) => _explore.currentState?.show(2)); },
                  ),
                Tab.map => const SizedBox(),
              }))),
            )),
          if (_open != null) wide ? _side(_open!, showBar ? barH + 24 + pad.bottom : 16) : _bottom(_open!),
          if (showBar) Positioned(left: 0, right: 0, bottom: 0, child: PointerInterceptor(child: _bar(pad, barH))),
        ]),
      ),
    );
  }

  List<Widget> _mapUi(BuildContext context, bool wide, EdgeInsets pad, double barSpace) {
    final car = local.car;
    final toolRight = wide && _open != null ? 436.0 : 12.0;
    return [
      // paieška
      Positioned(
        top: pad.top + 10, left: 12, right: wide ? null : 12, width: wide ? 420 : null,
        child: PointerInterceptor(child: GestureDetector(
          onTap: _search,
          child: Glass(
            radius: 18,
            padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
            child: Row(children: [
              Tooltip(message: 'About VeroMaps', child: GestureDetector(
                onTap: _openHome,
                child: ClipRRect(borderRadius: BorderRadius.circular(8), child: SvgPicture.asset('assets/logo.svg', width: 30, height: 30)),
              )),
              const SizedBox(width: 10),
              const Icon(Icons.search, color: C.muted, size: 20),
              const SizedBox(width: 6),
              const Expanded(child: Text('Search places…', style: TextStyle(color: C.muted, fontSize: 16))),
              if (!store.online) const Pill('offline', warn: true),
            ]),
          ),
        )),
      ),
      // orai + mašina
      Positioned(
        top: pad.top + 68, left: 12,
        child: PointerInterceptor(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          WeatherChip(w: _wx, onTap: _openWeather),
          if (car != null) ...[
            const SizedBox(height: 8),
            GestureDetector(onTap: () { map.view(car.lon, car.lat, 17); _carSheet(); }, child: Glass(
              padding: const EdgeInsets.fromLTRB(10, 5, 12, 5),
              child: Text('🚗  ${carLeft(car)}', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5,
                  color: car.until != null && car.until!.isBefore(DateTime.now()) ? C.acc2 : C.txt)),
            )),
          ],
        ])),
      ),
      // įrankiai dešinėje
      if (_open == null || wide)
        Positioned(
          top: pad.top + 68, right: toolRight,
          child: PointerInterceptor(child: Glass(
            radius: 16, padding: const EdgeInsets.symmetric(vertical: 4), color: C.glassDark,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              _Tool(icon: const Icon(Icons.layers_outlined, size: 22), tip: 'Map layers', onTap: _layers),
              _Tool(icon: Text('3D', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15, color: map.pitch > 10 ? C.acc : C.txt)),
                  tip: map.pitch > 10 ? 'Flat view' : '3D view', onTap: () => map.tilt(map.pitch > 10 ? 0 : 60)),
              _Tool(
                icon: Container(width: 34, height: 34, decoration: BoxDecoration(color: map.photos ? C.acc : const Color(0x22FFFFFF), shape: BoxShape.circle),
                    child: Icon(map.photos ? Icons.visibility : Icons.visibility_off, size: 19, color: map.photos ? const Color(0xFF1B1206) : C.txt)),
                tip: map.photos ? 'Hide photo places' : 'Show photo places', onTap: () => map.showPhotos(!map.photos)),
              _Tool(icon: const Icon(Icons.near_me, size: 21), tip: 'My location', onTap: () async { await ensureLocationPermission(); map.locate(); }),
              _Tool(icon: const Icon(Icons.more_horiz, size: 22), tip: 'More', onTap: _more),
            ]),
          )),
        ),
      // ＋
      if (_open == null || wide)
        Positioned(
          right: toolRight, bottom: pad.bottom + barSpace + 12,
          child: PointerInterceptor(child: Tooltip(message: 'Add', child: GestureDetector(
            onTap: _add,
            child: Container(
              width: 58, height: 58, alignment: Alignment.center,
              decoration: BoxDecoration(gradient: C.fab, borderRadius: BorderRadius.circular(18),
                  boxShadow: const [BoxShadow(color: Color(0x73FF8C5A), blurRadius: 26, offset: Offset(0, 8))]),
              child: const Icon(Icons.add, size: 32, color: Color(0xFF1B1206)),
            ),
          ))),
        ),
    ];
  }

  List<Widget> _pickUi(EdgeInsets pad) => [
        // kryželis centre
        const IgnorePointer(child: Center(child: Padding(
          padding: EdgeInsets.only(bottom: 44),
          child: Icon(Icons.location_on, size: 48, color: C.acc, shadows: [Shadow(blurRadius: 12, color: Colors.black)]),
        ))),
        Positioned(
          top: pad.top + 12, left: 16, right: 16,
          child: PointerInterceptor(child: Center(child: Glass(
            radius: 16, padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Text(map.zoom < 13 ? '${_pick!.title}\nZoom in for a precise spot' : _pick!.title, textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w700, height: 1.35)),
          ))),
        ),
        Positioned(
          left: 16, right: 16, bottom: pad.bottom + 18,
          child: PointerInterceptor(child: Row(children: [
            Expanded(child: OutlinedButton(
              style: OutlinedButton.styleFrom(backgroundColor: const Color(0xE60E1220), minimumSize: const Size.fromHeight(52)),
              onPressed: () => _pick?.done.complete(null), child: const Text('Cancel'),
            )),
            const SizedBox(width: 10),
            Expanded(flex: 2, child: FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              onPressed: () {
                if (map.lat == null) { toast(context, 'Move the map a little first'); return; }
                _pick?.done.complete((lat: map.lat!, lon: map.lon!));
              },
              child: Text(_pick!.button, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            )),
          ])),
        ),
      ];

  Widget _bar(EdgeInsets pad, double h) {
    final unread = mx.rooms.values.fold<int>(0, (a, r) => a + r.unread) + mx.invites.length;
    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 560),
        margin: EdgeInsets.fromLTRB(12, 0, 12, pad.bottom + 12),
        child: Glass(
          radius: 24, padding: const EdgeInsets.symmetric(horizontal: 6), color: const Color(0xE60A0E1A),
          child: SizedBox(
            height: h,
            child: Row(children: [
              _NavIcon(icon: Icons.grid_view_rounded, tip: 'Menu', onTap: () => _scaffold.currentState?.openDrawer()),
              const SizedBox(width: 2),
              // pasirinkta skiltis – platesnė (telpa pavadinimas)
              Expanded(flex: _tab == Tab.explore ? 9 : 5, child: _NavItem(icon: Icons.explore_outlined, label: 'EXPLORE', on: _tab == Tab.explore, onTap: () => _setTab(Tab.explore))),
              Expanded(flex: _tab == Tab.map ? 9 : 5, child: _NavItem(icon: Icons.place_outlined, label: 'MAP', on: _tab == Tab.map, onTap: () => _setTab(Tab.map))),
              Expanded(flex: _tab == Tab.chat ? 9 : 5, child: ListenableBuilder(listenable: mx, builder: (_, _) => _NavItem(icon: Icons.chat_bubble_outline, label: 'CHAT', on: _tab == Tab.chat,
                  badge: unread, onTap: () => _setTab(Tab.chat)))),
              Expanded(flex: _tab == Tab.profile ? 9 : 5, child: _NavItem(icon: Icons.person_outline, label: 'PROFILE', on: _tab == Tab.profile, onTap: () => _setTab(Tab.profile))),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _card(Spot s, ScrollController? scroll) => PlaceCard(
        key: ValueKey(s.id), spot: s, store: store, scroll: scroll, focusComments: _openComments,
        onClose: _close, onFly: () => _flyTo(s), onDirections: () => _directions(s),
      );

  Widget _bottom(Spot s) => DraggableScrollableSheet(
        key: ValueKey('sheet-${s.id}'),
        controller: _sheet,
        initialChildSize: _openComments ? 0.92 : 0.6,
        minChildSize: 0.2,
        maxChildSize: 1,
        snap: true,
        snapSizes: const [0.6, 0.92],
        builder: (c, scroll) => PointerInterceptor(child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: const BoxDecoration(color: C.card, borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              boxShadow: [BoxShadow(color: Color(0x80000000), blurRadius: 30)]),
          child: Stack(children: [
            _card(s, scroll),
            IgnorePointer(child: Align(alignment: Alignment.topCenter, child: Container(margin: const EdgeInsets.only(top: 9), width: 38, height: 5,
                decoration: BoxDecoration(color: const Color(0xBFFFFFFF), borderRadius: BorderRadius.circular(9))))),
          ]),
        )),
      );

  Widget _side(Spot s, double bottom) => Positioned(
        top: 16, right: 16, bottom: bottom, width: 400,
        child: PointerInterceptor(child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(color: C.card, borderRadius: BorderRadius.circular(22), boxShadow: const [BoxShadow(color: Color(0x80000000), blurRadius: 30)]),
          child: _card(s, null),
        )),
      );
}

class _Tool extends StatelessWidget {
  final Widget icon;
  final String tip;
  final VoidCallback onTap;
  const _Tool({required this.icon, required this.tip, required this.onTap});
  @override
  Widget build(BuildContext context) => Tooltip(
        message: tip,
        child: InkResponse(onTap: onTap, radius: 24, child: SizedBox(width: 48, height: 46, child: Center(child: icon))),
      );
}

class _NavIcon extends StatelessWidget {
  final IconData icon;
  final String tip;
  final VoidCallback onTap;
  const _NavIcon({required this.icon, required this.tip, required this.onTap});
  @override
  Widget build(BuildContext context) => Tooltip(message: tip, child: InkResponse(onTap: onTap, radius: 26,
      child: SizedBox(width: 48, height: 48, child: Icon(icon, color: C.muted, size: 24))));
}

class _NavItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool on;
  final int badge;
  final VoidCallback onTap;
  const _NavItem({required this.icon, required this.label, required this.on, required this.onTap, this.badge = 0});
  @override
  Widget build(BuildContext context) => Semantics(
        button: true, selected: on, label: label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Center(child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            padding: EdgeInsets.symmetric(horizontal: on ? 12 : 8, vertical: 9),
            decoration: BoxDecoration(color: on ? Colors.white : Colors.transparent, borderRadius: BorderRadius.circular(99)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Badge(isLabelVisible: badge > 0, label: Text('$badge'), backgroundColor: C.acc2,
                  child: Icon(icon, size: 22, color: on ? const Color(0xFF0E1220) : C.muted)),
              if (on) ...[
                const SizedBox(width: 6),
                Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.clip, softWrap: false,
                    style: const TextStyle(color: Color(0xFF0E1220), fontWeight: FontWeight.w800, fontSize: 12.5, letterSpacing: .6))),
              ],
            ]),
          )),
        ),
      );
}
