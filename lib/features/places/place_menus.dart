import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';

import '../../core/geo/geo_point.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/aurora_snack.dart';
import '../../core/ui/swipe_dismiss_sheet.dart';
import '../timeline/timeline_controller.dart';
import '../map/widgets/attribution_button.dart';
import '../search/search_pin.dart';
import 'my_places.dart';
import 'pin_icons.dart';
import '../auth/state/auth_controller.dart';

/// Monochrome palette of the menus and tool cards (neutral dark chrome).
abstract final class MenuColors {
  static const Color icon = Color(0xFFE6E6E4);
  static const Color iconMuted = Color(0xFF8C8C8A);
  static const Color iconSurface = Color(0xFF2A2A28);
  static const Color iconSurfaceMuted = Color(0xFF20201F);
  static const Color spot = icon;
  static const Color pin = icon;
  static const Color car = icon;
  static const Color coords = Color(0xFF1FC774);
  static const Color report = icon;
  static const Color bell = icon;
  static const Color title = Color(0xFFF5F5F4);
  static const Color subtitle = Color(0xFF9C9C9A);
  static const Color hairline = Color(0x14FFFFFF);
}

/// What the map is being used for right now: nothing, choosing where a
/// private pin goes (centre crosshair + confirm), or reading coordinates
/// (of the centre crosshair, or of a long-pressed [point]).
enum MapToolMode { none, dropPin, coordinates }

typedef MapToolState = ({MapToolMode mode, GeoPoint? point});

abstract final class MapTool {
  static final ValueNotifier<MapToolState> state = ValueNotifier<MapToolState>((
    mode: MapToolMode.none,
    point: null,
  ));

  static void dropPin() =>
      state.value = (mode: MapToolMode.dropPin, point: null);

  static void coordinates([GeoPoint? point]) =>
      state.value = (mode: MapToolMode.coordinates, point: point);

  static void close() => state.value = (mode: MapToolMode.none, point: null);
}

// ------------------------------------------------------------------ tiles

/// A rounded menu tile: coloured icon, title, subtitle, optional badge.
class MenuTile extends StatelessWidget {
  const MenuTile({
    super.key,
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.badge,
    this.trailing,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final String? badge;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final soon = badge != null;
    final iconFg = soon ? MenuColors.iconMuted : MenuColors.icon;
    final iconBg = soon ? MenuColors.iconSurfaceMuted : MenuColors.iconSurface;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: AppColors.neutralRaised,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(
            color: MenuColors.hairline,
            width: 1,
            strokeAlign: BorderSide.strokeAlignInside,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          hoverColor: const Color(0x0DFFFFFF),
          splashColor: const Color(0x14FFFFFF),
          highlightColor: const Color(0x0AFFFFFF),
          onTap: () {
            if (!kIsWeb) HapticFeedback.selectionClick();
            onTap();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: iconBg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: const Color(0x18FFFFFF),
                      width: 1,
                      strokeAlign: BorderSide.strokeAlignInside,
                    ),
                  ),
                  alignment: Alignment.center,
                  child: Icon(icon, size: 18, color: iconFg),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                                letterSpacing: -0.1,
                                color: soon
                                    ? const Color(0xFFB8B8B6)
                                    : MenuColors.title,
                              ),
                            ),
                          ),
                          if (badge != null) ...[
                            const SizedBox(width: 8),
                            _Badge(badge!),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          height: 1.25,
                          color: MenuColors.subtitle,
                        ),
                      ),
                    ],
                  ),
                ),
                ?trailing,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: const Color(0xFF2B2B29),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: const Color(0x1EFFFFFF),
          width: 1,
          strokeAlign: BorderSide.strokeAlignInside,
        ),
      ),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
          color: Color(0xFFA0A09E),
        ),
      ),
    );
  }
}

/// A sheet's body: handle, title, the children, and a Cancel button.
class MenuSheet extends StatelessWidget {
  const MenuSheet({
    super.key,
    required this.title,
    required this.children,
    this.cancelLabel = 'Cancel',
    this.scrollable = false,
  });

  final String title;
  final List<Widget> children;
  final String cancelLabel;
  final bool scrollable;

