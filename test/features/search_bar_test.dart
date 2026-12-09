import 'package:aurora_globe/core/theme/app_theme.dart';
import 'package:aurora_globe/core/timezone_service.dart';
import 'package:aurora_globe/features/search/search_bar.dart';
import 'package:aurora_globe/features/timeline/timeline_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  setUpAll(TimezoneService.initialize);

  const body = '''
{"type":"FeatureCollection","features":[
  {"type":"Feature","geometry":{"type":"Point","coordinates":[25.2797,54.6872]},
   "properties":{"name":"Vilnius","country":"Lithuania","osm_key":"place","osm_value":"city"}}
]}
''';

  Future<ProviderContainer> pumpBar(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        clockProvider.overrideWithValue(() => DateTime.utc(2026, 12, 7, 10)),
        photonClientProvider.overrideWithValue(
          MockClient((_) async => http.Response(body, 200)),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.oled(),
          home: const Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: EdgeInsets.all(14),
                child: SizedBox(width: 400, child: AuroraSearchBar()),
              ),
            ),
          ),
        ),
      ),
    );
    return container;
  }

  testWidgets('type, results open, pick flies and closes without assertions', (
    tester,
  ) async {
    await pumpBar(tester);

    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Vilnius');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
    expect(find.text('Vilnius'), findsWidgets);

    // Dropdown must sit directly beneath the search bar (exact width, not full screen).
    final barRect = tester.getRect(find.byType(AuroraSearchBar));
    final hitRect = tester.getRect(find.text('Lithuania'));
    expect(hitRect.top, greaterThanOrEqualTo(barRect.bottom));
    expect(hitRect.top, lessThan(barRect.bottom + 90));
    expect(hitRect.left, greaterThanOrEqualTo(barRect.left));
    expect(hitRect.right, lessThanOrEqualTo(barRect.right));

    await tester.tap(find.text('Vilnius').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);

    // Reopen and clear — the overlay must hide cleanly.
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Kaunas');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
  });
}