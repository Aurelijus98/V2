// Ryšys su 3D gaubliu (mūsų MapLibre žemėlapis ?embed=1 režimu). Žinučių sąrašas – web/src/embed.ts.
import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../config.dart';

class MapController extends ChangeNotifier {
  void Function(Map<String, dynamic> cmd)? _send;
  /// Web: kol atidarytas dialogas / peržiūra, iframe neturi „gaudyti“ paspaudimų (kitaip jie nueitų žemėlapiui).
  void Function(bool blocked)? onBlock;
  int _blocks = 0;
  void block(bool on) { _blocks = (_blocks + (on ? 1 : -1)).clamp(0, 99); onBlock?.call(_blocks > 0); }
  final _pending = <Map<String, dynamic>>[];
  bool _alive = false; // žemėlapis jau atsiliepė – komandas siunčiam iškart

  bool ready = false;
  int count = 0;
  String mode = '';
  double zoom = 1, pitch = 0;
  double? lat, lon; // žemėlapio centras (po kiekvieno judesio)
  bool satellite = false;
  String nav = 'idle';
  bool get navigating => nav != 'idle';

  final _spots = StreamController<String>.broadcast();
  final _deselect = StreamController<void>.broadcast();
  final _pins = StreamController<String>.broadcast();
  /// Paspaustas asmeninis taškas / mašina / telefone pridėta vieta
  Stream<String> get pinTaps => _pins.stream;
  /// Paspaustas žymeklis (vietos ID) → programėlė atidaro kortelę
  Stream<String> get spotTaps => _spots.stream;
  /// Paspausta tuščia žemėlapio vieta → kortelė užsidaro
  Stream<void> get deselects => _deselect.stream;

  static Uri get embedUrl => mapBase.replace(queryParameters: {'embed': '1', 'nospin': '1'});

  /// Platformos vaizdas (WebView / iframe) prisiregistruoja čia.
  void attach(void Function(Map<String, dynamic> cmd) send) { _send = send; _flush(); }
  void detach() { _send = null; _alive = false; }
  void _flush() {
    if (_send == null || !_alive) return;
    for (final c in _pending) { _send!(c); }
    _pending.clear();
  }

  void send(Map<String, dynamic> cmd) {
    if (_send != null && _alive) { _send!(cmd); } else { _pending.add(cmd); }
  }

  /// Žinutė iš žemėlapio (JSON tekstas arba jau išskaidyta).
  void handle(Object raw) {
    final Map m;
    try { m = raw is String ? jsonDecode(raw) as Map : raw as Map; } catch (_) { return; }
    if (!_alive) { _alive = true; _flush(); }
    switch (m['type']) {
      case 'ready': ready = true;
      case 'count': count = (m['n'] as num?)?.toInt() ?? count;
      case 'mode': mode = '${m['mode']}';
      case 'camera':
        zoom = (m['zoom'] as num?)?.toDouble() ?? zoom; satellite = m['sat'] == true;
        pitch = (m['pitch'] as num?)?.toDouble() ?? pitch;
        lat = (m['lat'] as num?)?.toDouble() ?? lat; lon = (m['lon'] as num?)?.toDouble() ?? lon;
      case 'nav': nav = '${m['state']}';
      case 'spot': _spots.add('${m['id']}'); return;
      case 'deselect': _deselect.add(null); return;
      case 'pin': _pins.add('${m['id']}'); return;
      default: return;
    }
    notifyListeners();
  }

  // ---- patogūs pavadinimai ----
  void open(String id, {bool fly = false}) => send({'cmd': 'open', 'id': id, 'fly': fly});
  void deselect() => send({'cmd': 'deselect'});
  void fly(double lon, double lat) => send({'cmd': 'fly', 'lon': lon, 'lat': lat});
  void directions(double lon, double lat, String title, String id) => send({'cmd': 'directions', 'lon': lon, 'lat': lat, 'title': title, 'id': id});
  void locate() => send({'cmd': 'locate'});
  void globe() => send({'cmd': 'globe'});
  void toggleSatellite() => send({'cmd': 'satellite'});
  void sheet(double bottom, {double right = 0}) => send({'cmd': 'sheet', 'bottom': bottom, 'right': right});
  void refresh() => send({'cmd': 'refresh'});
  /// [pad] – palikti vietos atidarytai kortelei (kaip „fly“)
  void view(double lon, double lat, double zoom, {bool pad = false}) => send({'cmd': 'view', 'lon': lon, 'lat': lat, 'zoom': zoom, 'pad': pad});
  /// [bbox] – [vakarai, pietūs, rytai, šiaurė]
  void fit(List<double> bbox) => send({'cmd': 'fit', 'bbox': bbox});
  void pins(List<Map<String, dynamic>> items) => send({'cmd': 'pins', 'items': items});
  void tilt(double deg) => send({'cmd': 'tilt', 'pitch': deg});
  bool photos = true;
  void showPhotos(bool on) { photos = on; send({'cmd': 'photos', 'show': on}); notifyListeners(); }

  @override
  void dispose() { _spots.close(); _deselect.close(); _pins.close(); super.dispose(); }
}

/// Vienas gaublys visai programėlei.
final appMap = MapController();

/// Atidaryti dialogai, apatiniai lapai ir nuotraukos peržiūra → žemėlapis laikinai nereaguoja į paspaudimus.
class MapRouteGuard extends NavigatorObserver {
  final MapController map;
  MapRouteGuard(this.map);
  bool _modal(Route r) => r is PopupRoute || (r is PageRoute && !r.isFirst);
  @override
  void didPush(Route route, Route? previousRoute) { if (_modal(route)) map.block(true); }
  @override
  void didPop(Route route, Route? previousRoute) { if (_modal(route)) map.block(false); }
  @override
  void didRemove(Route route, Route? previousRoute) { if (_modal(route)) map.block(false); }
}