  @override
  Widget build(BuildContext context) {
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
    final maxList = MediaQuery.sizeOf(context).height * 0.55;
    return SheetCard(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHandle(),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 2, 4, 12),
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: MenuColors.title,
                ),
              ),
            ),
            if (scrollable)
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxList),
                child: SingleChildScrollView(
                  physics: SwipeDismissSheet.physics,
                  child: body,
                ),
              )
            else
              body,
            const SizedBox(height: 4),
            SizedBox(
              height: 44,
              child: TextButton(
                style: TextButton.styleFrom(
                  backgroundColor: AppColors.neutralRaised,
                  foregroundColor: MenuColors.title,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: const BorderSide(
                      color: MenuColors.hairline,
                      width: 1,
                      strokeAlign: BorderSide.strokeAlignInside,
                    ),
                  ),
                ),
                onPressed: () => Navigator.of(context).maybePop(),
                child: Text(
                  cancelLabel,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// An honest empty state inside a sheet.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.color,
    required this.title,
    required this.text,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 12),
      child: Column(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: MenuColors.iconSurface,
              shape: BoxShape.circle,
              border: Border.all(
                color: const Color(0x18FFFFFF),
                width: 1,
                strokeAlign: BorderSide.strokeAlignInside,
              ),
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: 22, color: MenuColors.icon),
          ),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: MenuColors.title,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 13,
              height: 1.3,
              color: MenuColors.subtitle,
            ),
          ),
        ],
      ),
    );
  }
}

String _time(DateTime utc) {
  final t = utc.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
}

// ------------------------------------------------------------- + menu

const String _soonSpot =
    'You are signed in. Adding spots is coming soon: photo upload is '
    'not ready yet.';
const String _soonReport =
    'Coming soon: map error reports are not connected yet.';

/// The `+` menu: Add Spot (soon), Add Pin, Park Car, Get coordinates,
/// Report a map error (soon).
Future<void> showAddMenu(BuildContext context, WidgetRef ref) {
  final messenger = context;
  return showAuroraSheet<void>(
    context,
    builder: (sheet) {
      void then(VoidCallback action) {
        Navigator.of(sheet).pop();
        action();
      }

      final car = MyPlaces.car;
      return MenuSheet(
        title: 'Add to the map',
        children: [
          MenuTile(
            icon: LucideIcons.imagePlus,
            color: MenuColors.spot,
            title: 'Add Spot',
            subtitle: 'Discover a public place with photos',
            badge: 'Soon',
            // Protected action: guests get the sign-in sheet first.
            onTap: () => then(
              () => requireAuth(
                messenger,
                () => AuroraSnack.show(messenger, _soonSpot),
                reason: 'Sign in to add spots to the map.',
              ),
            ),
          ),
          MenuTile(
            icon: LucideIcons.mapPin,
            color: MenuColors.pin,
            title: 'Add Pin',
            subtitle: 'Drop a private point for yourself',
            onTap: () => then(MapTool.dropPin),
          ),
          MenuTile(
            icon: LucideIcons.car,
            color: MenuColors.car,
            title: 'Park Car',
            subtitle: car == null
                ? 'Save where you parked'
                : 'Saved ${_time(car.savedAt)} · tap for options',
            onTap: () => then(
              () => car == null
                  ? unawaited(parkCar(messenger))
                  : unawaited(showCarSheet(messenger, ref)),
            ),
          ),
          MenuTile(
            icon: LucideIcons.locateFixed,
            color: MenuColors.coords,
            title: 'Get coordinates',
            subtitle: 'Of the map centre, or long-press any point',
            onTap: () => then(MapTool.coordinates),
          ),
          MenuTile(
            icon: LucideIcons.triangleAlert,
            color: MenuColors.report,
            title: 'Report a map error',
            subtitle: 'A wrong road, name or limit',
            badge: 'Soon',
            onTap: () => then(() => AuroraSnack.show(messenger, _soonReport)),
          ),
        ],
      );
    },
  );
}

