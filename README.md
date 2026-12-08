# Aurora Globe — Flutter (Impeller) + MapLibre Native

Fotorealistinis 3D gaublys ir 3D miestų žemėlapis **Android APK, iOS ir Web** iš vienos Flutter kodo bazės, be jokio WebView ir be mokamų raktų.

## Architektūra (0 lago mandatas)

* **3D kosminis gaublys (orbita, zoom ≤ 3,4):** grynas GPU fragment šeideris (`shaders/earth.frag`) per **Impeller** (Android Vulkan/OpenGL ES, iOS Metal) ir CanvasKit/WebGL naršyklėje. NASA Blue/Black Marble, 8K debesys, fizikinė Rayleigh + Mie + ozono atmosfera, Paukščių Takas, švelnios šalių sienos (`0.15–0.35`), didžiųjų raidžių lietuviški šalių pavadinimai ir šviečiantys vietų taškai piešiami tiesiai ant drobės.
* **3D miestai ir gatvių lygis (zoom > 3,4):** oficialus **`maplibre: ^0.4.1`** paketas:
  * **Android / iOS / Desktop:** grynas **MapLibre Native C++** per FFI tiesiai į Flutter `Texture` (Vulkan / OpenGL ES / Metal), be WebView.
  * **Web:** automatiškai naudoja **MapLibre GL JS v6** + PMTiles iš to paties Dart kodo.
  * **Šaltiniai (100 % nemokami):** Esri World Imagery, Mapterhorn DEM reljefas (`hillshade` + 3D reljefas web'e), OpenFreeMap vektorinės plytelės (keliai, vanduo, parkai, naktinės šviečiančios gatvės, šalių sienos ir pavadinimai), Overture Maps 3D pastatai (`pmtiles://`).
* **Suderinta sutemų kreivė:** žemė, vanduo ir 3D pastatai temsta sklandžiai ir sinchroniškai, o fasadai išlaiko subtilų naktinį švytėjimą (netampa juodi, kol žemė dar šviesi). Visi stiliaus atnaujinimai siunčiami atominiu `style.batch(...)`.
* **Jokių `BackdropFilter` (blur) virš žemėlapio:** visi valdikliai naudoja švarius tamsius pusiau permatomus paviršius (`Color(0xD60C0E12)` / `Color(0xEA090B0F)`), kad palaikytų 60–120 FPS.
* **Taškai tik MapLibre sluoksnyje:** visi vietų žymekliai piešiami natyviuose MapLibre `CircleStyleLayer` sluoksniuose (`aurora-places-halo` + `aurora-places-core`), be jokių Flutter `Widget` markerių.

## Funkcionalumas

* **Laiko juosta (`lib/features/timeline/`):** realaus laiko `LIVE` režimas, **`Play / Pause` (Timelapse)** 24 val. paros animacija, saulės aukščio gradiento slankiklis su haptika, kompaktiška tamsi viršutinė juosta su sutrumpinta laiko zona (`EET +2`, `CET +1`, `JST +9`).
* **Vietų Feed'as (`lib/features/feed/`):**
  * **Mobile (Android / iOS):** sklandus `DraggableScrollableSheet` apačioje.
  * **Desktop / Web:** plūduriuojanti kairė šoninė panelė.
  * **Filtrai:** `Visos`, `Populiarios` (auksinis ženkliukas), `Slaptos` (violetinis ženkliukas), `Gamtos`, `Naktis` (dinamiškai filtruoja pagal saulės padėtį dabartiniu laiko juostos momentu).
  * **Našumas:** virtualizuotas sąrašas (`cacheExtent: 360`), `RepaintBoundary` kortelės, `CachedNetworkImage(memCacheWidth: 160)` ir tik kartą per minutę (`minuteEpoch`) atsinaujinantys kortelių laikrodžiai.
* **Kompaktiškas attribution:** `i` mygtukas dešinėje (niekada nesikerta su laiko juosta).

## Projekto struktūra

```
lib/
├── main.dart
├── core/
│   ├── async/latest_only_runner.dart
│   ├── format/time_format.dart
│   ├── geo/geo_point.dart
│   ├── platform/platform_bootstrap*.dart
│   ├── sun_calculator.dart
│   ├── timezone_service.dart
│   ├── theme/app_theme.dart
│   └── ui/surface_panel.dart
└── features/
    ├── home/
    │   ├── aurora_home_screen.dart
    │   └── aurora_strings.dart
    ├── map/
    │   ├── aurora_map_style.dart
    │   ├── map_scene_port.dart
    │   ├── maplibre_closeup_view.dart
    │   ├── space_globe_view.dart
    │   ├── lighting/
    │   ├── space/
    │   └── widgets/attribution_button.dart
    ├── timeline/
    │   ├── timeline_controller.dart
    │   ├── timeline_state.dart
    │   └── widgets/
    └── feed/
        ├── feed_controller.dart
        ├── place.dart
        ├── places_catalog.dart
        └── widgets/
```

## Paleidimas ir kūrimas

Reikalinga Flutter `>= 3.47.0` / Dart `^3.13.0`:

```bash
flutter pub get
flutter analyze
flutter test

# Android APK (MapLibre Native C++ Vulkan / OpenGL ES, minSdk 24)
flutter build apk --release

# iOS (MapLibre Native C++ Metal, iOS 15+, Swift Package Manager)
flutter build ios --release

# Web (MapLibre GL JS v6 + PMTiles iš to paties kodo)
flutter build web --release --no-web-resources-cdn
```
