// ＋ meniu (kaip senajame projekte): Add Spot, Add Pin, Park Car, Suggest a place, Report a map error.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:exif/exif.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../data/local.dart';
import '../data/store.dart';
import '../models.dart';
import 'widgets.dart';

enum AddAction { spot, pin, car, suggest, report }

Future<AddAction?> showAddMenu(BuildContext context) => showModalBottomSheet<AddAction>(
      context: context,
      backgroundColor: const Color(0xFF111626),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
      builder: (c) {
        Widget item(AddAction a, IconData icon, Color col, String title, String sub) => ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 2),
              leading: Container(width: 44, height: 44, decoration: BoxDecoration(color: col.withValues(alpha: .16), borderRadius: BorderRadius.circular(14)),
                  child: Icon(icon, color: col)),
              title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              subtitle: Text(sub, style: const TextStyle(color: C.muted, fontSize: 13)),
              onTap: () => Navigator.pop(c, a),
            );
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 8),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(width: 38, height: 5, decoration: BoxDecoration(color: const Color(0x55FFFFFF), borderRadius: BorderRadius.circular(9))),
              const SizedBox(height: 10),
              item(AddAction.spot, Icons.add_a_photo_outlined, C.acc, 'Add Spot', 'Share a place with a photo and its story'),
              item(AddAction.pin, Icons.push_pin_outlined, const Color(0xFF5AB8FF), 'Add Pin', 'Drop a private point of interest for yourself'),
              item(AddAction.car, Icons.directions_car_outlined, const Color(0xFF5BD68A), 'Park Car', 'Save vehicle location and set a meter reminder'),
              const Divider(color: C.line, indent: 18, endIndent: 18),
              item(AddAction.suggest, Icons.add_location_alt_outlined, const Color(0xFFB57BFF), 'Suggest a place', 'A petrol station, cafe or sight the map is missing'),
              item(AddAction.report, Icons.report_outlined, C.acc2, 'Report a map error', 'A wrong road, rule, name or limit'),
              const SizedBox(height: 4),
              TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel', style: TextStyle(fontSize: 16))),
            ]),
          ),
        );
      },
    );

// ================= Report a map error / Suggest a place =================
// Pranešimas keliauja į mūsų serverį (moderatoriui), ne į išorines paslaugas. Demo be serverio – lieka įrenginyje.
const _errorTopics = ['Road or path', 'Turn or one-way', 'Speed limit', 'Name or label', 'Address', 'Place closed', 'Other'];
const _placeTopics = ['Fuel or charging', 'Food & drink', 'Shop', 'Sight or viewpoint', 'Parking', 'Other'];

/// Grąžina true, jei pranešimas išsiųstas (išsaugotas).
Future<bool> mapReportSheet(BuildContext context, Store store, {required bool place, required double lat, required double lon}) async {
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF111626),
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
    builder: (_) => _MapReportForm(store: store, place: place, lat: lat, lon: lon),
  );
  return ok ?? false;
}

class _MapReportForm extends StatefulWidget {
  final Store store;
  final bool place;
  final double lat, lon;
  const _MapReportForm({required this.store, required this.place, required this.lat, required this.lon});
  @override
  State<_MapReportForm> createState() => _MapReportFormState();
}

class _MapReportFormState extends State<_MapReportForm> {
  final _name = TextEditingController(), _note = TextEditingController();
  String? _topic;
  bool _busy = false;
  String? _err;

  bool get _ready => widget.place ? _name.text.trim().isNotEmpty : _note.text.trim().isNotEmpty;

