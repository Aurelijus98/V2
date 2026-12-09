# Aurora Globe — Flutter (Impeller) + MapLibre Native

Fotorealistinis 3D gaublys ir 3D miestų žemėlapis **Android APK, iOS ir Web** iš vienos Flutter kodo bazės, be jokio WebView ir be mokamų raktų.

## Architektūra (0 lago mandatas)

* **Stilizuotas vektorinis gaublys nuo kosmoso iki gatvės (pasirenkamas vienu paspaudimu), apšviestas saulės:** be jokios palydovinės nuotraukos – paleidus neatsisiunčiama nė viena palydovo plytelė (taip pat ir debesų tekstūros). Kiekviena žemės klasė turi savo spalvą visą parą – saulė ją tik apšviečia (kaip gerame gatvių žemėlapyje): dieną šviesus atlasas (sausuma `#e8e3d7`, miškai `#9ac486`, pievos `#b7d996`, parkai `#9fd283`, laukai `#e3e2bc`, smėlis `#f0deac`, uolos `#d3ccc2`, ledynai `#f3f7fb`, jūra `#7db5e3`, ežerai ir upės `#8dc1ea`, gyvenamieji kvartalai, prekyba, pramonė, mokyklos ir ligoninės – atskiri atspalviai), naktį tos pačios spalvos tamsios ir mėnesienos melsvos (`AuroraMapStyle.nightDepth`), bet žolė lieka žalia, vanduo mėlynas. Perėjimas – pagal tikrą saulės aukštį (−0,5°…−11°), auksinę valandą šiek tiek šilčiau; keliai, takai, etiketės, sienos, 3D pastatai ir dangus keičiasi kartu (be stiliaus perkrovimo). Kalnai: `color-relief` pagal aukštį (gelsvos aukštumos, ruda ir pilka uola, sniegas tik ant aukščiausių viršūnių) ir hillshade pagal saulės azimutą (dieną alyvinis šešėlis ir šilta šviesa, naktį rašalinis). z0–7 žemynai, kalnai, didžiosios upės, sienos ir sostinės; z8–13 greitkeliai, parkai, ežerai, miestelių pavadinimai ir takai; nuo z14 kyla 3D pastatai (dieną šviesus akmuo, naktį šiferio mėlyni), hierarchiniai keliai ir žygių takai. Regiono vaizde (z3,4–9,5) – gaublio žemės spalvos (`web/tiles/ground`, z0–5, `tool/ground_tiles.py`: ta pati klasifikacija kaip šeideryje, tik paletės spalvos su lengva natūralia albedo tekstūra, vanduo permatomas), kol OSM žemės danga (nuo z7) perima detales – žemėlapis nebe „plokščias“. Naktis gilėja 25 smulkiais žingsniais (be matomų juostų kraštų) iki −18°; NASA miestų šviesų juodas fonas paverčiamas permatomu (`aurora-lights` protokolas), tad šiltos šviesos švyti virš naktinio žemėlapio, o ne juodais kvadratais; ryškiausios iš kosmoso, artėjant silpnėja ir iki z8 dingsta (iš arti – tik švelnus gatvių švytėjimas). 3D pastatų sienos be vertikalaus gradiento (jo tamsi juosta apačioje atrodė kaip siūlė).
* **Vienas „3D Map ⇄ Satellite“ mygtukas (`lib/features/map/map_imagery.dart`):** stiklinė piliulė dešinėje apačioje, rodanti aktyvų sluoksnį; numatytasis – visada „Satellite“: vientisa Esri / Blue Marble nuotrauka nuo gaublio iki gatvės su 3D reljefu, 3D pastatais (neutralaus betono spalvos virš nuotraukos) ir hibridiniu užrašų sluoksniu (baltas tekstas su tamsiu aureole). Naktinės miestų šviesos išnyksta tarp z3 ir z5 (ir gaublio šeideryje nusileidžiant), tad priartinus nesimato pikseliuotų dėmių. Užrašai: šalys ir sostinės iš toli, miestai / miesteliai / kaimai vidutiniškai, rajonai (suburb / quarter / neighbourhood) ir pagrindinių kelių pavadinimai nuo z11, gatvių pavadinimai nuo z15 (`symbol-placement: line`, `text-keep-upright: true`); pastatai piešiami virš užrašų, tad pavadinimas už pastato pasislepia, o reljefo occlusion slepia už kalnų. Paspaudimas perjungia į stilizuotą „3D Map“; dar paspaudimas grąžina nuotrauką. Perjungimas – tik sluoksnių matomumas (paslėpti sluoksniai plytelių nekrauna), gaublys pereina sklandžiai per ~0,5 s.
* **3D kosminis gaublys (orbita, zoom ≤ 3,4):** grynas GPU fragment šeideris (`shaders/earth.frag`) per **Impeller** (Android Vulkan/OpenGL ES, iOS Metal) ir CanvasKit/WebGL naršyklėje. Numatytas režimas – ta pati vektorinė paletė (klasės – vanduo, miškas, pieva, smėlis, ledas – skaitomos iš tų pačių tekstūrų, kalnai spalvinami pagal aukštį, reljefo šešėliai iš DEM, ryškus atmosferos švytėjimas tik ties kraštu), apšviesta ta pačia saule kaip nuotrauka: dienos pusėje šviesus spalvotas atlasas su atmosferos parausvėjimu ties terminatoriumi, nakties pusėje – tamsios, bet atpažįstamos nakties spalvos ir miestų šviesos, perėjimas lygus, be juostų; palydovo režime – NASA Blue/Black Marble, 8K debesys, fizikinė Rayleigh + Mie + ozono atmosfera, Paukščių Takas, švelnios šalių sienos (`0.15–0.35`) ir didžiųjų raidžių lietuviški šalių pavadinimai piešiami tiesiai ant drobės.
* **3D miestai ir gatvių lygis (zoom > 3,4):** oficialus **`maplibre: ^0.4.1`** paketas:
  * **Android / iOS / Desktop:** grynas **MapLibre Native C++** per FFI tiesiai į Flutter `Texture` (Vulkan / OpenGL ES / Metal), be WebView.
  * **Web:** **MapLibre GL JS v6.21** + PMTiles 4.5 iš to paties Dart kodo, laikomi pačioje svetainėje (`web/vendor`, be CDN). `web/js/aurora_maplibre.js` juos įkelia prieš pirmą žemėlapį ir prideda tai, ko paketas nedaro (žr. *Greitis*). Žemėlapį galima pakreipti iki 75° (telefonuose – 60°).
  * **Šaltiniai (100 % nemokami):** OpenFreeMap vektorinės plytelės (vanduo, miškai, smėlis, ledynai, parkai, keliai, takai, naktinės šviečiančios gatvės, šalių sienos, sostinės ir miestų pavadinimai), Mapterhorn DEM reljefas (`hillshade` nuo z0 + 3D reljefas web'e), Overture Maps 3D pastatai (`pmtiles://`); tik pasirinkus „Satellite“ – Esri World Imagery ir NASA Blue Marble.
* **Suderinta sutemų kreivė:** žemė, vanduo ir 3D pastatai temsta sklandžiai ir sinchroniškai, o fasadai išlaiko subtilų naktinį švytėjimą (netampa juodi, kol žemė dar šviesi). Visi stiliaus atnaujinimai siunčiami atominiu `style.batch(...)`.
* **Jokių `BackdropFilter` (blur) virš žemėlapio:** visi valdikliai naudoja švarius tamsius pusiau permatomus paviršius (`Color(0xD60C0E12)` / `Color(0xEA090B0F)`), kad palaikytų 60–120 FPS.

## Greitis (web)

* **Flutter → WebAssembly (Skwasm):** pirmas kadras ~1 s greičiau (1,5 s vietoj 2,5 s), mažiau atminties. Naršyklės be WasmGC automatiškai gauna JavaScript versiją su CanvasKit. Impeller naršyklėje nenaudojamas.
* **Be „pusė taip, pusė taip“:** po ryškia nuotrauka visada guli ta pati nuotrauka žema raiška (Esri z9, visose platformose), tad kol ryški plytelė kraunasi, matosi neryškus tas pats vaizdas, o ne fonas ar kitos spalvos lopai.
* **Viena nuotraukos spalva visuose artinimuose (web, `web/js/aurora_imagery.js`, tik „Satellite“ režime – vektoriniame jokios nuotraukos plytelės iš anksto nekraunamos):** Esri iki z11 rodo vieną pasaulio mozaiką (TerraColor – gelsvesnė, kito sezono), nuo z12 – vietines nuotraukas (Vivid), todėl pakreipus kamerą matėsi riba: arti žalia, toliau ruda. Dabar z9–11 plytelės perspalvinamos pagal savo regioną: kiekvienam ~150 km langeliui mozaika palyginama su 9 Vivid pavyzdžiais (spalvos vidurkis ir kontrastas kiekvienam kanalui, debesys ir pasislinkę krantai atmetami), o tarp keturių artimiausių langelių pereinama sklandžiai, tad nesimato nei langelių, nei plytelių kraštų. Patikrinta 12 regionų (Tanzanija, Lietuva, Sachara, Amazonė…): spalvų skirtumas ties riba vidutiniškai 22 → 7 lygiai. EOX Sentinel-2 nenaudojamas: jo spalvos dar tamsesnės ir sodresnės už Vivid, riba būtų ryškesnė; Mapterhorn reljefas tikslesnis už AWS Terrarium.
* **Krovimas iš anksto (`web/js/aurora_tiles.js`):** judant pagal paskutinį judesį numatomas vaizdas po ~0,8 s, ir jo plytelės (nuotrauka, reljefas, gatvės, pastatai) siunčiamos žemu prioritetu. Sustojus atsisiunčiamas žiedas aplink vaizdą ir du tikrai žemesni šaltinio lygiai (gatvių lygyje, virš šaltinio maxzoom, ieškoma toliau), todėl patraukus ar atitolinus tuščių plytelių nėra.
* **Skrydis:** vos paspaudus kraunamos tikslo plytelės (nuotrauka z6–14, reljefas, gatvės), Overture pastatai aplink tikslą skaitomi į atmintį, o paslėptas žemėlapis jau stovi galutiniame vaizde: atskridus pastatai neiššoka.
* **Vienas variklis vienu metu:** kol esi kosmose, paslėptas žemėlapis nepiešia nė vieno kadro (`AuroraMapLibre.setPaused`; paketo `paused` naršyklėje neveikia), o gaublys nepiešiamas, kai žemėlapis jį uždengia. Žemėlapis „pabunda“ artėjant, kad spėtų užsikrauti.
* **Ribos pagal įrenginį:** galingas / vidutinis / silpnas (RAM, branduoliai, telefonas ar ne). Telefonuose pikselių tankis ribojamas iki 2× (silpnuose 1,5×) vietoj 3× – tai 2–4 kartus mažiau pikselių; mažesnis šešėlių žemėlapis ir spindulys, mažiau lygiagrečių užklausų. Gaublio 8K tekstūros – tik galinguose.
* **Perėjimas iš kosmoso:** žemėlapis perima kamerą tik turėdamas visas vaizdo plyteles (arba po 0,7 s); tol gaublys artėja toliau.

## Funkcionalumas

* **Laiko juosta (`lib/features/timeline/`):** numatyta – tik maža `LIVE` piliulė apačioje (scena seka tikrą saulę realiu laiku); viršutinės juostos nėra. Paspaudus piliulę išsiskleidžia valdikliai: **`Play / Pause` (Timelapse)** 24 val. paros animacija, saulės aukščio gradiento slankiklis su haptika, datos pasirinkimas ir `LIVE` resinchronizacija (kuri vėl sutraukia juostą iki piliulės).
* **Reljefas be spyglių ir Brave / Firefox naršyklėse:** jos nuo pirštų atspaudų sekimo iškraipo canvas nuskaitymą, o terrarium formate 1 raudonos vienetas = 256 m. DEM filtras tada pikselius skaito per `VideoFrame` (kaip ir pats MapLibre), o rezultatą MapLibre gauna kaip `ImageBitmap` be jokio canvas nuskaitymo.
* **Gatvių lygis (web, `web/js/aurora_terrain.js`, `web/js/aurora_shadows.js`):** reljefas be pastatų „kauburių“ (DEM filtruojamas web workeryje, kad pastatai stovėtų ant žemės, o ne ant savo pačių kopijos), tikri saulės šešėliai ant pastatų, gatvių ir šlaitų (WebGL2 šešėlių žemėlapis, sekantis programos saulę), kamera neįlenda į kalnus ir pastatus (MapLibre v6 `setTransformCameraUpdate`).
* **Gatvių lygis „Satellite“ režime:** Esri World Imagery pilna raiška iki pat gatvių (iki z19), be pilko / balto rūko (ryškumas ~0,9), be 3D pastatų, vektorinis vanduo nepiešiamas (matosi tikros lagūnos ir rifai). Keliai ir takai ploni, su tamsiu kontūru, kad būtų įskaitomi GPS navigacijai (tikri takai – OSM path / bridleway / track – brūkšniniai, gintariniai; šaligatviai, perėjos ir dviračių takeliai nebepiešiami, nes mieste atrodė kaip keistas maršrutas); komercinių POI nėra. Gatvių pavadinimai šviesūs ant tamsaus kontūro.
* **Gyvas vanduo (web, `web/js/aurora_water.js`):** nuo z11,5 (pilnai nuo z12,5) virš OSM vandens poligonų (tik ~9 km aplink, artimiausi pirmi, ne ilgiau 24 ms vienam perskaičiavimui ir ne judant – Nyderlanduose tūkstančiai griovių stabdė puslapį; ežerai ir grioviai guli ant piešiamos žemės, o ne „kabo“ kaip hologramos) piešiamas pusiau permatomas animuotas bangavimas (WebGL2, 96 vėjo bangų normalių žemėlapis + gūsiai), Fresnel dangaus atspindys ir saulės blizgesys iš tikrosios programos saulės padėties. Vektoriniame režime jis seka žemėlapio vandenį: dieną šviesiai mėlynas dangaus atspindys ir baltos putos, naktį tamsiai mėlynas su švelniu blizgesiu, palydovo režime nuotrauka po juo lieka matoma. Pakrantėse – procedūrinės putos (sinusinės juostos + triukšmas), ežeruose silpnesnės. 30 / 24 / 15 fps pagal įrenginį, sustoja paslėptame skirtuke.
* **Gylio linijos (web, `web/js/aurora_bathymetry.js`):** blankios (0,15–0,22) izobatos 20, 40, 60, 80, 100 … 6000 m su minimaliais monospace užrašais (`web/js/aurora_glyphs.js` sugeneruoja SDF šriftą „Aurora Mono“ iš įrenginio monospace šrifto). Duomenys tikri: AWS Terrarium plytelės turi batimetriją (Klaipėda −36…−49 m, Nica iki −1400 m); kontūrai skaičiuojami web workeryje (marching squares), o šaltinį vėliau galima pakeisti GEBCO / EMODnet vektorinėmis plytelėmis.
* **Lygi žemė lygumose:** Copernicus DEM yra paviršiaus modelis (miškai ir kvartalai jame – 20–30 m „plokštės“), todėl gatvių lygyje reljefas suplokštinamas ten, kur 8 km aplink aukščių skirtumas mažas ir žemė žema (Lietuva, Nyderlandai; aukštose plokštumose, pvz. Kalaharyje ~1000 m, ne, nes plokščias reljefas nuleistų žemę iki jūros lygio po kamera): pastatai nebeįsmenga ir nekabo ore, tarp plytelių nėra pakopų. Kalnuose (Alpės, Zarafšano apylinkės) reljefas lieka; perėjimas trunka ~1 s. Pavieniai DEM spygliai (>60 m nuo kaimynų) pakeičiami 3×3 mediana.
* **Mėnulis ir užtemimai:** Mėnulis rodomas už gaublio tikroje kryptyje, su tikra faze, matoma puse (NASA LRO žemėlapis) ir „pelenine šviesa“ tamsiojoje pusėje (`lib/core/moon_calculator.dart`, Meeus ELP-2000/82, ~10″). Kad tilptų prie gaublio, jis piešiamas arčiau nei yra (16 Žemės spindulių vietoj ~60), bet tikro dydžio, ir šešėlius meta iš tikrosios padėties: per Saulės užtemimą Žemėje matosi Mėnulio šešėlis (pusšešėlis ir juoda dėmė, kur užtemimas pilnas; ten užsidega miestų šviesos), per Mėnulio užtemimą Mėnulis patamsėja ir parausta. Šešėlio vieta tikrinta su NASA: 2024-04-08, 2026-08-12, 2027-08-02 – 20–41 km tikslumu. Datą galima pasirinkti laiko juostoje (pvz. 2026-08-12 17:46 UTC – pilnas užtemimas Islandijoje ir Ispanijoje).
* **Mėnulio lentelė (`lib/features/moon/moon_panel.dart`):** paspaudus Mėnulį gaublyje išslysta lentelė anglų kalba (kompiuteryje – iš šono, toliau nuo Mėnulio; telefone – iš apačios): kodėl Mėnulis atrodo arti (~3,8× arčiau, dydis tikras), tikri skersmenys (12 742 km ir 3 474 km), vidutinis atstumas ~384 400 km ir tikslus atstumas pasirinktam laikui bei piešinys tikru masteliu – Žemė, liniuotė 5×…30× Žemės skersmenų ir Mėnulis. Uždaroma ×, `Esc` arba paspaudus kitur.
* **Šešėliai pagal metų laiką:** pastatų ir šlaitų šešėliai visada skaičiuojami iš tikros Saulės padėties pasirinktai datai ir laikui, tad žiemą jie ilgesni, vasarą trumpesni.
* **Stikliniai valdikliai (`lib/core/ui/glass_controls.dart`):** apačioje dešinėje – vienas „3D Map ⇄ Satellite“ mygtukas, apvalus 🌐 mygtukas, vertikali tamsaus stiklo „piliulė“ (+ / plonas skirtukas / −, hover ir paspaudimo būsenos; be fono suliejimo – jis stabdė naršyklę) ir mažas apvalus (i). Paspaudimas – vienas sklandus priartinimo žingsnis; laikant – tolydus 60 fps priartinimas (gaublyje ir gatvių žemėlapyje, per perėjimą irgi), o atleidus jis švelniai sulėtėja. Siauruose ekranuose (< 768 px) „+ / −“ paslėpti – ten artinama pirštais.
* **Sklandi kamera:** ilgesnė ir minkštesnė inercija po tempimo (gaublyje ir žemėlapyje), švelnesnis pelės ratukas, artinant mygtukais, laikant „+“ ar klaviatūra kamera pati šiek tiek pasvyra (iki ~38° nuo z11,5 iki z16,5), tolstant – išsilygina (ratukas ir pirštai pasvirimo nekeičia); skrydis į miestą: gaublio nėrimas neapsistoja, o žemėlapis jį pratęsia „ease-out quint“ nusileidimu, tarp miestų – lankas su minkštu pakilimu ir ilgu nusileidimu.
* **GPS paruošimas (`web/js/aurora_gps.js`, `lib/features/map/gps/`):** naudotojo taškas gatvių žemėlapyje – švytintis taškas, krypties kūgis ir tikslumo apskritimas (metrais), paguldyti ant žemės, slenka tarp fiksų tolygiai; „Follow Mode“ laiko kamerą ant taško (pasirinktinai suka pagal kryptį), rankinis tempimas jį išjungia, `recenter()` grąžina (iš gaublio – nuskrenda). Dart API: `TimelineController.updateUserLocation / followUser / recenter`, `MapScenePort.followingUser`. Tikrų koordinačių dar nėra – laukia geolokacijos.
* **Grįžti į gaublį:** 🌐 mygtukas virš „+ / −“ (arba `Home` klavišas) iš bet kokio priartinimo išlygina kamerą ir per ~1,5 s išskrenda iki viso gaublio.
* **Kamera nemirksi aukštose vietose:** reljefo daugiklis keičiamas kartu su MapLibre vidiniu aukščių indeksu ir kameros žemės aukščiu; anksčiau Johanesburge (1760 m) kamera sekė 15 % aukštesnę žemę nei piešiama (264 m) ir ekranas pajuoduodavo arba mirksėdavo.
* **Visada atgal į gaublį:** atitolinus žemiau ribos žemėlapis grįžta į gaublį bet kokiu būdu (ratukas, pirštai, „−“ mygtukas, klaviatūra, inercija), o ne virsta plokščiu „atlasu“, iš kurio negalima išeiti.
* **Pasvirimas pagal aukštį:** tolstant kamera pati išsilygina (nuo z9,5 iki z4,5 iki 0°), todėl nebėra plokščio pasaulio krašto, balto dangaus ir sukritusių šalių pavadinimų.
* **Laiko zona be šokinėjimo:** nauja zona parodoma tik jai išsilaikius 300 ms, tad praskrendant pro sieną ar perėjimo metu (pvz. Samarkandas → Maskva) laikrodis nemirksi.
* **Visada naujausi skriptai:** `web/js/*.js` kraunami su `?v=<commit>`, tad naršyklė nemaišo senos ir naujos versijos.
* **Miestų pavadinimai:** priartinus prie šalies lengvai užrašomi miestai (OSM `name:lt`, jei yra): pirma didieji, artinant – mažesni, gatvių lygyje nublanksta.
* **Kompaktiškas attribution:** `i` mygtukas dešinėje (niekada nesikerta su laiko juosta).
* **Tikslus liečiamasis priartinimas:** *pinch-to-zoom* ir pelės ratukas priartina tiksliai ties pirštų / žymeklio tašku be jokių atsitiktinių slydimų į ašigalius, o gaublys visada išlieka ekrano centre.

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
    └── timeline/
        ├── timeline_controller.dart
        ├── timeline_state.dart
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

# Web (WebAssembly + MapLibre GL JS v6 ir PMTiles iš web/vendor)
flutter build web --wasm --release --no-web-resources-cdn
```
