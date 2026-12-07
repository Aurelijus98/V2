// VeroMaps – viena Flutter programėlė: web, Android, iOS.
// Gaublys – mūsų MapLibre žemėlapis (įterptas); visa kita sąsaja – Flutter. Žr. docs/ROADMAP.md.
import 'package:material_ui/material_ui.dart';

import 'data/store.dart';
import 'map/map_controller.dart';
import 'ui/home.dart';
import 'ui/shell.dart';
import 'ui/widgets.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const VeroMapsApp());
}

class VeroMapsApp extends StatelessWidget {
  const VeroMapsApp({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(seedColor: C.acc, brightness: Brightness.dark)
        .copyWith(primary: C.acc, onPrimary: const Color(0xFF1B1206), surface: const Color(0xFF0E1220), onSurface: C.txt);
    return MaterialApp(
      title: 'VeroMaps',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: scheme,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: C.bg,
        textTheme: ThemeData.dark().textTheme.apply(bodyColor: C.txt, displayColor: C.txt),
      ),
      navigatorObservers: [MapRouteGuard(appMap)],
      home: const _Boot(),
    );
  }
}

class _Boot extends StatefulWidget {
  const _Boot();
  @override
  State<_Boot> createState() => _BootState();
}

class _BootState extends State<_Boot> {
  late final Future<Store> _store = connectStore();
  bool? _home; // pirmą kartą (ar ?welcome) – pagrindinis puslapis, paskui žemėlapis
  HomeAction? _then;
  @override
  Widget build(BuildContext context) => FutureBuilder<Store>(
        future: _store,
        builder: (c, snap) => snap.hasData
            ? ((_home ??= homeFirst())
                ? HomePage(store: snap.data!, onEnter: (a) => setState(() { _home = false; _then = a; }))
                : Shell(store: snap.data!, initial: _then))
            : const Scaffold(
                backgroundColor: C.bg,
                body: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                  SizedBox(width: 42, height: 42, child: CircularProgressIndicator(strokeWidth: 3)),
                  SizedBox(height: 16),
                  Text('Waking up the planet…', style: TextStyle(color: C.muted)),
                ])),
              ),
      );
}