  Future<void> _send() async {
    setState(() { _busy = true; _err = null; });
    try {
      await widget.store.mapReport(kind: widget.place ? 'place' : 'error', topic: _topic ?? '', name: _name.text.trim(), note: _note.text.trim(), lat: widget.lat, lon: widget.lon);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() { _busy = false; _err = e is StoreError ? e.message : 'Could not send – check the connection'; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final place = widget.place;
    final topics = place ? _placeTopics : _errorTopics;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Center(child: Container(width: 38, height: 5, decoration: BoxDecoration(color: const Color(0x55FFFFFF), borderRadius: BorderRadius.circular(9)))),
            const SizedBox(height: 14),
            Row(children: [
              Icon(place ? Icons.add_location_alt_outlined : Icons.report_outlined, color: place ? const Color(0xFFB57BFF) : C.acc2),
              const SizedBox(width: 10),
              Text(place ? 'Suggest a place' : 'Report a map error', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            ]),
            const SizedBox(height: 4),
            Text('${widget.lat.toStringAsFixed(5)}, ${widget.lon.toStringAsFixed(5)}', style: const TextStyle(color: C.muted, fontSize: 13)),
            const SizedBox(height: 16),
            Text(place ? 'What kind of place?' : 'What is wrong?', style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final t in topics)
                ChoiceChip(label: Text(t), selected: _topic == t, onSelected: (v) => setState(() => _topic = v ? t : null)),
            ]),
            const SizedBox(height: 16),
            if (place) ...[
              TextField(controller: _name, maxLength: 120, textCapitalization: TextCapitalization.sentences, onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(labelText: 'Name of the place', border: OutlineInputBorder())),
              const SizedBox(height: 6),
            ],
            TextField(controller: _note, maxLength: 1000, minLines: 3, maxLines: 6, textCapitalization: TextCapitalization.sentences, onChanged: (_) => setState(() {}),
                decoration: InputDecoration(border: const OutlineInputBorder(), alignLabelWithHint: true,
                    labelText: place ? 'Details (optional)' : 'Describe the mistake',
                    hintText: place ? 'Opening hours, what it offers…' : 'e.g. this road is closed, the limit here is 50, the name changed…')),
            if (_err != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(_err!, style: const TextStyle(color: C.acc2))),
            const SizedBox(height: 8),
            Text(widget.store.online ? 'A moderator checks every report.' : 'Demo mode – the report is saved on this device only.',
                style: const TextStyle(color: C.muted, fontSize: 13)),
            const SizedBox(height: 14),
            Row(children: [
              Expanded(child: OutlinedButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('Cancel'))),
              const SizedBox(width: 12),
              Expanded(child: FilledButton(onPressed: _busy || !_ready ? null : _send,
                  child: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Send'))),
            ]),
          ]),
        ),
      ),
    );
  }
}

Future<({double lat, double lon})?> currentPosition(BuildContext context) async {
  try {
    var p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
    if (p == LocationPermission.denied || p == LocationPermission.deniedForever) return null;
    final pos = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.best, timeLimit: Duration(seconds: 12)));
    return (lat: pos.latitude, lon: pos.longitude);
  } catch (_) {
    return null;
  }
}

// ================= Add Pin =================
const pinIcons = ['📍', '⭐', '❤️', '🏠', '💼', '🍴', '☕', '⛺', '📷', '🎣', '🅿️', '🚩'];

Future<Pin?> pinDialog(BuildContext context, double lat, double lon) async {
  final name = TextEditingController();
  var icon = pinIcons.first;
  return showDialog<Pin>(
    context: context,
    builder: (c) => StatefulBuilder(builder: (c, set) => AlertDialog(
      backgroundColor: const Color(0xFF141A2C),
      title: const Text('New pin'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Only you can see your pins.', style: TextStyle(color: C.muted)),
        const SizedBox(height: 12),
        TextField(controller: name, autofocus: true, maxLength: 40, decoration: const InputDecoration(hintText: 'Name, e.g. "Good fishing spot"')),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final e in pinIcons)
            GestureDetector(
              onTap: () => set(() => icon = e),
              child: Container(width: 40, height: 40, alignment: Alignment.center,
                  decoration: BoxDecoration(color: e == icon ? const Color(0x33FFCF5A) : const Color(0x14FFFFFF), borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: e == icon ? C.acc : Colors.transparent)),
                  child: Text(e, style: const TextStyle(fontSize: 20))),
            ),
        ]),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
        FilledButton(
          onPressed: () => Navigator.pop(c, Pin(id: '${DateTime.now().millisecondsSinceEpoch}', name: name.text.trim().isEmpty ? 'My pin' : name.text.trim(),
              icon: icon, lat: lat, lon: lon, created: DateTime.now().toIso8601String())),
          child: const Text('Save pin'),
        ),
      ],
    )),
  );
}

