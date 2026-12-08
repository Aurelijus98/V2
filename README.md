# Aurora Globe — fotorealistinis 3D gaublys (100 % nemokamas)

Flutter gaublys, kurį GPU piešia savo šeideriu (`shaders/earth.frag`): web
naršyklėje per CanvasKit/WebGL, Android ir iOS per Impeller, be jokio Mapbox ar
mokamo rakto. Tai pagrindas socialinei platformai: nuotraukoms, slaptoms vietoms,
grupėms ir pokalbiams.

## Ką matote

* **Žemė iš kosmoso** pagal tikrą saulę. Saulės padėtį skaičiuoja
  `core/sun_calculator.dart` (NOAA / Meeus), o LIVE režimas rodo dabartinį momentą.
* **Diena:** NASA Blue Marble paviršius ir Mapterhorn reljefo šešėliai (kalnai
  matyti prie terminatoriaus). Vandenynuose saulės atspindys skaičiuojamas pagal
  GGX ir Fresnel. Debesys yra 8K ir meta šešėlius ant žemės.
* **Naktis:** miestų šviesos iš NASA Black Marble. Debesys jas pridengia, o virš
  miestų švyti oranžiškai.
* **Atmosfera:** fizikinis Rayleigh + Mie + ozono sklaidos modelis. Iš jo
  savaime gaunama auksinė prieblandos juosta, rausvi debesys saulėlydžio metu ir
  mėlynas pakraštys.
* **Fonas:** Paukščių Takas tikromis galaktinėmis koordinatėmis, sukamas pagal
  žvaigždinį laiką.
* **Valdymas:** neliečiamas gaublys pamažu sukasi. Galima tempti, sukti su
  inercija, artinti ratuku, žnybiu ar dvigubu bakstelėjimu, skristi per greitus
  šuolius (Niujorkas, Tokija, Vilnius, Dubajus).
* **Spalvos:** HDR → ACES filmic → sRGB, su ditheringu (gradientuose nėra juostų).
* **Gatvių lygis (web):** priartinus daugiau nei ~3,4 zoom, gaublys sklandžiai
  perduoda kamerą MapLibre GL. Tada matosi Esri palydovo nuotraukos, Mapterhorn
  3D reljefas ir **Overture Maps 3D pastatai** su tikru aukščiu ir aukštais.
  Greiti šuoliai nuskraidina iki zoom 15,8 ir 62° pasvirimo. Atitolinus kamera
  grįžta į kosminį gaublį.
* **Naktinis miestas:** kai saulė nusileidžia, pastatuose įsijungia šviečiantys
  langai, gatvės švyti oranžiškai, o iš toliau matomos NASA Black Marble šviesos.
* **Švarus ekranas:** viršutinė juosta kompaktiška (laikas, vieta, LIVE). Rodyklė
  atidaro daugiau informacijos (data, saulėtekis ir saulėlydis), o akies mygtukas
  paslepia visus valdiklius.

Tekstūros yra „mip atlasai“: analitiškai parenkamas lygis, todėl vaizdas
nemirguliuoja ir nėra siūlės ties 180°. Iš pradžių įkeliamas 4K rinkinys
(~6,5 MB), o pajėgiuose kompiuteriuose jis automatiškai pakeičiamas 8K
(~23 MB, `space/gpu_caps*.dart`).

## Kaip išmėginti

```bash
flutter pub get
flutter run -d chrome          # web
flutter build web --release --no-web-resources-cdn   # → build/web (bet koks statinis serveris)
```

Android APK kol kas nekuriamas: pirmiausia daromas web. Kai prireiks, jį galima
sukurti rankiniu būdu: **Actions → Android APK → Run workflow**.

## Duomenys ir licencijos (visi nemokami)

| Sluoksnis | Šaltinis | Licencija |
|---|---|---|
| Dienos paviršius | NASA Blue Marble Next Generation (GIBS) | viešoji nuosavybė |
| Miestų šviesos | NASA/NOAA VIIRS Black Marble 2016 (GIBS) | viešoji nuosavybė |
| Vanduo (atspindžiai) | NASA MODIS Water Mask (GIBS) | viešoji nuosavybė |
| Reljefas | Mapterhorn (Copernicus GLO-30 ir kt.) | nemokama, reikia nurodyti šaltinį |
| Debesys, Paukščių Takas | Solar System Scope 8K | CC BY 4.0 |
| 3D pastatai (gatvių lygis) | Overture Maps (PMTiles, be serverio ir rakto) | ODbL / CDLA Permissive 2.0 |
| Gatvės naktį | OpenFreeMap (OpenStreetMap) | ODbL |
| Palydovas (gatvių lygis) | Esri World Imagery | nemokama, reikia nurodyti šaltinį |
| Variklis | MapLibre GL JS 5.24.1, PMTiles 4.5.0 (`web/vendor/`) | BSD-3 |

Tekstūras iš šių šaltinių atkuria `tool/earth_textures.py` (numpy, Pillow, scipy).

## Architektūra

```
lib/
├── main.dart                       ProviderScope, OLED tema, edge-to-edge
├── core/                           sun_calculator, timezone_service (offline), tema, glass UI
└── features/globe/
    ├── globe_controller.dart       Riverpod: LIVE laikrodis, slankiklis, data, kamera, scena
    ├── globe_screen.dart           gaublys → HUD → laiko panelė → greiti šuoliai
    ├── space/
    │   ├── space_globe_view.dart   šeiderio gaublys: tekstūrų lygiai, gestai, sukimasis, skrydžiai
    │   ├── globe_camera.dart       perspektyvinė kamera (36,87° FOV), flyTo lankas
    │   ├── celestial.dart          GMST ir galaktinės koordinatės (žvaigždėms)
    │   └── earth_textures.dart     4K → 8K tekstūrų įkėlimas
    ├── closeup/                    gatvių lygis (web): MapLibre, Overture pastatai, naktiniai langai
    ├── lighting/                   saulės fazės, prieblandos juostos
    └── widgets/                    HUD, LIVE, 00–24 slankiklis su haptika, greiti šuoliai
shaders/earth.frag                  fizikinis Žemės ir atmosferos šeideris
tool/earth_textures.py              tekstūrų atlasų generatorius
```

## Toliau

* Gatvių lygis Android ir iOS (dabar telefono programėlėje matomas tik kosminis
  gaublys).
* Antras etapas: nuotraukų smeigtukai, slaptos vietos, grupės ir pokalbiai
  (`GlobeScreen` jau turi `mapOverlays`, `sideRail` ir `bottomDock`).
