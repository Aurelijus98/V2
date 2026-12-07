// Šoninis meniu (▦): About, Contact, Privacy Policy, Sources & licences, Get the app, versija. Ir profilis.
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config.dart';
import '../data/local.dart';
import '../data/matrix.dart';
import '../data/store.dart';
import 'add.dart';
import 'widgets.dart';

const appVersion = String.fromEnvironment('APP_VERSION', defaultValue: '1.0.0');
const apkUrl = String.fromEnvironment('APK_URL', defaultValue: 'https://github.com/Aurelijus98/V2/releases/download/app-latest/veromaps.apk');

Future<void> _open(String url) => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);

class AppDrawer extends StatelessWidget {
  final Store store;
  final VoidCallback onAbout;
  const AppDrawer({super.key, required this.store, required this.onAbout});
  @override
  Widget build(BuildContext context) => Drawer(
        backgroundColor: const Color(0xFF0B1020),
        child: SafeArea(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
              child: Row(children: [
                ClipRRect(borderRadius: BorderRadius.circular(9), child: SvgPicture.asset('assets/logo.svg', width: 34, height: 34)),
                const SizedBox(width: 12),
                const Text('VEROMAPS', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: 2)),
              ]),
            ),
            const Divider(color: C.line, height: 1),
            _item(Icons.public, 'About VeroMaps', () { Navigator.pop(context); onAbout(); }),
            _item(Icons.mail_outline, 'Contact', () => _contact(context)),
            _item(Icons.privacy_tip_outlined, 'Privacy Policy', () => _open(mapBase.resolve('privacy.html').toString())),
            _item(Icons.menu_book_outlined, 'Sources & licences', () {
              Navigator.pop(context);
              Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SourcesPage()));
            }),
            _item(Icons.download_outlined, 'Get the app', () => _getApp(context)),
            const Spacer(),
            Padding(
              padding: const EdgeInsets.all(20),
              child: Text('v$appVersion · ${store.online ? 'online' : 'demo – data stays on this device'}', style: const TextStyle(color: C.muted, fontSize: 12)),
            ),
          ]),
        ),
      );

  Widget _item(IconData i, String t, VoidCallback onTap) => ListTile(
        leading: Icon(i, color: C.muted), title: Text(t, style: const TextStyle(fontSize: 16)), onTap: onTap,
        contentPadding: const EdgeInsets.symmetric(horizontal: 20),
      );

  void _contact(BuildContext context) => showDialog<void>(context: context, builder: (c) => AlertDialog(
        backgroundColor: const Color(0xFF141A2C),
        title: const Text('Contact'),
        content: const Text('Something wrong with a photo? Open it and tap “Report this photo”.\n\n'
            'A wrong road, name or speed limit on the map? Use ＋ → “Report a map error”.\n\n'
            'A moderator reads every report.', style: TextStyle(height: 1.4)),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
      ));

  void _getApp(BuildContext context) => showDialog<void>(context: context, builder: (c) => AlertDialog(
        backgroundColor: const Color(0xFF141A2C),
        title: const Text('Get the app'),
        content: const Text('VeroMaps runs in the browser, on Android and on iPhone – the same app everywhere.', style: TextStyle(height: 1.4)),
        actions: [
          TextButton(onPressed: () => _open(apkUrl), child: const Text('Android (APK)')),
          TextButton(onPressed: () => _open(Uri.base.resolve('./').toString()), child: const Text('Web app')),
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Close')),
        ],
      ));
}

class SourcesPage extends StatelessWidget {
  const SourcesPage({super.key});
  static const _items = [
    ('Map', 'Protomaps vector tiles', 'https://protomaps.com/'),
    ('Map data licence', '© OpenStreetMap contributors · ODbL (required attribution)', 'https://www.openstreetmap.org/copyright'),
    ('Terrain', 'Mapterhorn elevation tiles', 'https://mapterhorn.com/'),
    ('Satellite imagery', 'Esri World Imagery', 'https://www.esri.com/'),
    ('Day & night imagery', 'NASA GIBS', 'https://earthdata.nasa.gov/gibs'),
    ('Photos of the sample places', 'Wikimedia Commons (licence on each photo)', 'https://commons.wikimedia.org/'),
    ('Weather & air quality', 'Open-Meteo · CC BY 4.0', 'https://open-meteo.com/'),
    ('Place search', 'Photon by komoot · OpenStreetMap data', 'https://photon.komoot.io/'),
    ('Routing', 'Valhalla · OpenStreetMap data', 'https://github.com/valhalla/valhalla'),
    ('Speed limit details', 'Overpass API · OpenStreetMap data', 'https://overpass-api.de/'),
    ('Chat', 'Matrix · Synapse', 'https://matrix.org/'),
    ('Map engine', 'MapLibre GL JS · BSD-3-Clause', 'https://maplibre.org/'),
    ('App framework', 'Flutter · BSD-3-Clause', 'https://flutter.dev/'),
  ];
  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xFF0B1020),
        appBar: AppBar(backgroundColor: Colors.transparent, title: const Text('Sources & licences')),
        body: ListView(children: [
          for (final (t, s, u) in _items)
            ListTile(title: Text(t, style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text(s, style: const TextStyle(color: C.muted)),
                trailing: const Icon(Icons.open_in_new, size: 18, color: C.muted), onTap: () => _open(u)),
          ListTile(
            title: const Text('Open-source licences in this app', style: TextStyle(fontWeight: FontWeight.w700)),
            trailing: const Icon(Icons.chevron_right, color: C.muted),
            onTap: () => showLicensePage(context: context, applicationName: 'VeroMaps', applicationVersion: appVersion),
          ),
        ]),
      );
}