// ================= Park Car =================
Future<Car?> parkDialog(BuildContext context, double lat, double lon, {required bool gps}) async {
  final note = TextEditingController();
  int? minutes;
  const options = [null, 15, 30, 60, 90, 120, 180, 240];
  String label(int? m) => m == null ? 'No meter' : m < 60 ? '$m min' : m % 60 == 0 ? '${m ~/ 60} h' : '${m ~/ 60} h ${m % 60} min';
  return showDialog<Car>(
    context: context,
    builder: (c) => StatefulBuilder(builder: (c, set) => AlertDialog(
      backgroundColor: const Color(0xFF141A2C),
      title: const Text('Park car here'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(gps ? 'Using your current GPS position.' : 'Using the centre of the map.', style: const TextStyle(color: C.muted)),
        const SizedBox(height: 14),
        const Text('Meter reminder', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final m in options) ChipButton(label(m), on: minutes == m, onTap: () => set(() => minutes = m)),
        ]),
        const SizedBox(height: 12),
        TextField(controller: note, maxLength: 60, decoration: const InputDecoration(hintText: 'Note (level, row, spot number…)')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            final now = DateTime.now();
            Navigator.pop(c, Car(lat: lat, lon: lon, parked: now, until: minutes == null ? null : now.add(Duration(minutes: minutes!)), note: note.text.trim()));
          },
          child: const Text('Save'),
        ),
      ],
    )),
  );
}

String carLeft(Car c) {
  if (c.until == null) return 'Parked ${_ago(DateTime.now().difference(c.parked))} ago';
  final d = c.until!.difference(DateTime.now());
  if (d.isNegative) return 'Meter expired ${_ago(-d)} ago';
  return '${_ago(d)} left';
}

String _ago(Duration d) => d.inMinutes < 1 ? '<1 min' : d.inMinutes < 60 ? '${d.inMinutes} min' : '${d.inHours} h ${d.inMinutes % 60} min';

// ================= Add Spot =================
class SpotDraft {
  Uint8List? photo;
  String mime = 'image/jpeg';
  int width = 0, height = 0;
  double? exifLat, exifLon;
  DateTime? takenAt;
  double? lat, lon;
  String where = ''; // iš kur koordinatės
  String title = '', description = '', category = 'other';
  bool approx = false;
}

/// Nuotrauka → EXIF (GPS, data) ir matmenys
Future<SpotDraft?> pickPhoto(BuildContext context, SpotDraft d, {ImageSource source = ImageSource.gallery}) async {
  final XFile? f;
  try {
    f = await ImagePicker().pickImage(source: source, requestFullMetadata: true);
  } catch (e) {
    if (context.mounted) toast(context, 'Could not open photos: $e');
    return null;
  }
  if (f == null) return null;
  final bytes = await f.readAsBytes();
  d.photo = bytes;
  d.mime = f.mimeType ?? (f.name.toLowerCase().endsWith('.png') ? 'image/png' : f.name.toLowerCase().endsWith('.webp') ? 'image/webp' : 'image/jpeg');
  try {
    final tags = await readExifFromBytes(bytes);
    double? dms(String k, String ref) {
      final v = tags[k]?.values.toList();
      if (v == null || v.length < 3) return null;
      double n(Object? x) => x is Ratio ? x.toDouble() : (x as num).toDouble();
      final deg = n(v[0]) + n(v[1]) / 60 + n(v[2]) / 3600;
      final r = tags[ref]?.printable ?? '';
      return (r.startsWith('S') || r.startsWith('W')) ? -deg : deg;
    }
    d.exifLat = dms('GPS GPSLatitude', 'GPS GPSLatitudeRef');
    d.exifLon = dms('GPS GPSLongitude', 'GPS GPSLongitudeRef');
    if (d.exifLat == 0 && d.exifLon == 0) { d.exifLat = null; d.exifLon = null; }
    final t = tags['EXIF DateTimeOriginal']?.printable ?? tags['Image DateTime']?.printable;
    if (t != null && t.length >= 19) d.takenAt = DateTime.tryParse('${t.substring(0, 10).replaceAll(':', '-')}T${t.substring(11, 19)}');
  } catch (_) {/* be EXIF */}
  try {
    final desc = await ui.ImageDescriptor.encoded(await ui.ImmutableBuffer.fromUint8List(bytes));
    d.width = desc.width; d.height = desc.height;
    desc.dispose();
  } catch (_) {}
  if (d.exifLat != null && d.lat == null) { d.lat = d.exifLat; d.lon = d.exifLon; d.where = 'From the photo (GPS)'; }
  return d;
}

