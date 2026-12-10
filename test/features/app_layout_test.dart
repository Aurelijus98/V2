import 'package:aurora_globe/core/geo/geo_point.dart';
import 'package:aurora_globe/core/sun_calculator.dart';
import 'package:aurora_globe/core/timezone_service.dart';
import 'package:aurora_globe/core/ui/app_icons.dart';
import 'package:aurora_globe/core/ui/glass_controls.dart';
import 'package:aurora_globe/core/ui/layout.dart';
import 'package:aurora_globe/features/home/aurora_home_screen.dart';
import 'package:aurora_globe/features/map/gps/user_location.dart';
import 'package:aurora_globe/features/map/lighting/scene_lighting.dart';
import 'package:aurora_globe/features/map/map_scene_port.dart';
import 'package:aurora_globe/features/places/my_places.dart';
import 'package:aurora_globe/features/search/search_bar.dart';
import 'package:aurora_globe/features/timeline/timeline_controller.dart';
import 'package:aurora_globe/main.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoopScene implements MapScenePort {
  @override
  void applyLighting(SceneLighting lighting) {}
  @override
  void applyNightOverlay(SubsolarPoint subsolar) {}
  @override
  Future<void> flyTo(
    GeoPoint target, {
    double zoom = 15.2,
    double pitch = 56,
    double bearing = 0,
  }) async {}
  @override
  void zoomBy(double delta) {}
  @override
  void zoomVelocity(double levelsPerSecond) {}
  @override
  void setUserLocation(UserLocation? location) {}
  @override
  void setFollowUser(bool follow, {bool withHeading = false}) {}
  @override
  Future<void> recenter() async {}
  @override
  ValueListenable<bool> get followingUser => ValueNotifier<bool>(false);
  @override
  Future<void> returnToGlobe() async {}
}

const _photon = '''
{"type":"FeatureCollection","features":[
  {"type":"Feature","geometry":{"type":"Point","coordinates":[25.2797,54.6872]},
   "properties":{"name":"Vilnius","country":"Lithuania","osm_key":"place","osm_value":"city"}}
]}
''';

/// Pumps the whole app at [size] (logical px) past the splash.
Future<ProviderContainer> _pumpApp(
  WidgetTester tester,
  Size size, {
  double top = 0,
  double bottom = 0,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.view.viewPadding = FakeViewPadding(top: top, bottom: bottom);
  tester.view.padding = FakeViewPadding(top: top, bottom: bottom);
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      clockProvider.overrideWithValue(() => DateTime.utc(2026, 12, 7, 13)),
      photonClientProvider.overrideWithValue(
        MockClient((_) async => http.Response(_photon, 200)),
      ),
      auroraMapLayerProvider.overrideWithValue(
        (_) => const ColoredBox(color: Color(0xFF000000)),
      ),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const AuroraGlobeApp(),
    ),
  );
  container.read(timelineControllerProvider.notifier).attachScene(_NoopScene());
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 2700));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  return container;
}

Rect _rect(WidgetTester tester, Finder f) => tester.getRect(f);

/// A mouse parked in the middle of the map; move it with `moveTo`.
Future<TestGesture> _mouse(WidgetTester tester) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: const Offset(800, 400));
  addTearDown(mouse.removePointer);
  await tester.pump();
  return mouse;
}

Future<void> _settle(WidgetTester tester, [int ms = 600]) async {
  await tester.pump();
  await tester.pump(Duration(milliseconds: ms));
}

double _sidebarWidth(WidgetTester tester) =>
    _rect(tester, find.byKey(const Key('app-sidebar'))).width;

/// No two of [rects] overlap (a 1 px touch is allowed).
void _expectNoOverlap(Map<String, Rect> rects) {
  final names = rects.keys.toList();
  for (var i = 0; i < names.length; i++) {
    for (var j = i + 1; j < names.length; j++) {
      final a = rects[names[i]]!.deflate(0.5);
      final b = rects[names[j]]!.deflate(0.5);
      expect(
        a.overlaps(b),
        isFalse,
        reason: '${names[i]} $a overlaps ${names[j]} $b',
      );
    }
  }
}

