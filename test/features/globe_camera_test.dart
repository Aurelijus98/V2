import 'dart:ui' show Offset, Size;

import 'package:flutter/painting.dart' show EdgeInsets;

import 'package:aurora_globe/core/geo/geo_point.dart';
import 'package:aurora_globe/features/map/lighting/night_overlay.dart';
import 'package:aurora_globe/features/map/space/globe_camera.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const viewport = Size(412, 915);
  const camera = GlobeCamera(center: GeoPoint(54.6872, 25.2797), zoom: 1.65);

  test('camera centre projects to the viewport centre', () {
    final p = camera.project(camera.center, viewport)!;
    expect(p.dx, closeTo(206, 1e-6));
    expect(p.dy, closeTo(457.5, 1e-6));
  });

  test('camera padding moves the centre into the free space', () {
    const padding = EdgeInsets.only(top: 240, bottom: 200);
    final p = camera.project(camera.center, viewport, padding: padding)!;
    expect(p.dx, closeTo(206, 1e-6));
    expect(p.dy, closeTo(240 + (915 - 440) / 2, 1e-6));
  });

  test('east is right, north is up, the far side is hidden', () {
    final east = camera.project(const GeoPoint(54.6872, 35), viewport)!;
    final north = camera.project(const GeoPoint(62, 25.2797), viewport)!;
    expect(east.dx, greaterThan(206));
    expect(north.dy, lessThan(457.5));
    expect(camera.project(const GeoPoint(-54.6872, -154.72), viewport), isNull);
  });

  test('dragging right turns the globe east-to-west under the finger', () {
    final moved = camera.panBy(const Offset(40, 0));
    expect(moved.center.longitude, lessThan(camera.center.longitude));
    expect(moved.center.latitude, camera.center.latitude);
    final up = camera.panBy(const Offset(0, 40));
    expect(up.center.latitude, greaterThan(camera.center.latitude));
  });

  test('fly hits both ends and arcs out in between', () {
    const tokyo = GlobeCamera(center: GeoPoint(35.6905, 139.696), zoom: 3.4);
    final start = GlobeCamera.fly(camera, tokyo, 0);
    final end = GlobeCamera.fly(camera, tokyo, 1);
    final mid = GlobeCamera.fly(camera, tokyo, 0.5);
    expect(start.center.angularDistanceTo(camera.center), lessThan(1e-6));
    expect(end.center.angularDistanceTo(tokyo.center), lessThan(1e-6));
    expect(mid.zoom, lessThan((camera.zoom + tokyo.zoom) / 2));
  });

  test('unproject is the inverse of project across the visible hemisphere', () {
    for (final point in const <GeoPoint>[
      GeoPoint(54.6872, 25.2797),
      GeoPoint(60.0, 32.0),
      GeoPoint(45.0, 10.0),
      GeoPoint(35.0, 40.0),
    ]) {
      final projected = camera.project(point, viewport)!;
      final back = camera.unproject(projected, viewport)!;
      expect(back.latitude, closeTo(point.latitude, 1e-4));
      expect(back.longitude, closeTo(point.longitude, 1e-4));
    }
    // Corner of tall viewport is space outside Earth disc.
    expect(camera.unproject(const Offset(5, 5), viewport), isNull);
  });

  test('zoomAt keeps the geographic anchor pinned under the pinch point', () {
    const anchor = Offset(260, 390);
    final before = camera.unproject(anchor, viewport)!;
    final zoomed = camera.zoomAt(2.4, anchor, viewport);
    expect(zoomed.zoom, closeTo(2.4, 1e-6));
    final projected = zoomed.project(before, viewport)!;
    expect((projected - anchor).distance, lessThan(0.5));
  });

  test('night overlay zoom fade matches the Mapbox expression', () {
    expect(NightOverlay.alphaFactorAtZoom(1.65), 1);
    expect(NightOverlay.alphaFactorAtZoom(4.5), 1);
    expect(NightOverlay.alphaFactorAtZoom(5.75), closeTo(0.5, 1e-9));
    expect(NightOverlay.alphaFactorAtZoom(7), 0);
    expect(NightOverlay.alphaFactorAtZoom(16), 0);
  });
}
