// Android / iOS: gaublys WebView'e. Žinutės: JavaScriptChannel „VeroBridge“ (žemėlapis → programėlė), runJavaScript (atgal).
import 'dart:convert';

import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import 'map_controller.dart';

class MapView extends StatefulWidget {
  final MapController controller;
  const MapView({super.key, required this.controller});
  @override
  State<MapView> createState() => _MapViewState();
}

/// Žemėlapis (navigacija, „Mano vieta“) klausia GPS – pirmiausia leidimo turi pati programėlė.
Future<bool> ensureLocationPermission() async {
  try {
    if (!await Geolocator.isLocationServiceEnabled()) return false;
    var p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
    return p == LocationPermission.always || p == LocationPermission.whileInUse;
  } catch (_) { return false; }
}

class _MapViewState extends State<MapView> {
  late final WebViewController _web;

  @override
  void initState() {
    super.initState();
    final params = WebViewPlatform.instance is WebKitWebViewPlatform
        ? WebKitWebViewControllerCreationParams(allowsInlineMediaPlayback: true, mediaTypesRequiringUserAction: const <PlaybackMediaTypes>{})
        : const PlatformWebViewControllerCreationParams();
    final home = MapController.embedUrl;
    _web = WebViewController.fromPlatformCreationParams(params)
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFF03050B))
      ..addJavaScriptChannel('VeroBridge', onMessageReceived: (m) => widget.controller.handle(m.message))
      ..setNavigationDelegate(NavigationDelegate(
        onPageStarted: (_) => widget.controller.detach(),
        onPageFinished: (_) => widget.controller.attach(_run),
        // išorinės nuorodos (nuotraukos šaltinis ir pan.) – naršyklėje, ne žemėlapio vietoje
        onNavigationRequest: (r) {
          final u = Uri.tryParse(r.url);
          if (u == null || (u.host == home.host && u.path.startsWith(home.path))) return NavigationDecision.navigate;
          launchUrl(u, mode: LaunchMode.externalApplication);
          return NavigationDecision.prevent;
        },
      ));
    final p = _web.platform;
    if (p is AndroidWebViewController) {
      p.setMediaPlaybackRequiresUserGesture(false);
      p.setGeolocationPermissionsPromptCallbacks(
        onShowPrompt: (_) async => GeolocationPermissionsResponse(allow: await ensureLocationPermission(), retain: true),
      );
    }
    _web.loadRequest(home);
    widget.controller.attach(_run);
  }

  void _run(Map<String, dynamic> cmd) => _web.runJavaScript('window.vero && window.vero.cmd(${jsonEncode(cmd)})');

  @override
  void dispose() { widget.controller.detach(); super.dispose(); }

  @override
  Widget build(BuildContext context) => WebViewWidget(controller: _web);
}