void main() {
  setUpAll(TimezoneService.initialize);
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    MyPlaces.resetForTest();
    SidebarPin.resetForTest();
  });

  group('phone (412 x 915)', () {
    const size = Size(412, 915);

    testWidgets(
      'chat-app layout: menu on top, search pill at the bottom (no tabbar)',
      (tester) async {
        await _pumpApp(tester, size, top: 24, bottom: 16);

        // Present.
        expect(find.byKey(const Key('top-menu')), findsOneWidget);
        expect(find.byKey(const Key('phone-search')), findsOneWidget);
        expect(find.byKey(const Key('map-controls')), findsOneWidget);
        expect(find.byTooltip('Add'), findsOneWidget);
        expect(find.byTooltip('Back to the globe'), findsOneWidget);
        expect(find.byTooltip('My location'), findsOneWidget);
        expect(find.text('LIVE'), findsOneWidget);

        // Gone: bottom tabbar (all sections live in the sidebar drawer),
        // wide sidebar, floating account button, `i`, zoom pill, menu in bar.
        expect(find.byKey(const Key('phone-nav')), findsNothing);
        expect(find.byKey(const Key('app-sidebar')), findsNothing);
        expect(find.byKey(const Key('account-button')), findsNothing);
        expect(find.byTooltip('Sources & licenses'), findsNothing);
        expect(find.byTooltip('Zoom in'), findsNothing);
        expect(find.byType(AuroraSearchBar), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(AuroraSearchBar),
            matching: find.byTooltip('Menu'),
          ),
          findsNothing,
        );

        final pill = _rect(tester, find.byKey(const Key('phone-search')));
        final controls = _rect(tester, find.byKey(const Key('map-controls')));
        final menu = _rect(tester, find.byKey(const Key('top-menu')));
        final live = _rect(tester, find.text('LIVE'));

        // Pill directly above the bottom safe area; controls on the right
        // above the pill; menu top left.
        expect(pill.bottom, lessThanOrEqualTo(size.height - 16));
        expect(pill.bottom, greaterThan(size.height - 40));
        expect(controls.bottom, lessThanOrEqualTo(pill.top));
        expect(controls.right, greaterThan(size.width - 70));
        expect(menu.top, greaterThanOrEqualTo(24));
        expect(menu.left, lessThan(70));
        expect(live.bottom, lessThanOrEqualTo(pill.top));
        _expectNoOverlap({
          'pill': pill,
          'controls': controls,
          'menu': menu,
          'live': live,
        });
        for (final r in [pill, controls, menu, live]) {
          expect(
            Offset.zero & size,
            isNot(predicate<Rect>((s) => !s.contains(r.topLeft))),
          );
        }
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('My Location sits in the pill after the mic, not the stack', (
      tester,
    ) async {
      await _pumpApp(tester, size, top: 24, bottom: 16);
      final pill = find.byKey(const Key('phone-search'));
      final loc = find.descendant(
        of: pill,
        matching: find.byTooltip('My location'),
      );
      expect(loc, findsOneWidget);
      // Not in the right-hand button stack any more.
      expect(
        find.descendant(
          of: find.byKey(const Key('map-controls')),
          matching: find.byTooltip('My location'),
        ),
        findsNothing,
      );
      final mic = find.descendant(
        of: pill,
        matching: find.byTooltip('Voice input'),
      );
      expect(mic, findsOneWidget);
      final divider = find.byKey(const Key('pill-divider'));
      expect(divider, findsOneWidget);
      // Order, left to right: mic, divider, My Location, at the pill's end.
      final m = _rect(tester, mic);
      final d = _rect(tester, divider);
      final l = _rect(tester, loc);
      final p = _rect(tester, pill);
      expect(m.right, lessThanOrEqualTo(d.left + 4));
      expect(d.right, lessThanOrEqualTo(l.left + 4));
      expect(l.right, greaterThan(p.right - 16));
      expect(l.right, lessThanOrEqualTo(p.right));
      // Same toggle behaviour as before: the icon is white 70 % until lit.
      final icon = tester.widget<Icon>(
        find.descendant(of: loc, matching: find.byType(Icon)),
      );
      expect(icon.icon, LucideIcons.locateFixed);
      expect(icon.size, AppIcon.small);
      expect(icon.color, AppIcon.idle);
      expect(tester.takeException(), isNull);
    });

    testWidgets('one icon set: Lucide, 20 px on map chrome, 22 px in drawer', (
      tester,
    ) async {
      await _pumpApp(tester, size, top: 24, bottom: 16);
      // The top menu and the right-hand buttons: the same glass circle.
      final menu = _rect(tester, find.byKey(const Key('top-menu')));
      final add = _rect(tester, find.byTooltip('Add'));
      final globe = _rect(tester, find.byTooltip('Back to the globe'));
      expect(menu.size, add.size);
      expect(globe.size, add.size);
      for (final f in [
        find.byKey(const Key('top-menu')),
        find.byTooltip('Add'),
        find.byTooltip('Back to the globe'),
      ]) {
        final i = tester.widget<Icon>(
          find.descendant(of: f, matching: find.byType(Icon)),
        );
        expect(i.size, AppIcon.small);
        expect(i.color, AppIcon.idle);
        expect(i.icon!.fontFamily, startsWith('Lucide'));
      }
      // Drawer icons are 22 px Lucide outline icons; Map is active emerald.
      await tester.tap(find.byKey(const Key('top-menu')));
      await _settle(tester);
      final mapIcon = tester.widget<Icon>(
        find.descendant(
          of: find.byKey(const Key('drawer-map')),
          matching: find.byType(Icon),
        ),
      );
      expect(mapIcon.size, AppIcon.nav);
      expect(mapIcon.color, AppIcon.active);
      expect(mapIcon.icon!.fontFamily, startsWith('Lucide'));
      final placesIcon = tester.widget<Icon>(
        find.descendant(
          of: find.byKey(const Key('drawer-places')),
          matching: find.byType(Icon),
        ),
      );
      expect(placesIcon.size, AppIcon.nav);
      expect(placesIcon.color, AppIcon.idle);
      expect(placesIcon.icon!.fontFamily, startsWith('Lucide'));
    });

    testWidgets(
      'map buttons: one flat, crisp container (no blur, no gradient)',
      (tester) async {
        await _pumpApp(tester, size, top: 24, bottom: 16);
        final group = find.descendant(
          of: find.byKey(const Key('map-controls')),
          matching: find.byType(GlassGroup),
        );
        expect(group, findsOneWidget);
        // Add and globe live in the same rounded container, one column wide.
        final g = _rect(tester, group);
        expect(g.width, kGlassButton);
        expect(_rect(tester, find.byTooltip('Add')).width, kGlassButton);
        expect(
          _rect(tester, find.byTooltip('Back to the globe')).width,
          kGlassButton,
        );
        // The surface: flat fill, no gradient, no blurred shadow, no backdrop.
        for (final box in tester.widgetList<DecoratedBox>(
          find.descendant(
            of: find.byType(GlassSurface),
            matching: find.byType(DecoratedBox),
          ),
        )) {
          final d = box.decoration as BoxDecoration;
          expect(d.gradient, isNull);
          for (final sh in d.boxShadow ?? const <BoxShadow>[]) {
            expect(sh.blurRadius, 0);
          }
        }
        expect(
          find.descendant(
            of: find.byKey(const Key('map-controls')),
            matching: find.byType(BackdropFilter),
          ),
          findsNothing,
        );
      },
    );

    testWidgets('results open upward above the pill', (tester) async {
      await _pumpApp(tester, size, top: 24, bottom: 16);
      final field = find.descendant(
        of: find.byKey(const Key('phone-search')),
        matching: find.byType(TextField),
      );
      await tester.tap(field);
      await tester.pump();
      await tester.enterText(field, 'Vilnius');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 100));
      final pill = _rect(tester, find.byKey(const Key('phone-search')));
      final hit = _rect(tester, find.text('Lithuania'));
      expect(hit.bottom, lessThanOrEqualTo(pill.top));
      expect(hit.top, greaterThanOrEqualTo(24));
      expect(hit.left, greaterThanOrEqualTo(pill.left));
      expect(tester.takeException(), isNull);
    });

    testWidgets('the keyboard never covers the search pill', (tester) async {
      await _pumpApp(tester, size, top: 24, bottom: 16);
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      await tester.pump();
      final pill = _rect(tester, find.byKey(const Key('phone-search')));
      expect(pill.bottom, lessThanOrEqualTo(size.height - 320));
      // Controls and LIVE step aside while typing.
      expect(find.byTooltip('Add').hitTestable(), findsNothing);
      tester.view.resetViewInsets();
      await tester.pump();
      expect(find.byTooltip('Add').hitTestable(), findsOneWidget);
    });

    testWidgets('My places opens a bottom sheet via drawer; back closes it', (
      tester,
    ) async {
      await _pumpApp(tester, size, top: 24, bottom: 16);
      await tester.tap(find.byKey(const Key('top-menu')));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('drawer-places')));
      await _settle(tester, 300);
      await _settle(tester);
      expect(find.text('My Pins'), findsOneWidget);
      expect(find.byKey(const Key('side-panel')), findsNothing);
      final sheet = _rect(tester, find.text('My Pins'));
      expect(sheet.top, greaterThan(size.height / 3));

      // Android back: the sheet closes, the app stays.
      final popped = await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(popped, isTrue);
      expect(find.text('My Pins'), findsNothing);
      expect(find.byKey(const Key('phone-search')), findsOneWidget);
    });

    testWidgets('Saved opens via drawer and shows an honest empty state', (
      tester,
    ) async {
      await _pumpApp(tester, size, top: 24, bottom: 16);
      await tester.tap(find.byKey(const Key('top-menu')));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('drawer-saved')));
      await _settle(tester, 300);
      await _settle(tester);
      expect(find.text('Nothing saved yet'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
    });

    testWidgets('the menu button opens the sidebar as a left drawer', (
      tester,
    ) async {
      await _pumpApp(tester, size, top: 24, bottom: 16);
      expect(find.byKey(const Key('phone-drawer')), findsNothing);
      await tester.tap(find.byKey(const Key('top-menu')));
      await _settle(tester, 100);
      // Slides in from the left edge.
      expect(
        _rect(tester, find.byKey(const Key('phone-drawer'))).right,
        lessThan(AppLayout.sidebar + 20),
      );
      await tester.pump(const Duration(milliseconds: 400));
      final drawer = _rect(tester, find.byKey(const Key('phone-drawer')));
      expect(drawer.left, 0);
      expect(drawer.height, size.height);
      expect(drawer.width, AppLayout.sidebar + 20);
      // Same content as the PC sidebar: logo + name, sections, account and
      // About at the bottom.
      expect(find.text('VeroMaps'), findsOneWidget);
      for (final k in [
        'map',
        'places',
        'spots',
        'saved',
        'news',
        'account',
        'about',
      ]) {
        expect(find.byKey(Key('drawer-$k')), findsOneWidget, reason: k);
      }
      expect(find.text('About & map data'), findsOneWidget);
      expect(
        _rect(tester, find.byKey(const Key('drawer-about'))).bottom,
        greaterThan(size.height - 90),
      );
      // The same outline icons as everywhere.
      for (final i in tester.widgetList<Icon>(
        find.descendant(
          of: find.byKey(const Key('phone-drawer')),
          matching: find.byType(Icon),
        ),
      )) {
        expect(i.icon!.fontFamily, startsWith('Lucide'));
      }
      // The bottom search pill stays put underneath (no bottom tabbar).
      expect(find.byKey(const Key('phone-search')), findsOneWidget);
      expect(find.byKey(const Key('phone-nav')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the drawer closes: outside tap, close button, Esc, back', (
      tester,
    ) async {
      await _pumpApp(tester, size, top: 24, bottom: 16);
      Future<void> open() async {
        await tester.tap(find.byKey(const Key('top-menu')));
        await _settle(tester);
        expect(find.byKey(const Key('phone-drawer')), findsOneWidget);
      }

      Future<void> closed() async {
        await _settle(tester);
        expect(find.byKey(const Key('phone-drawer')), findsNothing);
      }

      await open();
      await tester.tapAt(Offset(size.width - 20, 400));
      await closed();

      await open();
      await tester.tap(find.byKey(const Key('drawer-close')));
      await closed();

      await open();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await closed();

      await open();
      expect(await tester.binding.handlePopRoute(), isTrue);
      await closed();
      expect(tester.takeException(), isNull);
    });

    testWidgets('a drawer section opens its sheet; About opens the dialog', (
      tester,
    ) async {
      await _pumpApp(tester, size, top: 24, bottom: 16);
      await tester.tap(find.byKey(const Key('top-menu')));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('drawer-places')));
      await _settle(tester, 300);
      await _settle(tester);
      expect(find.byKey(const Key('phone-drawer')), findsNothing);
      expect(find.text('My Pins'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await _settle(tester);
      expect(find.text('My Pins'), findsNothing);

      await tester.tap(find.byKey(const Key('top-menu')));
      await _settle(tester);
      expect(find.byKey(const Key('phone-drawer')), findsOneWidget);
      await tester.tap(find.byKey(const Key('drawer-about')));
      await _settle(tester, 300);
      await _settle(tester);
      expect(find.text('Map data & sources'), findsOneWidget);
    });
  });

  group('wide (1440 x 900)', () {
    const size = Size(1440, 900);

    testWidgets('collapsed rail by default; the map keeps its layout', (
      tester,
    ) async {
      await _pumpApp(tester, size);

      expect(find.byKey(const Key('app-sidebar')), findsOneWidget);
      expect(_sidebarWidth(tester), AppLayout.rail);
      // Collapsed rail: active pill stays tightly wrapped around the icon
      // (40 px wide, centred inside the 64 px rail, never clipped to the right
      // border).
      final activeMapBox = _rect(
        tester,
        find.descendant(
          of: find.byKey(const Key('nav-map')),
          matching: find.byType(Container),
        ),
      );
      expect(activeMapBox.width, closeTo(40, 0.5));
      expect(activeMapBox.left, closeTo(12, 0.5));
      expect(activeMapBox.right, closeTo(AppLayout.rail - 12, 0.5));
      // One tree, never swapped: the sidebar's parts are there but clipped
      // away and invisible on the rail (nothing to hit).
      expect(find.byKey(const Key('nav-search')), findsOneWidget);
      expect(
        find.byKey(const Key('sidebar-search')).hitTestable(),
        findsNothing,
      );
      expect(find.byKey(const Key('sidebar-pin')).hitTestable(), findsNothing);
      expect(find.text('VeroMaps').hitTestable(), findsNothing);
      expect(find.byKey(const Key('phone-nav')), findsNothing);
      expect(find.byKey(const Key('phone-search')), findsNothing);
      expect(find.byKey(const Key('top-menu')), findsNothing);
      expect(find.byKey(const Key('account-button')), findsNothing);
      expect(find.byTooltip('Zoom in'), findsOneWidget);

      final sidebar = _rect(tester, find.byKey(const Key('app-sidebar')));
      final controls = _rect(tester, find.byKey(const Key('map-controls')));
      final live = _rect(tester, find.text('LIVE'));
      expect(sidebar.left, 0);
      expect(sidebar.height, size.height);
      expect(controls.right, greaterThan(size.width - 70));
      expect(controls.bottom, greaterThan(size.height - 40));
      // LIVE centred in the map area (right of the rail).
      final mapCentre = (AppLayout.rail + size.width) / 2;
      expect((live.center.dx - mapCentre).abs(), lessThan(12));
      _expectNoOverlap({
        'sidebar': sidebar,
        'controls': controls,
        'live': live,
      });
      expect(tester.takeException(), isNull);
    });

    testWidgets('hover slides the full sidebar out over the map', (
      tester,
    ) async {
      await _pumpApp(tester, size);
      final liveBefore = _rect(tester, find.text('LIVE'));
      final mouse = await _mouse(tester);

      await mouse.moveTo(const Offset(30, 300));
      await tester.pump();
      // Opens at once (animating), full ~180 ms later.
      await tester.pump(const Duration(milliseconds: 250));
      expect(_sidebarWidth(tester), AppLayout.sidebar);
      expect(find.byKey(const Key('sidebar-search')), findsOneWidget);
      expect(find.text('VeroMaps'), findsOneWidget);
      for (final s in [
        'map',
        'places',
        'spots',
        'saved',
        'news',
        'account',
        'about',
      ]) {
        expect(find.byKey(Key('nav-$s')), findsOneWidget, reason: s);
      }
      // An overlay: the map area did not move.
      expect(_rect(tester, find.text('LIVE')), liveBefore);
      expect(find.byKey(const Key('sidebar-pin')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'leaving hides it after ~300 ms; coming back does not flicker',
      (tester) async {
        await _pumpApp(tester, size);
        final mouse = await _mouse(tester);
        await mouse.moveTo(const Offset(30, 300));
        await _settle(tester, 300);
        expect(_sidebarWidth(tester), AppLayout.sidebar);

        // Out of the sidebar and back in within the delay: stays out.
        await mouse.moveTo(const Offset(800, 400));
        await tester.pump(const Duration(milliseconds: 200));
        await mouse.moveTo(const Offset(100, 300));
        await tester.pump(const Duration(milliseconds: 600));
        expect(_sidebarWidth(tester), AppLayout.sidebar);

        // Out for good: not yet at 200 ms, folded after the delay + slide.
        await mouse.moveTo(const Offset(800, 400));
        await tester.pump(const Duration(milliseconds: 200));
        expect(_sidebarWidth(tester), AppLayout.sidebar);
        await tester.pump(const Duration(milliseconds: 150));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 400));
        expect(_sidebarWidth(tester), AppLayout.rail);
        expect(
          find.byKey(const Key('sidebar-search')).hitTestable(),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('pin locks it open and the map area shrinks; unpin undoes', (
      tester,
    ) async {
      await _pumpApp(tester, size);
      final mouse = await _mouse(tester);
      await mouse.moveTo(const Offset(30, 300));
      await _settle(tester, 300);
      await tester.tap(find.byKey(const Key('sidebar-pin')));
      await _settle(tester);
      expect(SidebarPin.pinned.value, isTrue);

      // The mouse leaves: it stays open, and the map gave way to it.
      await mouse.moveTo(const Offset(900, 400));
      await tester.pump(const Duration(milliseconds: 900));
      expect(_sidebarWidth(tester), AppLayout.sidebar);
      final live = _rect(tester, find.text('LIVE'));
      final mapCentre = (AppLayout.sidebar + size.width) / 2;
      expect((live.center.dx - mapCentre).abs(), lessThan(12));
      expect(
        _rect(tester, find.byKey(const Key('app-sidebar'))).right,
        lessThan(live.left),
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('sidebar_pinned'), isTrue);

      // Unpin: back to the rail once the mouse is away.
      await mouse.moveTo(const Offset(100, 300));
      await tester.pump();
      await tester.tap(find.byKey(const Key('sidebar-pin')));
      await tester.pump();
      await mouse.moveTo(const Offset(900, 400));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(SidebarPin.pinned.value, isFalse);
      expect(_sidebarWidth(tester), AppLayout.rail);
      expect(prefs.getBool('sidebar_pinned'), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a pin saved on the device starts open', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'sidebar_pinned': true,
      });
      await _pumpApp(tester, size);
      expect(SidebarPin.pinned.value, isTrue);
      expect(_sidebarWidth(tester), AppLayout.sidebar);
      expect(find.byKey(const Key('sidebar-search')), findsOneWidget);
      final live = _rect(tester, find.text('LIVE'));
      final mapCentre = (AppLayout.sidebar + size.width) / 2;
      expect((live.center.dx - mapCentre).abs(), lessThan(12));
    });

    testWidgets('touch: tap the rail to open, tap outside to close', (
      tester,
    ) async {
      await _pumpApp(tester, size);
      await tester.tapAt(const Offset(30, 500));
      await _settle(tester);
      expect(_sidebarWidth(tester), AppLayout.sidebar);
      // Tap on the map outside: closes (and nothing else happens).
      await tester.tapAt(const Offset(900, 300));
      await _settle(tester);
      expect(_sidebarWidth(tester), AppLayout.rail);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Esc closes the overlay', (tester) async {
      await _pumpApp(tester, size);
      final mouse = await _mouse(tester);
      await mouse.moveTo(const Offset(30, 300));
      await _settle(tester, 300);
      expect(_sidebarWidth(tester), AppLayout.sidebar);
      // Esc folds it even while the mouse is still over it.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _settle(tester);
      expect(_sidebarWidth(tester), AppLayout.rail);
    });

    testWidgets('the search icon on the rail opens it with the field', (
      tester,
    ) async {
      await _pumpApp(tester, size);
      await tester.tap(find.byKey(const Key('nav-search')));
      await _settle(tester);
      expect(_sidebarWidth(tester), AppLayout.sidebar);
      expect(find.byKey(const Key('sidebar-search')), findsOneWidget);
    });

    testWidgets('My places opens as a right side panel', (tester) async {
      await _pumpApp(tester, size);
      SidebarPin.pinned.value = true;
      await _settle(tester);
      await tester.tap(find.byKey(const Key('nav-places')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      final panel = _rect(tester, find.byKey(const Key('side-panel')));
      expect(panel.width, AppLayout.sidePanel);
      expect(panel.right, greaterThan(size.width - 20));
      expect(find.text('My Pins'), findsOneWidget);
      // Esc closes it on a keyboard.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byKey(const Key('side-panel')), findsNothing);
      await tester.tap(find.byKey(const Key('nav-places')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byKey(const Key('side-panel')), findsOneWidget);
      final popped = await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(popped, isTrue);
      expect(find.byKey(const Key('side-panel')), findsNothing);
    });

    testWidgets('sidebar search results open below the field', (tester) async {
      await _pumpApp(tester, size);
      SidebarPin.pinned.value = true;
      await _settle(tester);
      final field = find.descendant(
        of: find.byKey(const Key('sidebar-search')),
        matching: find.byType(TextField),
      );
      await tester.tap(field);
      await tester.pump();
      await tester.enterText(field, 'Vilnius');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 100));
      final bar = _rect(tester, find.byKey(const Key('sidebar-search')));
      final hit = _rect(tester, find.text('Lithuania'));
      expect(hit.top, greaterThanOrEqualTo(bar.bottom));
      expect(tester.takeException(), isNull);
    });
  });
}
