// Web: gaublys iframe'e (ta pati svetainė, ?embed=1). Žinutės – window.postMessage abiem kryptimis.
import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

import 'map_controller.dart';

class MapView extends StatefulWidget {
  final MapController controller;
  const MapView({super.key, required this.controller});
  @override
  State<MapView> createState() => _MapViewState();
}

Future<bool> ensureLocationPermission() async => true; // naršyklė klausia pati

class _MapViewState extends State<MapView> {
  static int _seq = 0;
  late final String _type = 'vero-map-${_seq++}';
  web.HTMLIFrameElement? _frame;
  late final JSFunction _onMessage = ((web.MessageEvent e) {
    final d = e.data.dartify();
    if (d is Map && d['vero'] != null) widget.controller.handle(d['vero'] as Object);
  }).toJS;

  @override
  void initState() {
    super.initState();
    ui_web.platformViewRegistry.registerViewFactory(_type, (int _) {
      final f = web.HTMLIFrameElement()
        ..src = MapController.embedUrl.toString()
        ..allow = 'geolocation; fullscreen; screen-wake-lock'
        ..style.border = '0'
        ..style.width = '100%'
        ..style.height = '100%'
        ..style.background = '#03050b';
      _frame = f;
      return f;
    });
    web.window.addEventListener('message', _onMessage);
    widget.controller.attach((cmd) => _frame?.contentWindow?.postMessage({'veroCmd': cmd}.jsify(), '*'.toJS));
    widget.controller.onBlock = (b) => _frame?.style.pointerEvents = b ? 'none' : 'auto';
  }

  @override
  void dispose() {
    web.window.removeEventListener('message', _onMessage);
    widget.controller.detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => HtmlElementView(viewType: _type);
}
