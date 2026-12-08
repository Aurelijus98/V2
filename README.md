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
  GGX ir Fresnel. Debesys meta šešėlius ant žemės.
* **Naktis:** miestų šviesos iš NASA Black Marble. Debesys jas pridengia, o virš
  miestų švyti oranžiškai.
* **Atmosfera:** fizikinis Rayleigh + Mie + ozono sklaidos modelis. Iš jo
  savaime gaunama auksinė prieblandos juosta, rausvi debesys saulėlydžio metu ir
  mėlynas pakraštys.
* **Fonas:** Paukščių Takas tikromis galaktinėmis koordinatėmis, sukamas pagal
  žvaigždinį laiką.
* **Valdymas:** neliečiamas gaublys pamažu sukasi. Galima tempti, sukti su
  inercija ir skristi per greitus šuolius (Niujorkas, Tokija, Vilnius, Dubajus).
  Artinimas yra sklandus (su švelniu įsibėgėjimu): pelės ratukas, nešiojamojo
  kompiuterio jutiklinio kilimėlio žnybis ar dviem pirštais, telefono žnybis,
  dvigubas bakstelėjimas, mygtukai **+ / −** dešinėje ir klavišai `+` `−`
  `PageUp` `PageDown`, rodyklės sukioja vaizdą.
* **Spalvos:** HDR → ACES filmic → sRGB, su ditheringu (gradientuose nėra juostų).
* **Gatvių lygis (web):** priartinus daugiau nei ~3,4 zoom, gaublys sklandžiai
  perduoda kamerą MapLibre GL. Tada matosi Esri palydovo nuotraukos, Mapterhorn
  3D reljefas ir **Overture Maps 3D pastatai** su tikru aukščiu ir aukštais.
  Gyvenvietėse (nuo ~14–15 zoom) palydovo nuotrauką pakeičia švarus pieštas
  pagrindas iš OpenFreeMap: keliai, parkai, vanduo, geležinkeliai. Nuotraukoje
  matomi pakrypę stogai ir šešėliai nebedubliuoja 3D pastatų, o spalvos keičiasi
  pagal saulę (diena, auksinė valanda, naktis). Už miestų (kalnai, laukai,
  miškai) tikra nuotrauka lieka iki pat zoom 19 ant tikro reljefo, o keliai
  nupiešiami ant jos.
  Greiti šuoliai nuskraidina iki zoom 15,8 ir 62° pasvirimo. Perėjimas
  nešokinėja: MapLibre rodo tą patį Blue Marble paviršių ir tuos pačius debesis
  kaip kosminis gaublys, ir jie pamažu užleidžia vietą palydovo nuotraukai.
  Atitolinant kamera pirma išsilygina (be pasvirimo, šiaurė viršuje), kyla
  toliau ir tik tada sklandžiai pereina į kosminį gaublį.
* **Pastatai:** fasadų spalva paimama iš Overture / OpenStreetMap
  (`facade_color`, šiek tiek sušvelninta), kitaip pagal medžiagą (stiklas,
  metalas, plyta, betonas…). Kur duomenų nėra, parenkamas natūralus akmens ar
  tinko atspalvis, o dangoraižiams stiklo ir plieno tonas, skirtingas
  kaimynams. Šonus apšviečia tikra saulės kryptis. Plonos ore „kabančios“
  plokštės (stogeliai, perėjimai be atramų duomenyse) nerodomos, o visas
  pastatas visada stovi ant žemės.
* **Tikri saulės šešėliai:** WebGL2 šešėlių žemėlapis (`web/js/aurora_shadows.js`,
  MapLibre custom layer). Pastatai aplink kamerą (1,6 km kompiuteryje, 1 km
  telefone) piešiami iš saulės krypties į 4096² (telefone 2048²) gylio
  tekstūrą. Tada kiekvienas matomas paviršius (gatvės, stogai, fasadai)
  patamsinamas ten, kur saulės nesimato. Kraštai švelnūs (3×3 PCF), šešėliai
  melsvi nuo dangaus šviesos, saulėlydžio metu violetiniai, o kryptis ir ilgis
  tiksliai pagal saulės padėtį laiko slankiklyje. Geometrija perskaičiuojama
  dalimis po ~8 ms kadre, kad vaizdas nestrigtų.
  Šešėliai krenta ant tikro reljefo (128×128 reljefo tinklelis priima ir meta
  šešėlius): pastato šešėlis nusileidžia šlaitu, kalnas užtemdo slėnį, o nuo
  saulės nusisukę šlaitai švelniai patamsėja.