/// Saves the car at the device's position, or at the map centre when the
/// position cannot be had (permission denied, no GPS, timeout).
Future<void> parkCar(BuildContext context) async {
  GeoPoint? at;
  var fromGps = false;
  try {
    if (await Geolocator.isLocationServiceEnabled()) {
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.always ||
          permission == LocationPermission.whileInUse) {
        final pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.best,
          ),
        ).timeout(const Duration(seconds: 12));
        at = GeoPoint(pos.latitude, pos.longitude);
        fromGps = true;
      }
    }
  } catch (_) {
    // Falls back to the map centre below.
  }
  at ??= MapCenter.value.value;
  if (!context.mounted) return;
  if (at == null) {
    AuroraSnack.show(
      context,
      'Could not save: no position and no map view yet.',
      icon: LucideIcons.circleAlert,
    );
    return;
  }
  await MyPlaces.parkCar(at);
  if (!context.mounted) return;
  AuroraSnack.show(
    context,
    fromGps
        ? 'Car parked at your position.'
        : 'Location unavailable: car saved at the map centre.',
    icon: LucideIcons.car,
  );
}

/// Parked car options: show it, park here again, clear it.
Future<void> showCarSheet(BuildContext context, WidgetRef ref) {
  final outer = context;
  return showAuroraSheet<void>(
    context,
    builder: (sheet) {
      final car = MyPlaces.car;
      void then(VoidCallback action) {
        Navigator.of(sheet).pop();
        action();
      }

      return MenuSheet(
        title: 'Parked car',
        children: [
          if (car != null)
            MenuTile(
              icon: LucideIcons.navigation,
              color: MenuColors.car,
              title: 'Show my car',
              subtitle:
                  '${formatCoordinates(car.point)} · ${_time(car.savedAt)}',
              onTap: () => then(() => flyToPlace(ref, car)),
            ),
          MenuTile(
            icon: LucideIcons.squareParking,
            color: MenuColors.coords,
            title: 'Park here again',
            subtitle: 'Replace it with your position now',
            onTap: () => then(() => unawaited(parkCar(outer))),
          ),
          MenuTile(
            icon: LucideIcons.trash2,
            color: MenuColors.report,
            title: 'Clear parked car',
            subtitle: 'Remove the car marker',
            onTap: () => then(() {
              unawaited(MyPlaces.clearCar());
              AuroraSnack.show(outer, 'Parked car cleared.');
            }),
          ),
        ],
      );
    },
  );
}

void flyToPlace(WidgetRef ref, MyPlace place) {
  SearchPin.clear();
  final timeline = ref.read(timelineControllerProvider.notifier);
  timeline.followUser(false);
  unawaited(timeline.flyTo(place.point, zoom: 17, pitch: 50));
}

// ------------------------------------------------------------ ≡ menu

/// The search bar's menu: My Pins, My Spots, Notifications.
Future<void> showMainMenu(BuildContext context, WidgetRef ref) {
  final outer = context;
  return showAuroraSheet<void>(
    context,
    builder: (sheet) {
      void then(VoidCallback action) {
        Navigator.of(sheet).pop();
        action();
      }

      final count = MyPlaces.places.value.length;
      return MenuSheet(
        title: 'Menu',
        children: [
          MenuTile(
            icon: LucideIcons.mapPin,
            color: MenuColors.pin,
            title: 'My Pins',
            subtitle: count == 0
                ? 'Your private pins and parked car'
                : '$count saved on this device',
            onTap: () => then(() => unawaited(showMyPins(outer, ref))),
          ),
          MenuTile(
            icon: LucideIcons.images,
            color: MenuColors.spot,
            title: 'My Spots',
            subtitle: 'Public places you shared',
            onTap: () => then(() => unawaited(showMySpots(outer))),
          ),
          MenuTile(
            icon: LucideIcons.bell,
            color: MenuColors.bell,
            title: 'Notifications',
            subtitle: 'News about your spots and pins',
            onTap: () => then(() => unawaited(showNotifications(outer))),
          ),
          MenuTile(
            icon: LucideIcons.info,
            color: MenuColors.subtitle,
            title: 'About & map data',
            subtitle: 'Sources and licenses',
            onTap: () => then(
              () => unawaited(AttributionButton.showAttributionDialog(outer)),
            ),
          ),
        ],
      );
    },
  );
}

/// My Spots: public spots need accounts and photo upload; none yet.
Future<void> showMySpots(BuildContext context) => _showEmpty(
  context,
  title: 'My Spots',
  icon: LucideIcons.images,
  color: MenuColors.spot,
  heading: 'No spots yet',
  text: 'Spots you add will appear here.',
);

