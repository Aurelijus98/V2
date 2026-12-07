# Aurora Globe — 3D gaublio branduolys

Flutter + `mapbox_maps_flutter` 2.31 (Mapbox Maps SDK v11, Standard 3D stilius) gaublys
su 3D reljefu, realaus laiko saulės šviesa ir šešėliais, offline laiko zonomis ir
glassmorphism HUD. Tai pagrindas socialinei platformai: nuotraukoms, slaptoms vietoms,
grupėms ir pokalbiams.

## Kaip išmėginti

* **Naršyklėje (telefone ar kompiuteryje):** https://aurelijus98.github.io/V2/
  Ši web peržiūra automatiškai sukompiliuojama ir įkeliama po kiekvieno `main`
  atnaujinimo (`.github/workflows/pages.yml`). Gaublys čia supaprastintas (žr.
  „Web peržiūra“ žemiau), o HUD, laikas ir saulės skaičiavimai yra tas pats programos kodas.
* **Android telefone, su tikru Mapbox 3D:** atsisiųskite `aurora-globe.apk` iš
  **Releases → aurora-latest** (`.github/workflows/android.yml`). Pirmiausia
  **Settings → Secrets and variables → Actions** nustatykite `MAPBOX_ACCESS_TOKEN`
  (`pk.…`). Be jo APK atsidarys žetono nustatymo ekrane.
* **Lokaliai:** `flutter run -d chrome` (web) arba `flutter run` (Android/iOS).

## Paleidimas

```bash
flutter pub get

# Viešas (pk.) žetonas perduodamas kompiliavimo metu
flutter run --dart-define=MAPBOX_ACCESS_TOKEN=pk.…

# arba iš failo: nukopijuokite env/mapbox.example.json → env/mapbox.json
flutter build apk --release --dart-define-from-file=env/mapbox.json
```

### Mapbox žetonai

| Žetonas | Kam | Kur |
|---|---|---|
| `MAPBOX_ACCESS_TOKEN` (`pk.…`) | žemėlapio stiliai, plytelės, reljefas | `--dart-define` / `--dart-define-from-file` |
| `MAPBOX_DOWNLOADS_TOKEN` (`sk.…`, scope `DOWNLOADS:READ`) | Mapbox Maven repozitorija | `~/.gradle/gradle.properties`, `-P…`, aplinkos kintamasis arba `android/local.properties` |

`android/settings.gradle.kts` užregistruoja Mapbox Maven repozitoriją
(`https://api.mapbox.com/downloads/v2/releases/maven`) visiems Gradle projektams ir
apriboja ją `com.mapbox.*` grupėmis. Jei `MAPBOX_DOWNLOADS_TOKEN` nustatytas, jis
siunčiamas kaip Basic auth (`mapbox` / token). Be jo naudojama vieša `releases`
prieiga, kurią naudoja ir pats Mapbox Flutter įskiepis.

### Android

* `compileSdk = 36`, `targetSdk = 36`, `minSdk = max(23, flutter.minSdkVersion)`
  (Flutter 3.50 minimumas yra 24).
* Release versija pasirašoma `android/key.properties` raktu (`storeFile`,
  `storePassword`, `keyAlias`, `keyPassword`). Jei šio failo nėra, naudojamas debug
  raktas, todėl `flutter build apk --release` veikia iškart.
* `INTERNET` ir `ACCESS_NETWORK_STATE` leidimai yra pagrindiniame manifeste (Flutter
  šablonas `INTERNET` deklaruoja tik debug/profile versijoms).
* Edge-to-edge: `SystemUiMode.edgeToEdge`, permatomos sistemos juostos, OLED juodas
  langas ir paleidimo ekranas, piešiama po kameros išpjova (`shortEdges`).

## Architektūra

```
lib/
├── main.dart                         ProviderScope, platformos paleidimas, OLED tema, edge-to-edge
├── core/
│   ├── platform/platform_bootstrap*.dart  Android/iOS: Mapbox žetonas · web: įpakuotas Roboto
│   ├── sun_calculator.dart           NOAA / Jean Meeus: azimutas, aukštis, saulėtekis, vidurdienis,
│   │                                 saulėlydis, auksinė valanda, prieblanda, subsolarinis taškas
│   ├── timezone_service.dart         offline: lat_lng_to_timezone + IANA DB (timezone/latest_all)
│   ├── async/latest_only_runner.dart in-flight apsauga (tik paskutinė reikšmė) + Throttler
│   ├── format/time_format.dart       HH:mm:ss, datos, trukmės
│   ├── geo/geo_point.dart
│   ├── theme/app_theme.dart          OLED dizaino žetonai, sistemos juostų stilius
│   └── ui/                           GlassPanel / GlassPill, MeasureSize, MissingTokenScreen
└── features/globe/
    ├── globe_state.dart              GlobeState (momentas UTC, zona, saulė, apšvietimas), SolarDay
    ├── globe_controller.dart         Riverpod Notifier: LIVE laikrodis, slankiklis, data, kamera, scena
    ├── globe_screen.dart             Stack: žemėlapis → mapOverlays → HUD → sideRail → bottomDock
    ├── globe_destinations.dart       Niujorkas, Tokija, Vilnius, Dubajus (zoom 15.8, pitch 62°)
    ├── lighting/
    │   ├── scene_lighting.dart       saulės aukštis → kryptinė/aplinkos šviesa, preset, dangus
    │   └── night_overlay.dart        dienos/nakties riba (0°, −6°, −12°, −18° juostos) GeoJSON
    ├── map/
    │   ├── globe_scene_port.dart     sąsaja tarp kontrolerio ir atvaizdavimo (testuojama)
    │   ├── mapbox_globe_scene.dart   globe projekcija, DEM reljefas, setLights, lightPreset,
    │   │                             SkyLayer, nakties sluoksnis, flyTo, ornamentai
    │   ├── globe_map_view.dart       MapWidget, sukuriamas vieną kartą ir niekada neperstatomas
    │   └── platform_map_layer*.dart  Android/iOS → Mapbox, web → peržiūros gaublys
    ├── preview/                      web peržiūros gaublys (žr. žemiau)
    └── widgets/                      HUD, LIVE, laiko slankiklis su haptika, greiti šuoliai
```

