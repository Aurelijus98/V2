import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/geo/geo_point.dart';
import '../map/web/aurora_web.dart';

/// What the user saved for themselves: private pins and where the car is.
enum MyPlaceKind { pin, car }

/// Curated set of monochrome icons a user can assign to a private pin.
enum PinIcon {
  pin('Pin'),
  home('Home'),
  work('Work'),
  star('Favorite'),
  heart('Saved'),
  food('Food'),
  coffee('Coffee'),
  tent('Camp'),
  mountain('View'),
  camera('Photo'),
  flag('Flag'),
  shopping('Shop');

  const PinIcon(this.label);

  final String label;
}

@immutable
class MyPlace {
  const MyPlace({
    required this.id,
    required this.kind,
    required this.point,
    required this.createdAt,
    required this.updatedAt,
    this.name,
    this.icon = PinIcon.pin,
  });

  final String id;

  /// The user's own name for it (null: a default title is shown).
  final String? name;
  final MyPlaceKind kind;
  final PinIcon icon;
  final GeoPoint point;

  /// When it was made and last changed (UTC); a future sync to the V2
  /// server keeps the newer [updatedAt].
  final DateTime createdAt;
  final DateTime updatedAt;

  /// When it was saved, for the lists.
  DateTime get savedAt => createdAt;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'kind': kind.name,
    'lat': point.latitude,
    'lng': point.longitude,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    if (name != null) 'name': name,
    if (icon != PinIcon.pin) 'icon': icon.name,
  };

  static String? _cleanName(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  MyPlace renamed(String? next) => edited(name: next, icon: icon);

  MyPlace edited({String? name, PinIcon? icon}) => MyPlace(
    id: id,
    kind: kind,
    point: point,
    createdAt: createdAt,
    updatedAt: DateTime.now().toUtc(),
    name: _cleanName(name),
    icon: icon ?? this.icon,
  );

  /// The title shown in lists.
  String get title => name ?? (kind == MyPlaceKind.car ? 'Parked car' : 'Pin');

  static MyPlace? fromJson(Object? json) {
    if (json is! Map) return null;
    final lat = json['lat'];
    final lng = json['lng'];
    final kind = MyPlaceKind.values.asNameMap()[json['kind']];
    if (lat is! num || lng is! num || kind == null) return null;
    if (!lat.isFinite || !lng.isFinite || lat.abs() > 90 || lng.abs() > 180) {
      return null;
    }
    final created =
        DateTime.tryParse('${json['createdAt'] ?? ''}') ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final id = json['id'];
    final icon = PinIcon.values.asNameMap()[json['icon']] ?? PinIcon.pin;
    return MyPlace(
      id: id is String && id.isNotEmpty ? id : newPlaceId(),
      kind: kind,
      icon: icon,
      point: GeoPoint(lat.toDouble(), lng.toDouble()),
      createdAt: created,
      updatedAt: DateTime.tryParse('${json['updatedAt'] ?? ''}') ?? created,
      name: json['name'] is String ? _cleanName(json['name'] as String) : null,
    );
  }
}

/// A random (version 4) UUID: stable ids that a server can keep as they are.
String newPlaceId() {
  final r = math.Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = [for (final x in b) x.toRadixString(16).padLeft(2, '0')].join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

/// Where the user's places live. Today only on the device
/// ([LocalPinsRepository]); a remote one (the V2 server) can take its place
/// or sit behind it later without the UI changing.
abstract interface class PinsRepository {
  /// Every saved place (pins, the car; spots later).
  Future<List<MyPlace>> loadAll();

  /// Replaces what is saved with [places].
  Future<void> saveAll(List<MyPlace> places);
}

/// Places kept on the device with shared_preferences (web: localStorage).
/// No network, no keys.
class LocalPinsRepository implements PinsRepository {
  const LocalPinsRepository();

  static const String storageKey = 'my_places_v1';

  @override
  Future<List<MyPlace>> loadAll() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(storageKey);
    if (raw == null) return const <MyPlace>[];
    final list = jsonDecode(raw);
    if (list is! List) return const <MyPlace>[];
    return <MyPlace>[for (final item in list) ?MyPlace.fromJson(item)];
  }

  @override
  Future<void> saveAll(List<MyPlace> places) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      storageKey,
      jsonEncode([for (final p in places) p.toJson()]),
    );
  }
}