* **Pastatai ant žemės, kalnai lieka kalnais:** pasaulinis reljefo modelis
  (Copernicus DSM) miestuose turi kauburius ten, kur stovi pastatai, todėl
  MapLibre juos pakeldavo į orą. Dabar kiekviena reljefo plytelė darbiniame
  sraute (`web/js/aurora_terrain.js`) „atveriama“ (minimumo, po to maksimumo
  filtras ~110 m spinduliu). Pastatų ir kvartalų kauburiai dingsta, o kalvos,
  slėniai ir kalnų šlaitai lieka. Reljefas nebeišlyginamas: iš orbitos jis
  šiek tiek paryškintas (×1,25), o gatvių lygyje tikro mastelio (×1,0).
* **Kamera nelenda į kalnus ir pastatus:** jei judesys ar pasvirimas nuleistų
  kamerą žemiau reljefo (su atsarga) arba į pastatą, ji pakeliama toje pačioje
  vietoje ir toliau žiūri į tą patį tašką. Pasvirimas ir artinimas tiesiog
  sustoja ties kliūtimi. Žemės aukštis po kamera imamas ir ten, kur MapLibre
  plytelių neturi (už kadro).
* **Šalių sienos ir pavadinimai:** švelnios, pusiau permatomos linijos su
  lengvu išliejimu. Jos piešiamos iš atstumo lauko tekstūros
  (`assets/earth/borders.webp`), todėl bet kuriame artinime yra vienodo
  ploto ekrane. Linijos yra po debesimis, artinant ryškėja, o naktį vos
  švyti. Pavadinimai lietuviškai (CLDR), mažomis išretintomis didžiosiomis
  raidėmis su minkštu šešėliu. Pirma išryškėja didžiosios šalys, mažesnės
  atsiranda artinant, persidengiantys pavadinimai laukia vietos, o prie
  horizonto nublanksta. Gatvių lygyje tas pačias sienas ir pavadinimus tęsia
  MapLibre (OpenFreeMap). Priartinus prie šalies lengvai užrašomi ir miestai
  (OSM `name:lt`, jei yra): pirma didieji, artinant – mažesni, o gatvių
  lygyje jie nublanksta.
* **Naktinis miestas:** sutemus fasadai tolygiai patamsėja iki ramaus tamsiai
  mėlyno (be margų langų), gatvės švyti oranžiškai, o iš toliau matomos NASA
  Black Marble šviesos.
* **Švarus ekranas:** viršutinė juosta kompaktiška (laikas, vieta, LIVE). Rodyklė
  atidaro daugiau informacijos (data, saulėtekis ir saulėlydis), o akies mygtukas
  paslepia visus valdiklius.

## Greitis

* Tekstūros yra WebP „mip atlasai“: analitiškai parenkamas lygis, todėl vaizdas
  nemirguliuoja ir nėra siūlės ties 180°. Spalva, debesys, šviesos ir reljefas
  laikomi atskiruose failuose (debesys ir šviesos pilki, šviesos ir reljefas
  perpus mažesnės raiškos), todėl spalvos neišplaukia.
* Įkeliama pakopomis: pirmas kadras rodomas iš 2K rinkinio (~1 MB, maždaug per
  2 s), tada fone įkeliamas 4K (~3,8 MB). 8K (~13 MB) įkeliamas tik priartinus ir
  tik pajėgiuose įrenginiuose (`space/gpu_caps*.dart`).
* Pirmo kadro tekstūros ir šeideris siunčiami kartu su Flutter varikliu
  (`preload` `web/index.html`), o ne po jo. 8K įkeliamas tik kamerai kurį laiką
  pabuvus arti orbitoje, niekada skrydžio metu ir ne prie gatvių lygio, kad
  nekonkuruotų su žemėlapio plytelėmis.
* GPU: visi WebGL kontekstai (gaublys ir MapLibre) prašo
  `powerPreference: high-performance`, todėl nešiojamuosiuose kompiuteriuose su
  dviem vaizdo plokštėmis naudojama galingoji. MapLibre piešia ne daugiau nei 2×
  raiška, o MSAA įjungiamas tik ekranuose, kurių tankis mažesnis nei 2×.
* CPU: MapLibre plyteles apdoroja daugiau gijų (branduoliai − 2, iki 8),
  kompiuteryje lygiagrečiai siunčiama iki 32 paveikslėlių plytelių. Gatvių lygio
  skriptai iš anksto parsiunčiami fone, o prie plytelių serverių jungiamasi iš
  anksto (`preconnect`).
* Artinant gaublys niekada nelaukia žemėlapio: kol MapLibre dar kraunasi,
  kosminis vaizdas artėja toliau (iki +1 zoom). Kamerą žemėlapis perima tame
  pačiame judesyje, kai turi visas vaizdo plyteles (arba po 0,7 s), todėl
  pusiau užsikrovęs vaizdas nesimato.