/// Notifications: nothing is sent yet, so an honest empty state.
Future<void> showNotifications(BuildContext context) => _showEmpty(
  context,
  title: 'Notifications',
  icon: LucideIcons.bell,
  color: MenuColors.bell,
  heading: 'No notifications',
  text: 'You are all caught up.',
);

/// Saved: saving public spots comes with spots and accounts; until then an
/// honest empty state that points to My Pins.
Future<void> showSaved(BuildContext context) => _showEmpty(
  context,
  title: 'Saved',
  icon: LucideIcons.bookmark,
  color: MenuColors.spot,
  heading: 'Nothing saved yet',
  text: 'Saving public spots is coming soon. Your own pins and parked car are in My places.',
);

Future<void> _showEmpty(
  BuildContext context, {
  required String title,
  required IconData icon,
  required Color color,
  required String heading,
  required String text,
}) {
  return showAuroraSheet<void>(
    context,
    builder: (_) => MenuSheet(
      title: title,
      cancelLabel: 'Close',
      children: [
        EmptyState(icon: icon, color: color, title: heading, text: text),
      ],
    ),
  );
}

/// My Pins: the saved pins and the car; tap flies there, the ⋯ renames or
/// deletes.
Future<void> showMyPins(BuildContext context, WidgetRef ref) {
  final outer = context;
  return showAuroraSheet<void>(
    context,
    builder: (sheet) => ValueListenableBuilder<List<MyPlace>>(
      valueListenable: MyPlaces.places,
      builder: (sheet, places, _) {
        final sorted = [...places]
          ..sort((a, b) {
            if (a.kind != b.kind) return a.kind == MyPlaceKind.car ? -1 : 1;
            return b.savedAt.compareTo(a.savedAt);
          });
        return MenuSheet(
          title: 'My Pins',
          cancelLabel: 'Close',
          scrollable: true,
          children: [
            if (sorted.isEmpty)
              const EmptyState(
                icon: LucideIcons.mapPin,
                color: MenuColors.pin,
                title: 'No pins yet',
                text: 'Use + → Add Pin or Park Car to save a place.',
              ),
            for (final place in sorted)
              MenuTile(
                icon: place.kind == MyPlaceKind.car
                    ? LucideIcons.car
                    : pinIconData(place.icon),
                color: place.kind == MyPlaceKind.car
                    ? MenuColors.car
                    : MenuColors.pin,
                title: place.title,
                subtitle:
                    '${formatCoordinates(place.point)}\n${_time(place.savedAt)}',
                onTap: () {
                  Navigator.of(sheet).pop();
                  flyToPlace(ref, place);
                },
                trailing: PopupMenuButton<String>(
                  tooltip: 'Options',
                  color: AppColors.neutralRaised,
                  icon: const Icon(
                    LucideIcons.ellipsisVertical,
                    color: MenuColors.subtitle,
                  ),
                  onSelected: (action) {
                    if (action == 'edit') {
                      unawaited(
                        showPinEditorSheet(
                          outer,
                          point: place.point,
                          existing: place,
                        ),
                      );
                    } else if (action == 'rename') {
                      unawaited(_rename(outer, place));
                    } else if (action == 'delete') {
                      unawaited(MyPlaces.remove(place.id));
                    }
                  },
                  itemBuilder: (_) => [
                    if (place.kind == MyPlaceKind.pin)
                      const PopupMenuItem(
                        value: 'edit',
                        child: Text(
                          'Edit',
                          style: TextStyle(color: MenuColors.title),
                        ),
                      )
                    else
                      const PopupMenuItem(
                        value: 'rename',
                        child: Text(
                          'Rename',
                          style: TextStyle(color: MenuColors.title),
                        ),
                      ),
                    const PopupMenuItem(
                      value: 'delete',
                      child: Text(
                        'Delete',
                        style: TextStyle(color: Color(0xFFFF8A8F)),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    ),
  );
}

/// Opens the sleek dark editor sheet to set a pin's title and icon, either
/// when dropping a new pin at [point] or when editing an [existing] pin.
Future<MyPlace?> showPinEditorSheet(
  BuildContext context, {
  required GeoPoint point,
  MyPlace? existing,
}) {
  return showAuroraSheet<MyPlace>(
    context,
    builder: (sheet) => _PinEditorSheet(point: point, existing: existing),
  );
}

class _PinEditorSheet extends StatefulWidget {
  const _PinEditorSheet({required this.point, this.existing});

  final GeoPoint point;
  final MyPlace? existing;

  @override
  State<_PinEditorSheet> createState() => _PinEditorSheetState();
}

class _PinEditorSheetState extends State<_PinEditorSheet> {
  late final TextEditingController _title = TextEditingController(
    text: widget.existing?.name ?? '',
  );
  final FocusNode _focus = FocusNode();
  late PinIcon _icon = widget.existing?.icon ?? PinIcon.pin;
  bool _saving = false;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    _title.addListener(_onChanged);
    _focus.addListener(_onChanged);
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _title
      ..removeListener(_onChanged)
      ..dispose();
    _focus
      ..removeListener(_onChanged)
      ..dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    final raw = _title.text.trim();
    final name = raw.isEmpty ? null : raw;
    final MyPlace saved;
    if (widget.existing != null) {
      final id = widget.existing!.id;
      await MyPlaces.updatePin(id, name: name, icon: _icon);
      saved = MyPlaces.places.value.firstWhere(
        (p) => p.id == id,
        orElse: () => widget.existing!.edited(name: name, icon: _icon),
      );
    } else {
      saved = await MyPlaces.addPin(widget.point, name: name, icon: _icon);
    }
    if (mounted) Navigator.of(context).pop(saved);
  }

  @override
  Widget build(BuildContext context) {
    final previewTitle = _title.text.trim().isEmpty
        ? (_isEdit ? 'Pin' : 'New pin')
        : _title.text.trim();
    final focused = _focus.hasFocus;
    const icons = PinIcon.values;
    final row1 = icons.sublist(0, 6);
    final row2 = icons.sublist(6);

    return MenuSheet(
      title: _isEdit ? 'Edit pin' : 'New pin',
      scrollable: true,
      children: [
        // Live preview card: selected icon badge + live title + exact coords.
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: AppColors.neutralRaised,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: MenuColors.hairline,
              width: 1,
              strokeAlign: BorderSide.strokeAlignInside,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: const Color(0xFF1E2621),
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(
                    color: const Color(0x471FC774),
                    width: 1,
                    strokeAlign: BorderSide.strokeAlignInside,
                  ),
                ),
                alignment: Alignment.center,
                child: Icon(
                  pinIconData(_icon),
                  size: 19,
                  color: MenuColors.coords,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      previewTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.1,
                        color: MenuColors.title,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      formatCoordinates(widget.point),
                      style: const TextStyle(
                        fontSize: 12,
                        color: MenuColors.subtitle,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        const Padding(
          padding: EdgeInsets.only(left: 2, bottom: 6),
          child: Text(
            'TITLE',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.7,
              color: MenuColors.subtitle,
            ),
          ),
        ),
        AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 42,
          decoration: BoxDecoration(
            color: focused ? AppColors.neutralRaised : AppColors.neutralField,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: focused
                  ? MenuColors.coords.withValues(alpha: 0.62)
                  : const Color(0x18FFFFFF),
              width: 1,
              strokeAlign: BorderSide.strokeAlignInside,
            ),
          ),
          padding: const EdgeInsets.only(left: 12, right: 6),
          alignment: Alignment.center,
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('pin-title-field'),
                  controller: _title,
                  focusNode: _focus,
                  maxLength: 40,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => unawaited(_save()),
                  style: const TextStyle(
                    color: MenuColors.title,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                  cursorColor: MenuColors.coords,
                  decoration: const InputDecoration.collapsed(
                    hintText: 'Add a title (optional)',
                    hintStyle: TextStyle(
                      color: Color(0xFF757573),
                      fontSize: 14,
                    ),
                  ).copyWith(counterText: ''),
                ),
              ),
              if (_title.text.isNotEmpty)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _title.clear(),
                  child: const SizedBox(
                    width: 28,
                    height: 28,
                    child: Center(
                      child: Icon(
                        LucideIcons.x,
                        size: 15,
                        color: MenuColors.subtitle,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        const Padding(
          padding: EdgeInsets.only(left: 2, bottom: 6),
          child: Text(
            'ICON',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.7,
              color: MenuColors.subtitle,
            ),
          ),
        ),
        for (final row in [row1, row2]) ...[
          Row(
            children: [
              for (var i = 0; i < row.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: _PinIconCell(
                    icon: row[i],
                    selected: _icon == row[i],
                    onTap: () {
                      if (!kIsWeb) HapticFeedback.selectionClick();
                      setState(() => _icon = row[i]);
                    },
                  ),
                ),
              ],
            ],
          ),
          if (row == row1) const SizedBox(height: 6),
        ],
        const SizedBox(height: 14),
        SizedBox(
          height: 44,
          child: FilledButton(
            key: const Key('pin-save-button'),
            style: FilledButton.styleFrom(
              backgroundColor: MenuColors.coords,
              foregroundColor: const Color(0xFF05140C),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: _saving ? null : _save,
            child: Text(
              _isEdit ? 'Save changes' : 'Save pin',
              style: const TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
      ],
    );
  }
}

class _PinIconCell extends StatefulWidget {
  const _PinIconCell({
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final PinIcon icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_PinIconCell> createState() => _PinIconCellState();
}

class _PinIconCellState extends State<_PinIconCell> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    return Semantics(
      button: true,
      selected: selected,
      label: widget.icon.label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          key: Key('pin-icon-${widget.icon.name}'),
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 130),
            height: 50,
            decoration: BoxDecoration(
              color: selected
                  ? const Color(0xFF1E2621)
                  : (_hover ? AppColors.neutralRaised : AppColors.neutralField),
              borderRadius: BorderRadius.circular(11),
              border: Border.all(
                color: selected
                    ? const Color(0x591FC774)
                    : (_hover
                          ? const Color(0x26FFFFFF)
                          : const Color(0x14FFFFFF)),
                width: 1,
                strokeAlign: BorderSide.strokeAlignInside,
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  pinIconData(widget.icon),
                  size: 17,
                  color: selected
                      ? MenuColors.coords
                      : (_hover ? MenuColors.title : const Color(0xFFD2D2D0)),
                ),
                const SizedBox(height: 3),
                Text(
                  widget.icon.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected
                        ? const Color(0xFFD8F7E6)
                        : MenuColors.subtitle,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _rename(BuildContext context, MyPlace place) {
  final controller = TextEditingController(text: place.name ?? '');
  return showAuroraSheet<void>(
    context,
    builder: (sheet) {
      void save() {
        unawaited(MyPlaces.rename(place.id, controller.text));
        Navigator.of(sheet).pop();
      }

      return MenuSheet(
        title: 'Rename',
        children: [
          TextField(
            controller: controller,
            autofocus: true,
            maxLength: 40,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => save(),
            style: const TextStyle(color: MenuColors.title, fontSize: 15),
            cursorColor: MenuColors.coords,
            decoration: InputDecoration(
              hintText: place.title,
              hintStyle: const TextStyle(color: Color(0x99D5DCE6)),
              counterStyle: const TextStyle(color: MenuColors.subtitle),
              filled: true,
              fillColor: const Color(0x14FFFFFF),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 48,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: MenuColors.coords,
                foregroundColor: const Color(0xFF05140C),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
              onPressed: save,
              child: const Text(
                'Save',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      );
    },
  ).whenComplete(controller.dispose);
}

// ------------------------------------------------------- map tool overlay

/// While a map tool is on: the centre crosshair (Add Pin, Get coordinates)
/// and a card above the bottom controls with its actions.
class MapToolOverlay extends StatelessWidget {
  const MapToolOverlay({super.key, required this.bottom});

  /// Distance from the screen bottom to just above the bottom controls.
  final double bottom;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<MapToolState>(
      valueListenable: MapTool.state,
      builder: (context, tool, _) {
        if (tool.mode == MapToolMode.none) return const SizedBox.shrink();
        final crosshair = tool.point == null;
        final card = tool.mode == MapToolMode.dropPin
            ? const _DropPinCard()
            : _CoordinatesCard(point: tool.point);
        return Stack(
          children: [
            if (crosshair)
              const Positioned.fill(
                child: IgnorePointer(child: Center(child: _Crosshair())),
              ),
            Positioned(
              left: 12,
              right: 12,
              bottom: bottom,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: kIsWeb ? PointerInterceptor(child: card) : card,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Crosshair extends StatelessWidget {
  const _Crosshair();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: 56,
      height: 56,
      child: CustomPaint(painter: _CrosshairPainter()),
    );
  }
}

class _CrosshairPainter extends CustomPainter {
  const _CrosshairPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final shadow = Paint()
      ..color = const Color(0x99000000)
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final line = Paint()
      ..color = const Color(0xFFFFFFFF)
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    for (final p in [shadow, line]) {
      canvas
        ..drawCircle(c, 11, p)
        ..drawLine(c.translate(-26, 0), c.translate(-15, 0), p)
        ..drawLine(c.translate(15, 0), c.translate(26, 0), p)
        ..drawLine(c.translate(0, -26), c.translate(0, -15), p)
        ..drawLine(c.translate(0, 15), c.translate(0, 26), p);
    }
    canvas.drawCircle(c, 2.6, Paint()..color = MenuColors.coords);
  }

  @override
  bool shouldRepaint(_CrosshairPainter oldDelegate) => false;
}

class _ToolCard extends StatelessWidget {
  const _ToolCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SheetCard(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
        child: Material(type: MaterialType.transparency, child: child),
      ),
    );
  }
}

class _DropPinCard extends StatelessWidget {
  const _DropPinCard();

  @override
  Widget build(BuildContext context) {
    return _ToolCard(
      child: Row(
        children: [
          const Icon(LucideIcons.mapPin, color: MenuColors.pin, size: 22),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Move the map to put the crosshair where the pin goes',
              style: TextStyle(
                fontSize: 13,
                height: 1.25,
                color: MenuColors.title,
              ),
            ),
          ),
          TextButton(
            onPressed: MapTool.close,
            style: TextButton.styleFrom(foregroundColor: MenuColors.subtitle),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: MenuColors.coords,
              foregroundColor: const Color(0xFF05140C),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: () async {
              final at = MapCenter.value.value;
              if (at == null) return;
              MapTool.close();
              final saved = await showPinEditorSheet(context, point: at);
              if (saved != null && context.mounted) {
                AuroraSnack.show(
                  context,
                  saved.name != null
                      ? 'Saved “${saved.title}”'
                      : 'Pin saved at ${formatCoordinates(at)}',
                  icon: pinIconData(saved.icon),
                );
              }
            },
            child: const Text(
              'Drop pin',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

class _CoordinatesCard extends StatefulWidget {
  const _CoordinatesCard({required this.point});

  /// A long-pressed point, or null for the live map centre.
  final GeoPoint? point;

  @override
  State<_CoordinatesCard> createState() => _CoordinatesCardState();
}

class _CoordinatesCardState extends State<_CoordinatesCard> {
  bool _copied = false;
  Timer? _reset;

  @override
  void didUpdateWidget(_CoordinatesCard old) {
    super.didUpdateWidget(old);
    if (old.point != widget.point) _copied = false;
  }

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    setState(() => _copied = true);
    _reset?.cancel();
    _reset = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<GeoPoint?>(
      valueListenable: MapCenter.value,
      builder: (context, center, _) {
        final at = widget.point ?? center;
        final text = at == null ? '—' : formatCoordinates(at);
        return _ToolCard(
          child: Row(
            children: [
              const Icon(
                LucideIcons.locateFixed,
                color: MenuColors.coords,
                size: 22,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.point == null
                          ? 'Map centre (lat, lng)'
                          : 'Pressed point (lat, lng)',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: MenuColors.subtitle,
                      ),
                    ),
                    const SizedBox(height: 2),
                    SelectableText(
                      text,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: MenuColors.title,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: _copied
                      ? const Color(0xFF0E9F5B)
                      : MenuColors.coords,
                  foregroundColor: const Color(0xFF05140C),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: at == null ? null : () => _copy(text),
                icon: Icon(
                  _copied ? LucideIcons.check : LucideIcons.copy,
                  size: 20,
                ),
                label: Text(
                  _copied ? 'Copied' : 'Copy',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                tooltip: 'Close',
                onPressed: MapTool.close,
                icon: const Icon(LucideIcons.x, color: MenuColors.subtitle),
              ),
            ],
          ),
        );
      },
    );
  }
}