/// Demo režimui: sumažinta JPEG kopija (laikoma telefone)
Future<Uint8List> shrinkJpeg(Uint8List bytes, {int max = 1100}) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final first = await codec.getNextFrame();
  final w0 = first.image.width, h0 = first.image.height;
  first.image.dispose();
  final k = max / (w0 > h0 ? w0 : h0);
  final c2 = await ui.instantiateImageCodec(bytes, targetWidth: k < 1 ? (w0 * k).round() : w0, targetHeight: k < 1 ? (h0 * k).round() : h0);
  final fr = await c2.getNextFrame();
  final data = await fr.image.toByteData(format: ui.ImageByteFormat.rawRgba);
  final w = fr.image.width, h = fr.image.height;
  fr.image.dispose();
  final im = img.Image.fromBytes(width: w, height: h, bytes: data!.buffer, numChannels: 4);
  return img.encodeJpg(im, quality: 72);
}

class AddSpotPage extends StatefulWidget {
  final Store store;
  final SpotDraft draft;
  const AddSpotPage({super.key, required this.store, required this.draft});
  @override
  State<AddSpotPage> createState() => _AddSpotPageState();
}

/// Rezultatas: įkelta vieta arba prašymas parinkti vietą žemėlapyje
sealed class AddSpotResult {}
class AddedSpot extends AddSpotResult { final Spot spot; AddedSpot(this.spot); }
class PickOnMap extends AddSpotResult { final SpotDraft draft; PickOnMap(this.draft); }

class _AddSpotPageState extends State<AddSpotPage> {
  SpotDraft get d => widget.draft;
  late final _title = TextEditingController(text: d.title), _desc = TextEditingController(text: d.description);
  bool _busy = false;

  @override
  void dispose() { _title.dispose(); _desc.dispose(); super.dispose(); }

  void _sync() { d.title = _title.text; d.description = _desc.text; }

  Future<void> _photo(ImageSource src) async {
    _sync();
    final r = await pickPhoto(context, d, source: src);
    if (r != null && mounted) setState(() {});
  }

  Future<void> _myLocation() async {
    final p = await currentPosition(context);
    if (!mounted) return;
    if (p == null) { toast(context, 'Location unavailable'); return; }
    setState(() { d.lat = p.lat; d.lon = p.lon; d.where = 'My current location'; });
  }

  Future<void> _submit() async {
    _sync();
    if (d.photo == null) { toast(context, 'Add a photo first'); return; }
    if (d.title.trim().isEmpty) { toast(context, 'Give the place a name'); return; }
    if (d.lat == null) { toast(context, 'Choose where the photo was taken'); return; }
    if (!await ensureName(context)) return;
    setState(() => _busy = true);
    try {
      final small = widget.store.online ? null : await shrinkJpeg(d.photo!);
      final s = await widget.store.addSpot(NewSpot(
        title: d.title.trim(), description: d.description.trim(), category: d.category, lat: d.lat!, lon: d.lon!,
        approx: d.approx || d.category == 'secret', photo: d.photo!, small: small, takenAt: d.takenAt, width: d.width, height: d.height, mime: d.mime,
      ));
      if (mounted) Navigator.pop(context, AddedSpot(s));
    } catch (e) {
      if (mounted) { setState(() => _busy = false); toast(context, '$e'); }
    }
  }