* Šuolio metu (kol gaublys skrenda orbita) jau siunčiamos tikslo plytelės:
  palydovo z5–14, reljefo z9–12, gatvių z12–14. Overture pastatų plytelės
  aplink tikslą (z14 ir z13, 3×3) skaitomos į atmintį (`web/js/aurora_tiles.js`),
  o paslėptas žemėlapis jau stovi galutiniame vaizde: reljefas, pastatai ir
  šešėliai paruošti prieš atvykstant.
* Judant žemėlapiui (`AuroraTiles.watch`) pagal paskutinį judesį numatomas
  vaizdas po ~0,8 s, ir jo plytelės (nuotrauka, reljefas, gatvės, pastatai)
  siunčiamos iš anksto žemu prioritetu. Sustojus atsisiunčiamas žiedas aplink
  vaizdą ir lygis žemiau, todėl patraukus ar atitolinus tuščių plytelių nėra.
* Po ryškia nuotrauka visada guli ta pati nuotrauka žema raiška (Esri z9), tad
  kol ryški plytelė kraunasi, matosi neryškus tas pats vaizdas, ne kitos
  spalvos lopai.
* Didelio tankio ekranuose nuotraukos plytelės imamos lygiu aukštesnės
  (128 px vietoje 256), todėl vaizdas nebe pikseliuotas. Debesys išnyksta
  anksčiau, nei jų pikseliai išryškėtų, o nauji sluoksniai įsilieja sklandžiai.
* Flutter kompiliuojamas į WebAssembly (Skwasm piešėjas): išmatavus pirmas
  kadras rodomas ~1 s greičiau (1,5 s vietoj 2,5 s), atminties naudojama
  mažiau. Naršyklės be WasmGC automatiškai gauna JavaScript versiją su
  CanvasKit. Impeller naršyklėje nenaudojamas (jis tik iOS ir Android).
* WebP pasirinktas vietoje AVIF: išmatavus failai buvo panašaus dydžio, o WebP
  Flutter dekoduoja visose naršyklėse ir greičiau.
* MapLibre (~1 MB) ir PMTiles skriptai įkeliami tik artinant link gatvių lygio.
  Debesų plytelės gatvių lygiui (`web/tiles/clouds`, 512 px WebP su alfa,
  4,7 MB, z0–3) iškerpamos iš tų pačių debesų (`tool/cloud_tiles.py`).

## Kaip išmėginti

```bash
flutter pub get
flutter run -d chrome          # web
flutter build web --wasm --release --no-web-resources-cdn   # → build/web (bet koks statinis serveris)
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
| Gatvės, parkai, vanduo (gatvių lygis) | OpenFreeMap (OpenStreetMap) | ODbL |
| Palydovas (gatvių lygis) | Esri World Imagery | nemokama, reikia nurodyti šaltinį |
| Variklis | MapLibre GL JS 5.24.1, PMTiles 4.5.0 (`web/vendor/`) | BSD-3 |
| Trianguliacija (šešėliams) | earcut 3.2.4 (`web/vendor/earcut/`) | ISC |
| Šalių sienos, pavadinimų vietos | Natural Earth 1:50m | viešoji nuosavybė |
| Šalių pavadinimai lietuviškai | Unicode CLDR | Unicode License |
| Šriftas (gatvių lygio pavadinimai) | OpenFreeMap Noto Sans | SIL OFL 1.1 |

Tekstūras iš šių šaltinių atkuria `tool/earth_textures.py` (numpy, Pillow, scipy),
debesų plyteles – `tool/cloud_tiles.py`, sienas ir pavadinimus –
`tool/borders.py`.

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
    │   └── earth_textures.dart     WebP pakopos 2K → 4K → 8K
    ├── closeup/                    gatvių lygis (web): MapLibre, Overture pastatai, perėjimai
    ├── lighting/                   saulės fazės, prieblandos juostos
    └── widgets/                    HUD, LIVE, 00–24 slankiklis su haptika, greiti šuoliai
shaders/earth.frag                  fizikinis Žemės ir atmosferos šeideris
tool/earth_textures.py              tekstūrų atlasų generatorius
tool/cloud_tiles.py                 debesų plytelės gatvių lygiui
```

## Toliau

* Gatvių lygis Android ir iOS (dabar telefono programėlėje matomas tik kosminis
  gaublys).
* Antras etapas: nuotraukų smeigtukai, slaptos vietos, grupės ir pokalbiai
  (`GlobeScreen` jau turi `mapOverlays`, `sideRail` ir `bottomDock`).
