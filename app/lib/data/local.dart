// Tik telefone laikomi dalykai: išsaugotos vietos (Explore → Saved), asmeniniai taškai (Add Pin),
// pastatyta mašina su stovėjimo laiku (Park Car).
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../models.dart';
import 'store.dart';

class Pin {
  final String id, name, icon;
  final double lat, lon;
  final String created;
  const Pin({required this.id, required this.name, required this.icon, required this.lat, required this.lon, required this.created});
  factory Pin.fromJson(Map j) => Pin(id: '${j['id']}', name: '${j['name']}', icon: '${j['icon'] ?? '📍'}',
      lat: (j['lat'] as num).toDouble(), lon: (j['lon'] as num).toDouble(), created: '${j['created'] ?? ''}');
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'icon': icon, 'lat': lat, 'lon': lon, 'created': created};
}

class Car {
  final double lat, lon;
  final DateTime parked;
  final DateTime? until; // stovėjimo laikas baigiasi
  final String note;
  const Car({required this.lat, required this.lon, required this.parked, this.until, this.note = ''});
  factory Car.fromJson(Map j) => Car(lat: (j['lat'] as num).toDouble(), lon: (j['lon'] as num).toDouble(),
      parked: DateTime.parse('${j['parked']}'), until: j['until'] == null ? null : DateTime.parse('${j['until']}'), note: '${j['note'] ?? ''}');
  Map<String, dynamic> toJson() => {'lat': lat, 'lon': lon, 'parked': parked.toIso8601String(), 'until': until?.toIso8601String(), 'note': note};
}

class Local extends ChangeNotifier {
  dynamic _read(String k, Object fallback) { try { return jsonDecode(prefs.getString(k) ?? '') ?? fallback; } catch (_) { return fallback; } }

  // ---- išsaugotos vietos (kopija, kad matytųsi ir be ryšio) ----
  late final List<Map<String, dynamic>> _saved = [for (final m in _read('vm:saved', []) as List) (m as Map).cast<String, dynamic>()];
  List<Spot> saved(Uri base) => [for (final m in _saved) Spot.fromJson(m, base)];
  bool isSaved(String id) => _saved.any((m) => m['id'] == id);
  Future<bool> toggleSave(Spot s) async {
    final on = !isSaved(s.id);
    if (on) { _saved.insert(0, s.toJson()); } else { _saved.removeWhere((m) => m['id'] == s.id); }
    await prefs.setString('vm:saved', jsonEncode(_saved));
    notifyListeners();
    return on;
  }

  // ---- asmeniniai taškai ----
  late final List<Pin> pins = [for (final m in _read('vm:pins', []) as List) Pin.fromJson(m as Map)];
  Future<void> addPin(Pin p) async { pins.add(p); await _savePins(); }
  Future<void> removePin(String id) async { pins.removeWhere((p) => p.id == id); await _savePins(); }
  Future<void> _savePins() async { await prefs.setString('vm:pins', jsonEncode([for (final p in pins) p.toJson()])); notifyListeners(); }

  // ---- mašina ----
  Car? get car { final j = _read('vm:car', {}); return j is Map && j['lat'] != null ? Car.fromJson(j) : null; }
  Future<void> park(Car? c) async {
    if (c == null) { await prefs.remove('vm:car'); } else { await prefs.setString('vm:car', jsonEncode(c.toJson())); }
    notifyListeners();
  }

  /// Žemėlapio žymekliai (web/src/main.ts setPins)
  List<Map<String, dynamic>> mapPins({bool show = true}) => !show ? [] : [
        for (final p in pins) {'id': 'pin:${p.id}', 'lon': p.lon, 'lat': p.lat, 'icon': p.icon, 'label': p.name},
        if (car case final c?) {'id': 'car', 'lon': c.lon, 'lat': c.lat, 'icon': '🚗', 'label': 'My car'},
      ];
}

final local = Local();