### Našumas

* `GlobeMapView` nestebi jokio providerio. `MapWidget` sukuriamas `initState` metu ir
  grąžinamas tas pats egzempliorius, todėl laikrodžio tiksėjimas jo neperstato.
  Scenos pakeitimai siunčiami imperatyviai per `GlobeScenePort`.
* Kiekviena HUD eilutė yra atskiras `Consumer` su siauru
  `ref.watch(globeControllerProvider.select(...))`. Kas sekundę perstatomas tik
  laikrodžio tekstas ir slankiklio rankenėlė.
* `setLights` ir nakties sluoksnio atnaujinimai eina per `LatestOnlyRunner`. Kol
  ankstesnis kvietimas vyksta, tarpinės reikšmės praleidžiamos ir vėliau vykdoma tik
  naujausia.
* `SceneLighting` ir subsolarinis taškas kvantuojami 0,1° tikslumu. Native tiltas
  kviečiamas tik tada, kai pokytis matomas (LIVE režime maždaug kas 24 s).
* Kameros centras atnaujinamas iki ~12 kartų per sekundę (`Throttler` 80 ms), o
  tikslus centras imamas per `onMapIdleListener` → `getCameraState()`.

### Saulės šviesa

| Saulės aukštis | Kryptinė šviesa | `lightPreset` |
|---|---|---|
| < 0° | naktis `#1A2639` | `night` (įsijungia langų ir gatvių šviesos) |
| 0°–12° | auksinė `#FF9E44` → šiltai balta | `day` |
| > 12° | šiltai balta → balta | `day` |

`DirectionalLight.direction = [azimutas, (90 − aukštis).clamp(0, 90)]`,
`castShadows: true`.

### Web peržiūra (localhost)

`mapbox_maps_flutter` veikia tik Android ir iOS, todėl web versijoje žemėlapio
sluoksnį pakeičia `PreviewGlobeView`. Tai fragmentų šeiderio gaublys
(`shaders/preview_globe.frag`) su Natural Earth kontūrais. Jis naudoja tą patį
`GlobeScenePort`, tas pačias nakties juostas, `lightPreset` ir halo spalvas. HUD,
laikrodis, laiko zonos ir saulės skaičiavimai yra tas pats programos kodas.
Pastatų, reljefo ir šešėlių web versijoje nėra. Jie rodomi tik telefone.

```bash
flutter run -d chrome
# arba statinis paketas, veikiantis be jokių CDN:
flutter build web --release --no-web-resources-cdn
cd build/web && python -m http.server 8080   # → http://localhost:8080
```

Tekstūrą `assets/preview/earth_mask.png` sugeneruoja `tool/preview_texture.py`
iš `world-atlas` (Natural Earth 1:50m). Tekstūra ir šriftai yra tik web
turinys (`platforms: [web]`), todėl į APK jie nepatenka.

### 2-asis etapas: plėtros taškai

```dart
GlobeScreen(
  mapOverlays: [PhotoPinsLayer(), SecretSpotsLayer()], // tarp žemėlapio ir HUD
  sideRail: SocialRail(),                              // dešinysis kraštas, tarp HUD skydelių
  bottomDock: ChatDock(),                              // po greitų šuolių juosta
)
```

Šoninis bėgelis automatiškai išdėstomas tarp išmatuotų viršutinio ir apatinio HUD.
Mapbox logotipas, atribucija ir kompasas perkeliami už stiklinių skydelių ribų.

## Testai

```bash
flutter analyze   # No issues found
flutter test      # 55 testai
```

* `SunCalculator` lyginamas su NREL SPA (pvlib) 8 vietose: aukštis ±0,03°,
  azimutas ±0,05°, saulėtekis ir saulėlydis ±60 s, vidurdienis ±20 s. Taip pat
  tikrinama poliarinė diena ir naktis.
* Laiko zonos: miestai, DST, `UTC+05:30`, vandenynai, ribinės koordinatės.
* Nakties sluoksnio geometrija: uždari žiedai, poliai per saulėgrįžas, lygiadienis.
* `LatestOnlyRunner`: iš 100 pateiktų reikšmių kviečiama tik pirma ir paskutinė.
* Kontroleris (su netikra scena) ir HUD valdikliai: laikrodis, slankiklis išjungia
  LIVE, haptika kertant saulėtekį, 320 dp pločio ekranas.