// ================= Profile =================
class ProfileScreen extends StatefulWidget {
  final Store store;
  final void Function(double lon, double lat) onShow;
  final VoidCallback onSaved;
  const ProfileScreen({super.key, required this.store, required this.onShow, required this.onSaved});
  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  Future<void> _rename() async {
    final ctl = TextEditingController(text: myName());
    final v = await showDialog<String>(context: context, builder: (c) => AlertDialog(
      backgroundColor: const Color(0xFF141A2C),
      title: const Text('Your name'),
      content: TextField(controller: ctl, autofocus: true, maxLength: 40, decoration: const InputDecoration(hintText: 'Your name or nickname'),
          onSubmitted: (_) => Navigator.pop(c, ctl.text)),
      actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(c, ctl.text), child: const Text('Save'))],
    ));
    if (v != null && v.trim().isNotEmpty) { await setMyName(v); mx.setName(v); setState(() {}); }
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context), name = myName();
    return Container(
      color: C.bg,
      child: ListenableBuilder(listenable: local, builder: (context, _) {
        final car = local.car;
        return ListView(padding: EdgeInsets.fromLTRB(16, pad.top + 20, 16, pad.bottom + 16), children: [
          Row(children: [
            CircleAvatar(radius: 34, backgroundColor: const Color(0xFF2A2F45),
                child: Text(name.isEmpty ? '🙂' : name.characters.first.toUpperCase(), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: C.acc))),
            const SizedBox(width: 16),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name.isEmpty ? 'Explorer' : name, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
              Text(widget.store.online ? 'Guest account · no e-mail or password' : 'Demo mode · everything stays on this device', style: const TextStyle(color: C.muted)),
            ])),
            IconButton(tooltip: 'Change name', onPressed: _rename, icon: const Icon(Icons.edit_outlined)),
          ]),
          const SizedBox(height: 18),
          Row(children: [
            _stat('${local.saved(mapBase).length}', 'Saved', widget.onSaved),
            _stat('${local.pins.length}', 'Pins', null),
            _stat(car == null ? '–' : '🚗', car == null ? 'No car parked' : 'Car parked', car == null ? null : () => widget.onShow(car.lon, car.lat)),
          ]),
          if (car != null) ...[
            _head('Parked car'),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: const Color(0xFF111626), borderRadius: BorderRadius.circular(16)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(carLeft(car), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                if (car.note.isNotEmpty) Text(car.note, style: const TextStyle(color: C.muted)),
                const SizedBox(height: 8),
                Wrap(spacing: 8, children: [
                  FilledButton.tonalIcon(onPressed: () => widget.onShow(car.lon, car.lat), icon: const Icon(Icons.map_outlined), label: const Text('Show on map')),
                  OutlinedButton(onPressed: () => local.park(null), child: const Text('I left')),
                ]),
              ]),
            ),
          ],
          _head('My pins'),
          if (local.pins.isEmpty)
            const Text('Drop private pins with ＋ → Add Pin. Only you can see them.', style: TextStyle(color: C.muted)),
          for (final p in local.pins.reversed)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              leading: Text(p.icon, style: const TextStyle(fontSize: 24)),
              title: Text(p.name),
              subtitle: Text('${p.lat.toStringAsFixed(4)}, ${p.lon.toStringAsFixed(4)}', style: const TextStyle(color: C.muted)),
              onTap: () => widget.onShow(p.lon, p.lat),
              trailing: IconButton(tooltip: 'Delete', icon: const Icon(Icons.delete_outline), onPressed: () => local.removePin(p.id)),
            ),
        ]);
      }),
    );
  }

  Widget _head(String t) => Padding(padding: const EdgeInsets.fromLTRB(4, 22, 4, 8),
      child: Text(t.toUpperCase(), style: const TextStyle(color: C.muted, fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: .8)));

  Widget _stat(String v, String l, VoidCallback? onTap) => Expanded(child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Material(
          color: const Color(0xFF111626),
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onTap,
            child: Padding(padding: const EdgeInsets.symmetric(vertical: 14), child: Column(children: [
              Text(v, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
              Text(l, style: const TextStyle(color: C.muted, fontSize: 13)),
            ])),
          ),
        ),
      ));
}