  @override
  Widget build(BuildContext context) {
    final secret = d.category == 'secret';
    return Scaffold(
      backgroundColor: const Color(0xFF0B1020),
      appBar: AppBar(backgroundColor: Colors.transparent, title: const Text('Add Spot')),
      body: AbsorbPointer(
        absorbing: _busy,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 40), children: [
          // nuotrauka
          ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: AspectRatio(
              aspectRatio: d.width > 0 && d.height > 0 ? (d.width / d.height).clamp(.75, 1.8) : 1.5,
              child: Container(
                color: const Color(0x14FFFFFF),
                child: d.photo == null
                    ? Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        const Icon(Icons.add_photo_alternate_outlined, size: 46, color: C.muted),
                        const SizedBox(height: 10),
                        Wrap(spacing: 10, children: [
                          FilledButton.icon(onPressed: () => _photo(ImageSource.gallery), icon: const Icon(Icons.photo_library_outlined), label: const Text('Choose photo')),
                          OutlinedButton.icon(onPressed: () => _photo(ImageSource.camera), icon: const Icon(Icons.photo_camera_outlined), label: const Text('Camera')),
                        ]),
                      ])
                    : Stack(fit: StackFit.expand, children: [
                        Image.memory(d.photo!, fit: BoxFit.cover),
                        Positioned(right: 10, bottom: 10, child: FilledButton.tonalIcon(
                            onPressed: () => _photo(ImageSource.gallery), icon: const Icon(Icons.swap_horiz), label: const Text('Change'))),
                      ]),
              ),
            ),
          ),
          if (d.takenAt != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text('📅 Taken ${d.takenAt!.toString().substring(0, 16)}', style: const TextStyle(color: C.muted))),
          const SizedBox(height: 16),
          TextField(controller: _title, maxLength: 120, textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Name of the place', hintText: 'e.g. Old water tower')),
          TextField(controller: _desc, maxLines: 5, minLines: 3, maxLength: 5000, textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Story & history (optional)', hintText: 'What is special here? How to get in? Any history?', alignLabelWithHint: true)),
          const SizedBox(height: 10),
          const Text('Category', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final c in categories) ChipButton('${c.icon} ${c.label}', on: d.category == c.id, onTap: () => setState(() => d.category = c.id)),
          ]),
          const SizedBox(height: 18),
          const Text('Location', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: const Color(0x14FFFFFF), borderRadius: BorderRadius.circular(14)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(d.lat == null ? 'Not chosen yet' : '${d.lat!.toStringAsFixed(5)}, ${d.lon!.toStringAsFixed(5)}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              if (d.where.isNotEmpty) Text(d.where, style: const TextStyle(color: C.muted)),
              if (d.photo != null && d.exifLat == null) const Text('This photo has no GPS position – choose the place yourself.', style: TextStyle(color: C.acc, fontSize: 13)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 6, children: [
                if (d.exifLat != null) OutlinedButton(onPressed: () => setState(() { d.lat = d.exifLat; d.lon = d.exifLon; d.where = 'From the photo (GPS)'; }), child: const Text('From photo')),
                OutlinedButton.icon(onPressed: _myLocation, icon: const Icon(Icons.my_location, size: 18), label: const Text('My location')),
                OutlinedButton.icon(onPressed: () { _sync(); Navigator.pop(context, PickOnMap(d)); }, icon: const Icon(Icons.map_outlined, size: 18), label: const Text('Pick on map')),
              ]),
            ]),
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: d.approx || secret,
            onChanged: secret ? null : (v) => setState(() => d.approx = v),
            title: const Text('Keep the exact spot secret'),
            subtitle: Text(secret ? 'Secret places are always shown ~150–400 m away.' : 'The pin is shown 150–400 m away from the real place.', style: const TextStyle(color: C.muted)),
          ),
          const SizedBox(height: 10),
          if (!widget.store.online)
            const Padding(padding: EdgeInsets.only(bottom: 10), child: Text('Demo mode: this place is saved on this device only.', style: TextStyle(color: C.muted))),
          SizedBox(
            height: 52,
            child: FilledButton(
              onPressed: _busy ? null : _submit,
              child: _busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)) : const Text('Publish place', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ),
          ),
        ]),
      ),
    );
  }
}
