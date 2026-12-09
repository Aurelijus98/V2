import 'package:aurora_globe/core/sun_calculator.dart';
import 'package:aurora_globe/features/map/aurora_map_style.dart';
import 'package:aurora_globe/features/map/lighting/scene_lighting.dart';
import 'package:flutter_test/flutter_test.dart';

void _validateExpressions(Object? node, String path) {
  if (node is Map<Object?, Object?>) {
    for (final entry in node.entries) {
      _validateExpressions(entry.value, '$path.${entry.key}');
    }
    return;
  }
  if (node is List<Object?>) {
    if (node.isNotEmpty && node.first == 'match') {
      // MapLibre match spec: ["match", input, label1, out1, ..., fallback]
      // Must have >= 5 elements and an odd length (2 header + 2*k pairs + 1 fallback).
      expect(
        node.length >= 5 && node.length.isOdd,
        isTrue,
        reason: 'Invalid MapLibre match expression length (${node.length}) at $path: $node',
      );
      for (var i = 2; i < node.length - 1; i += 2) {
        final label = node[i];
        final isValidLabel =
            label is String || label is num || label is List<Object?>;
        expect(
          isValidLabel,
          isTrue,
          reason: 'Invalid match label at index $i of $path: $label',
        );
      }
    }
    for (var i = 0; i < node.length; i++) {
      _validateExpressions(node[i], '$path[$i]');
    }
  }
}

void main() {
  test('AuroraMapStyle generates valid MapLibre match expressions for both imagery modes', () {
    final lighting = SceneLighting.fromSun(
      SunCalculator.position(
        latitude: 54.6872,
        longitude: 25.2797,
        dateTime: DateTime.utc(2026, 6, 21, 12, 0),
      ),
    );
    final subsolar = SunCalculator.subsolarPoint(DateTime.utc(2026, 6, 21, 12, 0));

    for (final imagery in MapImagery.values) {
      final doc = AuroraMapStyle.document(
        lighting,
        subsolar,
        enableWeb3dFeatures: true,
        imagery: imagery,
      );
      expect(doc['projection'], <String, Object?>{'type': 'globe'});
      _validateExpressions(doc, imagery.name);
    }
  });
}