/// The user's places through a [PinsRepository] (on the device for now)
/// and drawn on the map (web: aurora_pin.js markers; MapLibre
/// Native: the map's widget layer). They are back after a reload.
abstract final class MyPlaces {
  static const int maxPins = 200;

  /// Swap for a remote or syncing repository once V2 has its server.
  static PinsRepository repository = const LocalPinsRepository();

  static final ValueNotifier<List<MyPlace>> places =
      ValueNotifier<List<MyPlace>>(const <MyPlace>[]);

  static bool _loaded = false;

  static List<MyPlace> get pins =>
      places.value.where((p) => p.kind == MyPlaceKind.pin).toList();

  static MyPlace? get car {
    for (final p in places.value) {
      if (p.kind == MyPlaceKind.car) return p;
    }
    return null;
  }

  /// Reads the saved places (once); safe to call again.
  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      _publish(await repository.loadAll());
    } catch (_) {
      // Unreadable storage: start empty rather than fail.
      _publish(const <MyPlace>[]);
    }
  }

  static Future<MyPlace> addPin(
    GeoPoint point, {
    String? name,
    PinIcon icon = PinIcon.pin,
  }) {
    final now = DateTime.now().toUtc();
    final trimmed = name?.trim();
    final pin = MyPlace(
      id: newPlaceId(),
      kind: MyPlaceKind.pin,
      icon: icon,
      name: trimmed == null || trimmed.isEmpty ? null : trimmed,
      point: point,
      createdAt: now,
      updatedAt: now,
    );
    final pins = [...MyPlaces.pins, pin];
    final kept = pins.length > maxPins
        ? pins.sublist(pins.length - maxPins)
        : pins;
    return _save(<MyPlace>[?car, ...kept]).then((_) => pin);
  }

  static Future<MyPlace> parkCar(GeoPoint point) {
    final now = DateTime.now().toUtc();
    final car = MyPlace(
      id: newPlaceId(),
      kind: MyPlaceKind.car,
      point: point,
      createdAt: now,
      updatedAt: now,
    );
    return _save(<MyPlace>[car, ...pins]).then((_) => car);
  }

  static Future<void> clearCar() => _save(pins);

  static Future<void> clearPins() => _save(<MyPlace>[?car]);

  static Future<void> rename(String id, String? name) =>
      _save([for (final p in places.value) p.id == id ? p.renamed(name) : p]);

  static Future<void> updatePin(
    String id, {
    String? name,
    PinIcon? icon,
  }) => _save([
    for (final p in places.value)
      p.id == id ? p.edited(name: name, icon: icon) : p,
  ]);

  static Future<void> remove(String id) =>
      _save(places.value.where((p) => p.id != id).toList());

  static Future<void> _save(List<MyPlace> next) async {
    _publish(next);
    try {
      await repository.saveAll(next);
    } catch (_) {
      // Shown for this session even if the device would not keep it.
    }
  }

  static void _publish(List<MyPlace> next) {
    places.value = List<MyPlace>.unmodifiable(next);
    syncWeb();
  }

  /// Sends the places to the web markers (again once the map is there).
  static void syncWeb() {
    setWebSavedPlaces([
      for (final p in places.value)
        <String, Object?>{
          'id': p.id,
          'kind': p.kind.name,
          'icon': p.icon.name,
          'title': p.name ?? '',
          'lat': p.point.latitude,
          'lng': p.point.longitude,
        },
    ]);
  }

  @visibleForTesting
  static void resetForTest() {
    _loaded = false;
    places.value = const <MyPlace>[];
  }
}

/// Where the map is looking: the centre crosshair's coordinate (the camera
/// centre; the HUD insets are symmetric, so it is the screen centre).
abstract final class MapCenter {
  static final ValueNotifier<GeoPoint?> value = ValueNotifier<GeoPoint?>(null);
}

/// A long press on the street map, for the coordinates sheet.
abstract final class MapLongPress {
  static final StreamController<GeoPoint> _events =
      StreamController<GeoPoint>.broadcast();

  static Stream<GeoPoint> get events => _events.stream;

  static void report(GeoPoint point) => _events.add(point);
}

/// Decimal degrees with 6 decimals (about 10 cm), latitude first.
String formatCoordinates(GeoPoint p) =>
    '${p.latitude.toStringAsFixed(6)}, ${p.longitude.toStringAsFixed(6)}';
