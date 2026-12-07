// Pagrindinis puslapis (veromaps.com) – ta pati idėja ir išvaizda kaip web sveikinimo puslapyje (web/src/pages/welcome.ts):
// topografinis „atlasas“, gaublio robotukas, tikrų vietų „atspaudai“, miesto siluetas, telefono peržiūra, kaip tai veikia,
// funkcijos, kvietimas pridėti nuotrauką. EN/LT, šviesi/tamsi tema. Rodomas pirmą kartą (ir per ▦ → About VeroMaps).
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config.dart';
import '../data/store.dart';
import '../models.dart';
import 'photo.dart';

// ---------- ką daryti įėjus ----------
sealed class HomeAction { const HomeAction(); }
class HomeStart extends HomeAction { const HomeStart(); }
class HomeFeed extends HomeAction { const HomeFeed(); }
class HomeAdd extends HomeAction { const HomeAdd(); }
class HomeFly extends HomeAction { final Spot spot; const HomeFly(this.spot); }

/// Ar paleidžiant rodyti pagrindinį puslapį: pirmas kartas (be giliosios nuorodos) arba ?welcome.
bool homeFirst() {
  final q = Uri.base.queryParameters;
  if (q.containsKey('welcome')) return true;
  return prefs.getString('vm:welcomed') == null && !q.containsKey('spot') && !q.containsKey('view');
}
Future<void> markWelcomed() => prefs.setString('vm:welcomed', '1');

// ---------- tekstai (tie patys kaip web: web/src/pages/copy.ts) ----------
class _Copy {
  final String how, features, enter, toLight, toDark, pill, title, subtitle, note, start, feed, add, previewLabel, howTitle,
      showTitle, showSub, creTitle, creText, finalTitle, privacy, rights, language;
  final List<(String, String)> scenes, small;
  final List<String> steps;
  final (String, String) map, light, stories, secret;
  const _Copy({required this.how, required this.features, required this.enter, required this.toLight, required this.toDark,
      required this.pill, required this.title, required this.subtitle, required this.note, required this.start, required this.feed,
      required this.add, required this.previewLabel, required this.howTitle, required this.showTitle, required this.showSub,
      required this.creTitle, required this.creText, required this.finalTitle, required this.privacy, required this.rights,
      required this.language, required this.scenes, required this.small, required this.steps, required this.map, required this.light,
      required this.stories, required this.secret});
}

const _en = _Copy(
  how: 'How it works', features: 'Features', enter: 'Enter map', toLight: 'Switch to light mode', toDark: 'Switch to dark mode',
  pill: 'Live 3D globe · real day & night',
  title: 'Every place holds a story you never knew.',
  subtitle: 'Discover forgotten, hidden and little-known places on a living 3D globe. Read their stories, watch the light change with the real sun, and add your own.',
  note: 'Free. No sign-up – pick a nickname and go.',
  start: 'Start exploring', feed: 'Browse the feed', add: 'Add a photo',
  previewLabel: 'A short look at VeroMaps',
  scenes: [
    ('Scroll the stories', 'A feed of places, each with its photo, category and story.'),
    ('Find it on the map', 'Every place sits on one living globe, with the ones around it.'),
    ('Watch the light change', 'The sun, shadows and night lights follow the real time of day – always live.'),
  ],
  howTitle: 'How it works',
  steps: [
    'Open the globe – it shows the real time of day anywhere on Earth.',
    'Tap a photo to read its story and history.',
    'Add your own places, vote and comment.',
  ],
  showTitle: 'Everything an explorer needs',
  showSub: 'A living globe, real light, stories and a community – in one app that fits in your pocket.',
  map: ('One living globe', 'Satellite, vector streets and 3D terrain on one globe, powered by Protomaps. Zoom from space down to a single building.'),
  light: ('Real sun, real shadows', 'Buildings and landmarks light up with the actual sun and moon – golden hour, night lights and shadows follow the real time of day.'),
  stories: ('Stories behind places', 'Every photo carries its story and history – forgotten places, urban legends, hidden corners.'),
  secret: ('Secret spots', 'Mark a place as secret and the public sees only an approximate location (~300 m). The exact spot stays yours.'),
  small: [
    ('Feed & votes', 'Hot, new, top and near – browse places and upvote the best.'),
    ('Comments', 'Ask questions, share tips, report anything that doesn’t belong.'),
    ('Install it', 'Add to your home screen – the app shell works offline.'),
  ],
  creTitle: 'Have a photo? Put it on the globe.', creText: 'Add a place with its story in seconds. Your nickname is all we need.',
  finalTitle: 'Your city has stories. Start reading them.',
  privacy: 'Privacy Policy', rights: 'All rights reserved.', language: 'Language',
);

const _lt = _Copy(
  how: 'Kaip tai veikia', features: 'Funkcijos', enter: 'Į žemėlapį', toLight: 'Įjungti šviesų režimą', toDark: 'Įjungti tamsų režimą',
  pill: 'Gyvas 3D gaublys · tikra diena ir naktis',
  title: 'Kiekviena vieta slepia istoriją, kurios nežinojai.',
  subtitle: 'Atrask pamirštas, paslėptas ir mažai žinomas vietas gyvame 3D gaublyje. Skaityk jų istorijas, stebėk tikrą Saulės šviesą ir pridėk savas.',
  note: 'Nemokamai. Be registracijos – pasirink slapyvardį ir pirmyn.',
  start: 'Pradėti tyrinėti', feed: 'Naršyti srautą', add: 'Pridėti nuotrauką',
  previewLabel: 'Trumpai apie VeroMaps',
  scenes: [
    ('Naršyk istorijas', 'Vietų srautas: kiekviena su nuotrauka, kategorija ir istorija.'),
    ('Rask žemėlapyje', 'Visos vietos viename gyvame gaublyje, kartu su aplinkinėmis.'),
    ('Stebėk šviesą', 'Saulė, šešėliai ir nakties žiburiai seka tikrą paros laiką – visada gyvai.'),
  ],
  howTitle: 'Kaip tai veikia',
  steps: [
    'Atverk gaublį – jis rodo tikrą paros laiką bet kurioje Žemės vietoje.',
    'Paliesk nuotrauką – perskaityk jos istoriją.',
    'Pridėk savo vietas, balsuok ir komentuok.',
  ],
  showTitle: 'Viskas, ko reikia tyrinėtojui',
  showSub: 'Gyvas gaublys, tikra šviesa, istorijos ir bendruomenė – vienoje programėlėje, kuri telpa kišenėje.',
  map: ('Vienas gyvas gaublys', 'Palydovas, vektorinės gatvės ir 3D reljefas viename gaublyje, paremtame Protomaps. Priartink nuo kosmoso iki vieno pastato.'),
  light: ('Tikra Saulė, tikri šešėliai', 'Pastatai ir paminklai apšviečiami tikros Saulės ir Mėnulio – auksinė valanda, nakties žiburiai ir šešėliai seka tikrą paros laiką.'),
  stories: ('Istorijos už vietų', 'Kiekviena nuotrauka turi savo istoriją – pamirštos vietos, miesto legendos, paslėpti kampeliai.'),
  secret: ('Slaptos vietos', 'Pažymėk vietą kaip slaptą – viešai matoma tik apytikslė vieta (~300 m). Tiksli vieta lieka tik tau.'),
  small: [
    ('Srautas ir balsai', 'Karšta, nauja, geriausia ir netoliese – naršyk vietas ir balsuok už geriausias.'),
    ('Komentarai', 'Klausk, dalinkis patarimais, pranešk apie tai, kas čia netinka.'),
    ('Įsidiek', 'Pridėk į pradžios ekraną – programėlės apvalkalas veikia ir be ryšio.'),
  ],
  creTitle: 'Turi nuotrauką? Uždėk ją ant gaublio.', creText: 'Pridėk vietą su jos istorija per kelias sekundes. Reikia tik slapyvardžio.',
  finalTitle: 'Tavo miestas turi istorijų. Pradėk jas skaityti.',
  privacy: 'Privatumo politika', rights: 'Visos teisės saugomos.', language: 'Kalba',
);

// Telefone (APK/iOS) „įsidiek į pradžios ekraną“ netinka – ta pati programėlė visur
const _everywhere = {'en': ('Everywhere', 'The same app in the browser, on Android and on iPhone.'), 'lt': ('Visur', 'Ta pati programėlė naršyklėje, Android ir iPhone.')};

// ---------- spalvos (web: pages.css --wl-*) ----------
class _P {
  final bool dark;
  final Color bg, card, border, fg, muted, primBg, primFg, secBg, secFg, accent, accentSoft, printInk, grid, ruler, titleEnd, glow,
      land, road, water, park, phone, printBg, printBorder, topoInk;
  final String cssInk, cssWater, cssTree, cssBg;
  const _P({required this.dark, required this.bg, required this.card, required this.border, required this.fg, required this.muted,
      required this.primBg, required this.primFg, required this.secBg, required this.secFg, required this.accent, required this.accentSoft,
      required this.printInk, required this.grid, required this.ruler, required this.titleEnd, required this.glow, required this.land,
      required this.road, required this.water, required this.park, required this.phone, required this.printBg, required this.printBorder,
      required this.topoInk, required this.cssInk, required this.cssWater, required this.cssTree, required this.cssBg});

  static const darkP = _P(dark: true, bg: Color(0xFF0B0B0C), card: Color(0xFF161618), border: Color(0x17FFFFFF), fg: Color(0xFFFFFFFF),
      muted: Color(0xFF9D9DA3), primBg: Color(0xFFFFFFFF), primFg: Color(0xFF000000), secBg: Color(0xFF232326), secFg: Color(0xFFFFFFFF),
      accent: Color(0xFF45A874), accentSoft: Color(0x2445A874), printInk: Color(0xFF8D8D94), grid: Color(0x08FFFFFF), ruler: Color(0x29FFFFFF),
      titleEnd: Color(0xFF7FE0A8), glow: Color(0x2945A874), land: Color(0xFF141416), road: Color(0xFF2B2B30), water: Color(0xFF0F1A1D),
      park: Color(0xFF132019), phone: Color(0xFF2A2A2D), printBg: Color(0xD1161618), printBorder: Color(0x1AFFFFFF), topoInk: Color(0x337FE0A8),
      cssInk: 'rgba(127,224,168,0.2)', cssWater: 'rgba(110,190,215,0.3)', cssTree: 'rgba(110,200,140,0.24)', cssBg: '#0b0b0c');
  static const lightP = _P(dark: false, bg: Color(0xFFEEF3EC), card: Color(0xFFF2F5EF), border: Color(0x1A1B462D), fg: Color(0xFF111111),
      muted: Color(0xFF5F665E), primBg: Color(0xFF111111), primFg: Color(0xFFFFFFFF), secBg: Color(0xFFD9E3D4), secFg: Color(0xFF111111),
      accent: Color(0xFF1B6B44), accentSoft: Color(0x1A1B6B44), printInk: Color(0xFF8B897F), grid: Color(0x0D1B6B44), ruler: Color(0x471B6B44),
      titleEnd: Color(0xFF1B6B44), glow: Color(0x141B6B44), land: Color(0xFFECEBE4), road: Color(0xFFFFFFFF), water: Color(0xFFD5E1E2),
      park: Color(0xFFDBE5D3), phone: Color(0xFF111111), printBg: Color(0xFFF3F5EE), printBorder: Color(0xFFDDE3D6), topoInk: Color(0x571F5C3E),
      cssInk: 'rgba(31,92,62,0.34)', cssWater: 'rgba(40,120,145,0.45)', cssTree: 'rgba(40,120,70,0.42)', cssBg: '#eef3ec');
}

const _mono = 'monospace';
const _brandGreen = Color(0xFF1F8A57);

// ---------- SVG piešiniai iš web versijos ----------
const _botSvg = '''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 124 130">
<ellipse cx="60" cy="123" rx="26" ry="5" fill="#000000" fill-opacity="0.16"/>
<line x1="60" y1="20" x2="60" y2="32" stroke="#1f8a57" stroke-width="3"/>
<circle cx="60" cy="15" r="5" fill="#ffcf5a"/>
<path d="M94 62 q16 -6 18 -22" stroke="#1f8a57" stroke-width="7" fill="none" stroke-linecap="round"/><circle cx="112" cy="38" r="6" fill="#ffcf5a"/>
<circle cx="60" cy="66" r="36" fill="#1f8a57"/>
<path d="M60 30 a36 36 0 0 1 0 72 a26 36 0 0 0 0 -72" fill="#23985f"/>
<ellipse cx="60" cy="66" rx="15" ry="36" fill="none" stroke="#ffffff" stroke-opacity="0.35" stroke-width="2"/>
<path d="M25 66 h70" stroke="#ffffff" stroke-opacity="0.35" stroke-width="2"/>
<circle cx="48" cy="60" r="7.5" fill="#ffffff"/><circle cx="72" cy="60" r="7.5" fill="#ffffff"/>
<circle cx="49.5" cy="61" r="3.4" fill="#0d2417"/><circle cx="73.5" cy="61" r="3.4" fill="#0d2417"/>
<path d="M50 77 q10 8 20 0" stroke="#ffffff" stroke-width="2.5" fill="none" stroke-linecap="round"/>
</svg>''';
const _compassSvg = '''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 120 120" fill="none" stroke="currentColor"><path d="M60 8 L67 60 L60 112 L53 60 Z" stroke-width="1.1"/><path d="M8 60 L60 53 L112 60 L60 67 Z" stroke-width=".9"/><path d="M27 27 L62 58 L93 93 L58 62 Z M93 27 L62 62 L27 93 L58 58 Z" stroke-width=".7" stroke-opacity=".6"/><path d="M60 8 L67 60 L53 60 Z" fill="currentColor" stroke="none" fill-opacity=".55"/></svg>''';
const _goSvg = '''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="10"/><path d="m16.2 7.8-2.1 6.3-6.3 2.1 2.1-6.3z"/></svg>''';
const _arrowSvg = '''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M3 8h9M8.5 4.5 12 8l-3.5 3.5"/></svg>''';
const _chevronSvg = '''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="m6 9 6 6 6-6"/></svg>''';
const _sunSvg = '''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><circle cx="12" cy="12" r="4"/><path d="M12 2v2m0 16v2M4.9 4.9l1.4 1.4m11.4 11.4 1.4 1.4M2 12h2m16 0h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/></svg>''';
const _moonSvg = '''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8Z"/></svg>''';
const _smallIcons = [
  '''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M8.5 14.5A2.5 2.5 0 0 0 11 12c0-1.38-.5-2-1-3-1.072-2.143-.224-4.054 2-6 .5 2.5 2 4.9 4 6.5 2 1.6 3 3.5 3 5.5a7 7 0 1 1-14 0c0-1.153.433-2.294 1-3a2.5 2.5 0 0 0 2.5 2.5z"/></svg>''',
  '''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M7.9 20A9 9 0 1 0 4 16.1L2 22Z"/></svg>''',
  '''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4M7 10l5 5 5-5M12 15V3"/></svg>''',
];

Widget _svg(String s, double size, Color color) =>
    SvgPicture.string(s, width: size, height: size, theme: SvgTheme(currentColor: color));

// Topografiniai kontūrai (assets/topo/*.svg, sugeneruoti iš web): spalvos įrašomos pagal temą
final _topoCache = <String, Future<String>>{};
Future<String> _topoRaw(String kind) => _topoCache[kind] ??= rootBundle.loadString('assets/topo/$kind.svg');

class _Topo extends StatelessWidget {
  final String kind;
  final _P p;
  final double size;
  const _Topo(this.kind, this.p, this.size);
  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (r) => RadialGradient(colors: const [Colors.black, Colors.black, Colors.transparent], stops: const [0, .58, 1]).createShader(r),
          child: FutureBuilder<String>(
            future: _topoRaw(kind),
            builder: (c, s) => s.hasData
                ? SvgPicture.string(s.data!.replaceAll('var(--wl-topo-ink)', p.cssInk).replaceAll('var(--wl-topo-water)', p.cssWater)
                    .replaceAll('var(--wl-topo-tree)', p.cssTree).replaceAll('var(--wl-bg)', p.cssBg), width: size, height: size)
                : SizedBox(width: size, height: size),
          ),
        ),
      );
}

// ================= Puslapis =================
class HomePage extends StatefulWidget {
  final Store store;
  final void Function(HomeAction a) onEnter;
  const HomePage({super.key, required this.store, required this.onEnter});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with SingleTickerProviderStateMixin {
  late final AnimationController _clock = AnimationController(vsync: this, duration: const Duration(seconds: 12))..repeat();
  final _scroll = ScrollController();
  final _howKey = GlobalKey(), _featuresKey = GlobalKey(), _previewKey = GlobalKey();
  late String _lang = prefs.getString('vm:lang') ?? (ui.PlatformDispatcher.instance.locale.languageCode == 'lt' ? 'lt' : 'en');
  String? _theme = prefs.getString('vm:home-theme');
  bool _scrolled = false;
  Map<String, Spot> _byTitle = {};
  List<Spot> _spots = [];

  _Copy get t => _lang == 'lt' ? _lt : _en;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() { final s = _scroll.offset > 8; if (s != _scrolled) setState(() => _scrolled = s); });
    widget.store.feed(sort: Sort.top, limit: 30).then((pg) {
      if (mounted) setState(() { _spots = pg.items; _byTitle = {for (final s in pg.items) s.title: s}; });
    }).catchError((_) {});
  }

  @override
  void dispose() { _clock.dispose(); _scroll.dispose(); super.dispose(); }

  void _enter(HomeAction a) { markWelcomed(); widget.onEnter(a); }
  void _to(GlobalKey k) { final c = k.currentContext; if (c != null) Scrollable.ensureVisible(c, duration: const Duration(milliseconds: 600), curve: Curves.easeOutCubic); }

  /// Pagal pavadinimą (kaip web: Eiffel Tower, Petra…), kitaip – geriausios vietos iš eilės
  List<Spot> _prints(List<String> names, int skip) {
    final out = [for (final n in names) if (_byTitle[n] != null) _byTitle[n]!];
    for (final s in _spots.skip(skip)) { if (out.length >= names.length) break; if (!out.contains(s)) out.add(s); }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final dark = (_theme ?? (MediaQuery.platformBrightnessOf(context) == Brightness.dark ? 'dark' : 'light')) == 'dark';
    final p = dark ? _P.darkP : _P.lightP;
    final size = MediaQuery.sizeOf(context);
    final w = size.width, pad = MediaQuery.paddingOf(context);
    final still = MediaQuery.disableAnimationsOf(context);
    final headH = (w >= 640 ? 64.0 : 56.0) + pad.top;
    final small = [...t.small];
    if (!kIsWeb) small[2] = _everywhere[_lang]!;
    final heroPrints = _prints(const ['Eiffel Tower', 'Petra', 'Mount Fuji'], 0);
    final finalPrints = _prints(const ['Grand Canyon', 'Sydney Opera House'], 3);

    Widget section({Key? key, required Widget child, double maxW = 1152}) => Center(
          key: key,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxW),
            child: Padding(padding: EdgeInsets.fromLTRB(w >= 640 ? 32 : 20, w >= 640 ? 128 : 96, w >= 640 ? 32 : 20, 0), child: child),
          ),
        );
    TextStyle h2 = TextStyle(fontSize: w >= 640 ? 36 : 30, fontWeight: FontWeight.w600, letterSpacing: -1, color: p.fg, height: 1.15);

    final body = CustomPaint(
      painter: _BackdropPainter(p),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(height: headH),
        // ---------- hero ----------
        Stack(clipBehavior: Clip.none, children: [
          Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: _GlowPainter(p.glow)))),
          if (w >= 1100) ...[
            Positioned(right: -70, top: 24, child: _Topo('town', p, 440)),
            Positioned(left: -80, top: 496, child: _Topo('river', p, 440)),
          ],
          if (w >= 640) ...[
            Positioned(left: 24, top: 16, child: _coord('54°41′N · 25°17′E', p)),
            Positioned(right: 24, bottom: 64, child: _coord('SHEET 12 · 1:25 000', p)),
          ],
          Column(children: [
            Center(child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 896),
              child: Padding(
                padding: EdgeInsets.fromLTRB(w >= 640 ? 32 : 20, w >= 640 ? 80 : 48, w >= 640 ? 32 : 20, 0),
                child: Column(children: [
                  _Float(clock: _clock, still: still, child: SvgPicture.string(_botSvg, width: w >= 1024 ? 128 : 96)),
                  SizedBox(height: w >= 640 ? 32 : 24),
                  _pill(p, still),
                  SizedBox(height: w >= 640 ? 32 : 24),
                  _gradientTitle(t.title, p, w >= 1024 ? 72 : 40, w >= 1024 ? 1.02 : 1.06),
                  SizedBox(height: w >= 640 ? 32 : 24),
                  ConstrainedBox(constraints: const BoxConstraints(maxWidth: 672),
                      child: Text(t.subtitle, textAlign: TextAlign.center, style: TextStyle(fontSize: w >= 640 ? 18 : 16, height: 1.6, color: p.muted))),
                  SizedBox(height: w >= 640 ? 40 : 32),
                  _cta(p, w),
                  SizedBox(height: w >= 640 ? 32 : 24),
                  Text(t.note, textAlign: TextAlign.center, style: TextStyle(fontSize: 14, color: p.muted)),
                  const SizedBox(height: 16),
                  _Cue(clock: _clock, still: still, color: p.muted, onTap: () => _to(_previewKey)),
                ]),
              ),
            )),
            Transform.translate(offset: const Offset(0, -40), child: _City(p: p, height: w <= 640 ? size.height * .34 : math.min(size.height * .56, 520))),
          ]),
          if (w >= 1200 && heroPrints.isNotEmpty) ...[
            Positioned(left: math.max(32, w / 2 - 736), top: 120, child: _Print(heroPrints[0], p, _printW(w), -5, () => _enter(HomeFly(heroPrints[0])))),
            if (heroPrints.length > 1)
              Positioned(right: math.max(32, w / 2 - 736), top: 80, child: _Print(heroPrints[1], p, _printW(w), 4, () => _enter(HomeFly(heroPrints[1])))),
            if (heroPrints.length > 2)
              Positioned(right: math.max(48, w / 2 - 688), top: 384,
                  child: _Print(heroPrints[2], p, ((w - 928) / 2 - 72).clamp(160, 210).toDouble(), -3, () => _enter(HomeFly(heroPrints[2])))),
          ],
        ]),
        // ---------- trumpa peržiūra ----------
        Transform.translate(
          offset: const Offset(0, -40),
          child: section(key: _previewKey, child: Padding(
            padding: EdgeInsets.only(top: w >= 640 ? 0 : 0),
            child: _Card(p: p, padding: EdgeInsets.all(w >= 900 ? 48 : 28), child: _Preview(p: p, t: t, clock: _clock, still: still, wide: w >= 900, phoneW: w >= 640 ? 266 : 228,
                photo: _byTitle['Eiffel Tower'] ?? (_spots.isEmpty ? null : _spots.first))),
          )),
        ),
        // ---------- kaip tai veikia ----------
        Stack(clipBehavior: Clip.none, children: [
          Positioned(right: w > 900 ? -224 : -144, top: 48, child: Opacity(opacity: w > 900 ? 1 : .55, child: _Topo('fields', p, math.min(420, w * .4)))),
          section(key: _howKey, child: Column(children: [
            Text(t.howTitle, textAlign: TextAlign.center, style: h2),
            const SizedBox(height: 32),
            _How(p: p, steps: t.steps, row: w >= 768),
          ])),
        ]),
        // ---------- funkcijos ----------
        Stack(clipBehavior: Clip.none, children: [
          Positioned(left: w > 900 ? -224 : -144, top: 48, child: Opacity(opacity: w > 900 ? 1 : .55, child: _Topo('forest', p, math.min(420, w * .4)))),
          if (w >= 768) Positioned(right: 24, top: 88, child: Opacity(opacity: .55, child: _svg(_compassSvg, 120, p.printInk))),
          section(key: _featuresKey, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(t.showTitle, textAlign: TextAlign.center, style: h2),
            const SizedBox(height: 16),
            Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 576),
                child: Text(t.showSub, textAlign: TextAlign.center, style: TextStyle(fontSize: 16, height: 1.6, color: p.muted)))),
            const SizedBox(height: 32),
            _Panels(p: p, t: t, w: w, petra: _byTitle['Petra'] ?? (_spots.length > 1 ? _spots[1] : null)),
            SizedBox(height: w >= 640 ? 16 : 12),
            _SmallCards(p: p, items: small, row: w >= 640),
          ])),
        ]),
        // ---------- kvietimas kūrėjams ----------
        section(child: _Card(
          p: p, radius: 24,
          padding: EdgeInsets.symmetric(horizontal: w >= 640 ? 40 : 24, vertical: w >= 640 ? 40 : 32),
          child: Flex(
            direction: w >= 640 ? Axis.horizontal : Axis.vertical,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(fit: w >= 640 ? FlexFit.tight : FlexFit.loose, child: Column(
                crossAxisAlignment: w >= 640 ? CrossAxisAlignment.start : CrossAxisAlignment.center,
                children: [
                  Text(t.creTitle, textAlign: w >= 640 ? TextAlign.start : TextAlign.center,
                      style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600, letterSpacing: -.4, color: p.fg)),
                  const SizedBox(height: 6),
                  Text(t.creText, textAlign: w >= 640 ? TextAlign.start : TextAlign.center, style: TextStyle(fontSize: 15, height: 1.6, color: p.muted)),
                ],
              )),
              SizedBox(width: 24, height: w >= 640 ? 0 : 16),
              _Btn(t.add, p.primBg, p.primFg, onTap: () => _enter(const HomeAdd())),
            ],
          ),
        )),
        // ---------- pabaiga ----------
        Stack(clipBehavior: Clip.none, children: [
          if (w >= 1200 && finalPrints.isNotEmpty) ...[
            Positioned(right: w / 2 + 400, top: 112, child: _Print(finalPrints[0], p, _printW(w), -4, () => _enter(HomeFly(finalPrints[0])))),
            if (finalPrints.length > 1)
              Positioned(left: w / 2 + 400, top: 160, child: _Print(finalPrints[1], p, _printW(w), 5, () => _enter(HomeFly(finalPrints[1])))),
          ],
          Center(child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 768),
            child: Padding(
              padding: EdgeInsets.fromLTRB(20, w >= 640 ? 160 : 112, 20, 0),
              child: Column(children: [
                Flex(direction: w >= 640 ? Axis.horizontal : Axis.vertical, mainAxisSize: MainAxisSize.min, children: [
                  _Float(clock: _clock, still: still, child: SvgPicture.string(_botSvg, width: 88)),
                  const SizedBox(width: 24, height: 24),
                  Flexible(child: Text(t.finalTitle, textAlign: TextAlign.center,
                      style: TextStyle(fontSize: w >= 640 ? 48 : 34, fontWeight: FontWeight.w600, height: 1.08, letterSpacing: -1.4, color: p.fg))),
                ]),
                const SizedBox(height: 32),
                _cta(p, w),
              ]),
            ),
          )),
        ]),
        // ---------- mastelis + poraštė ----------
        if (w >= 768) section(child: Padding(padding: const EdgeInsets.only(top: 0), child: _Scale(p.printInk))),
        Center(child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1152),
          child: Container(
            margin: EdgeInsets.only(top: w >= 640 ? 96 : 96),
            padding: EdgeInsets.fromLTRB(w >= 640 ? 32 : 20, 32, w >= 640 ? 32 : 20, 32 + pad.bottom),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: p.border))),
            child: Flex(
              direction: w >= 640 ? Axis.horizontal : Axis.vertical,
              crossAxisAlignment: w >= 640 ? CrossAxisAlignment.center : CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              verticalDirection: w >= 640 ? VerticalDirection.down : VerticalDirection.up,
              children: [
                Text('© VeroMaps. ${t.rights}', style: TextStyle(fontSize: 13, height: 1.6, color: p.muted)),
                SizedBox(height: w >= 640 ? 0 : 16),
                Wrap(spacing: 20, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  _Link(t.privacy, p, () => launchUrl(mapBase.resolve('privacy.html'), mode: LaunchMode.externalApplication)),
                  _Link(_lang.toUpperCase(), p, _toggleLang, tooltip: t.language),
                ]),
              ],
            ),
          ),
        )),
      ]),
    );

    return Scaffold(
      backgroundColor: p.bg,
      body: Stack(children: [
        Positioned.fill(child: SingleChildScrollView(controller: _scroll, child: body)),
        Positioned(left: 0, right: 0, top: 0, child: _header(p, w, pad.top, dark)),
      ]),
    );
  }

  void _toggleLang() { setState(() => _lang = _lang == 'en' ? 'lt' : 'en'); prefs.setString('vm:lang', _lang); }
  void _toggleTheme(bool dark) { setState(() => _theme = dark ? 'light' : 'dark'); prefs.setString('vm:home-theme', _theme!); }

  double _printW(double w) => ((w - 928) / 2 - 48).clamp(180, 250).toDouble();

  Widget _coord(String s, _P p) => Opacity(opacity: .7,
      child: Text(s, style: TextStyle(fontFamily: _mono, fontSize: 10, fontWeight: FontWeight.w600, letterSpacing: 1.6, color: p.printInk)));

  Widget _header(_P p, double w, double top, bool dark) {
    final h = w >= 640 ? 64.0 : 56.0;
    return ClipRect(
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          height: h + top,
          padding: EdgeInsets.fromLTRB(w >= 640 ? 32 : 12, top, w >= 640 ? 32 : 12, 0),
          decoration: BoxDecoration(
            color: p.bg.withValues(alpha: .88),
            boxShadow: _scrolled ? [BoxShadow(color: p.border, offset: const Offset(0, 1)), const BoxShadow(color: Color(0x30000000), blurRadius: 30, offset: Offset(0, 10), spreadRadius: -18)] : null,
          ),
          child: Row(children: [
            InkWell(
              onTap: () => _scroll.animateTo(0, duration: const Duration(milliseconds: 600), curve: Curves.easeOutCubic),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                ClipRRect(borderRadius: BorderRadius.circular(8), child: SvgPicture.asset('assets/logo.svg', width: 30, height: 30)),
                const SizedBox(width: 8),
                Text('VeroMaps', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, letterSpacing: -.15, color: p.fg)),
              ]),
            ),
            const Spacer(),
            if (w >= 900) ...[
              _boxed(p, Row(children: [_navLink(t.how, p, () => _to(_howKey)), _navLink(t.features, p, () => _to(_featuresKey))])),
              const Spacer(),
            ],
            _boxed(p, Row(children: [
              _tool(Text(_lang.toUpperCase(), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: .6, color: p.fg)), t.language, _toggleLang),
              Container(width: 1, height: 16, color: p.border),
              _tool(_svg(dark ? _sunSvg : _moonSvg, 16, p.fg), dark ? t.toLight : t.toDark, () => _toggleTheme(dark)),
            ]), height: 36),
            const SizedBox(width: 8),
            Material(
              color: _brandGreen,
              shape: const StadiumBorder(),
              child: InkWell(
                customBorder: const StadiumBorder(),
                onTap: () => _enter(const HomeStart()),
                child: Container(
                  height: w >= 640 ? 36 : 34,
                  padding: EdgeInsets.fromLTRB(12, 0, w >= 640 ? 14 : 12, 0),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    _svg(_goSvg, 16, Colors.white),
                    const SizedBox(width: 8),
                    Text(t.enter, style: TextStyle(fontSize: w >= 640 ? 14 : 13, fontWeight: FontWeight.w700, color: Colors.white, letterSpacing: -.1)),
                    if (w >= 640) ...[const SizedBox(width: 8), _svg(_arrowSvg, 14, Colors.white)],
                  ]),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _boxed(_P p, Widget child, {double? height}) => Container(
        height: height, padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), border: Border.all(color: p.border), color: p.fg.withValues(alpha: .03)),
        child: child,
      );
  Widget _navLink(String s, _P p, VoidCallback onTap) => InkWell(
        borderRadius: BorderRadius.circular(4), onTap: onTap,
        child: Container(height: 32, alignment: Alignment.center, padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Text(s, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: p.muted))),
      );
  Widget _tool(Widget child, String tip, VoidCallback onTap) => Tooltip(
        message: tip,
        child: InkWell(borderRadius: BorderRadius.circular(4), onTap: onTap,
            child: SizedBox(width: 36, height: 30, child: Center(child: child))),
      );

  Widget _pill(_P p, bool still) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(color: p.card, borderRadius: BorderRadius.circular(999), border: Border.all(color: p.border),
            boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 60, offset: Offset(0, 30), spreadRadius: -40)]),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          AnimatedBuilder(
            animation: _clock,
            builder: (c, _) {
              final k = still ? 1.0 : (_clock.value * 5) % 1; // 2,4 s
              final r = (k / .7).clamp(0.0, 1.0);
              return Container(width: 6, height: 6, decoration: BoxDecoration(color: p.accent, shape: BoxShape.circle,
                  boxShadow: [BoxShadow(color: p.accent.withValues(alpha: .6 * (1 - r)), spreadRadius: 7 * r)]));
            },
          ),
          const SizedBox(width: 8),
          Flexible(child: Text(t.pill, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: p.muted))),
        ]),
      );

  Widget _gradientTitle(String s, _P p, double fs, double lh) => ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (r) => LinearGradient(
          colors: [p.fg, p.fg, p.titleEnd], stops: const [0, .46, 1],
          begin: const Alignment(-1, -.18), end: const Alignment(1, .18), // ~100°
        ).createShader(r),
        child: Text(s, textAlign: TextAlign.center, style: TextStyle(fontSize: fs, height: lh, fontWeight: FontWeight.w600, letterSpacing: -fs * .035, color: Colors.white)),
      );

  Widget _cta(_P p, double w) {
    final a = _Btn(t.start, p.primBg, p.primFg, arrow: true, onTap: () => _enter(const HomeStart()));
    final b = _Btn(t.feed, p.secBg, p.secFg, onTap: () => _enter(const HomeFeed()));
    return w >= 640
        ? Row(mainAxisAlignment: MainAxisAlignment.center, children: [a, const SizedBox(width: 12), b])
        : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [a, const SizedBox(height: 12), b]);
  }
}

// ---------- mažos dalys ----------
class _Btn extends StatelessWidget {
  final String label;
  final Color bg, fg;
  final bool arrow;
  final VoidCallback onTap;
  const _Btn(this.label, this.bg, this.fg, {this.arrow = false, required this.onTap});
  @override
  Widget build(BuildContext context) => Material(
        color: bg, shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(), onTap: onTap,
          child: Container(
            height: 48, padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
              Text(label, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: fg)),
              if (arrow) ...[const SizedBox(width: 8), _svg(_arrowSvg, 16, fg)],
            ]),
          ),
        ),
      );
}

class _Link extends StatelessWidget {
  final String s;
  final _P p;
  final VoidCallback onTap;
  final String? tooltip;
  const _Link(this.s, this.p, this.onTap, {this.tooltip});
  @override
  Widget build(BuildContext context) {
    final l = InkWell(onTap: onTap, child: Padding(padding: const EdgeInsets.symmetric(vertical: 6),
        child: Text(s, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: p.muted))));
    return tooltip == null ? l : Tooltip(message: tooltip!, child: l);
  }
}

class _Card extends StatelessWidget {
  final _P p;
  final Widget child;
  final EdgeInsets padding;
  final double radius;
  const _Card({required this.p, required this.child, this.padding = const EdgeInsets.all(24), this.radius = 20});
  @override
  Widget build(BuildContext context) => Container(
        padding: padding,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: p.card, borderRadius: BorderRadius.circular(radius), border: Border.all(color: p.border),
          boxShadow: [p.dark
              ? const BoxShadow(color: Color(0xE6000000), blurRadius: 60, offset: Offset(0, 30), spreadRadius: -40)
              : const BoxShadow(color: Color(0x591E2D20), blurRadius: 44, offset: Offset(0, 22), spreadRadius: -30)],
        ),
        child: child,
      );
}

class _Float extends StatelessWidget {
  final Animation<double> clock;
  final bool still;
  final Widget child;
  const _Float({required this.clock, required this.still, required this.child});
  @override
  Widget build(BuildContext context) => still
      ? child
      : AnimatedBuilder(animation: clock, child: child,
          builder: (c, ch) => Transform.translate(offset: Offset(0, -3 + 3 * math.cos(clock.value * 8 * math.pi)), child: ch)); // 3 s
}

class _Cue extends StatelessWidget {
  final Animation<double> clock;
  final bool still;
  final Color color;
  final VoidCallback onTap;
  const _Cue({required this.clock, required this.still, required this.color, required this.onTap});
  @override
  Widget build(BuildContext context) => InkResponse(
        onTap: onTap, radius: 22,
        child: AnimatedBuilder(animation: clock, builder: (c, _) {
          final k = still ? 0.0 : (1 - math.cos(clock.value * 10 * math.pi)) / 2;
          return Transform.translate(offset: Offset(0, 6 * k),
              child: Opacity(opacity: .55 + .45 * k, child: SizedBox(width: 36, height: 36, child: Center(child: _svg(_chevronSvg, 20, color)))));
        }),
      );
}

class _Print extends StatelessWidget {
  final Spot s;
  final _P p;
  final double width, deg;
  final VoidCallback onTap;
  const _Print(this.s, this.p, this.width, this.deg, this.onTap);
  @override
  Widget build(BuildContext context) {
    final r = p.dark ? 18.0 : 2.0;
    String c(double v, String pos, String neg) => '${v.abs().toStringAsFixed(3)}°${v >= 0 ? pos : neg}';
    return Transform.rotate(
      angle: deg * math.pi / 180,
      child: Material(
        color: p.printBg,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(r), side: BorderSide(color: p.printBorder)),
        clipBehavior: Clip.antiAlias,
        shadowColor: Colors.black,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(width: width, child: Padding(
            padding: p.dark ? EdgeInsets.zero : const EdgeInsets.fromLTRB(10, 10, 10, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              AspectRatio(aspectRatio: 4 / 3, child: ClipRRect(borderRadius: BorderRadius.circular(2),
                  child: Photo(s.photoM.isNotEmpty ? s.photoM : s.photo, placeholder: s.thumb))),
              Padding(
                padding: p.dark ? const EdgeInsets.fromLTRB(14, 10, 14, 12) : const EdgeInsets.fromLTRB(2, 8, 2, 10),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, letterSpacing: -.16, color: p.fg)),
                  const SizedBox(height: 3),
                  Text('${c(s.lat, 'N', 'S')} ${c(s.lon, 'E', 'W')}', style: TextStyle(fontFamily: _mono, fontSize: 10.5, letterSpacing: .4, color: p.printInk)),
                ]),
              ),
            ]),
          )),
        ),
      ),
    );
  }
}

class _Scale extends StatelessWidget {
  final Color ink;
  const _Scale(this.ink);
  @override
  Widget build(BuildContext context) {
    final ts = TextStyle(fontFamily: _mono, fontSize: 9.5, fontWeight: FontWeight.w600, letterSpacing: 1.2, color: ink);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(width: 180, height: 6, decoration: BoxDecoration(border: Border.all(color: ink)),
          child: Row(children: [for (var i = 0; i < 4; i++) Expanded(child: ColoredBox(color: i.isEven ? ink : Colors.transparent))])),
      const SizedBox(height: 6),
      SizedBox(width: 180, child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text('0', style: ts), Text('250', style: ts), Text('500 m', style: ts)])),
    ]);
  }
}

// ---------- fonas: atlaso tinklelis ir liniuotės kraštuose ----------
class _BackdropPainter extends CustomPainter {
  final _P p;
  _BackdropPainter(this.p);
  @override
  void paint(Canvas canvas, Size size) {
    final g = Paint()..color = p.grid..strokeWidth = 1;
    for (double x = 0; x < size.width; x += 120) { canvas.drawLine(Offset(x + .5, 0), Offset(x + .5, size.height), g); }
    for (double y = 0; y < size.height; y += 120) { canvas.drawLine(Offset(0, y + .5), Offset(size.width, y + .5), g); }
    final r = Paint()..color = p.ruler..strokeWidth = 1;
    for (double y = 0; y < size.height; y += 30) {
      final major = y % 120 == 0;
      final len = major ? 16.0 : 7.0;
      canvas.drawLine(Offset(0, y + .5), Offset(len, y + .5), r);
      canvas.drawLine(Offset(size.width - len, y + .5), Offset(size.width, y + .5), r);
    }
  }
  @override
  bool shouldRepaint(_BackdropPainter o) => o.p != p;
}

class _GlowPainter extends CustomPainter {
  final Color c;
  _GlowPainter(this.c);
  @override
  void paint(Canvas canvas, Size size) {
    final w = math.min(900.0, size.width * .9), h = 520.0;
    final center = Offset(size.width / 2, math.min(size.height * .34, 420));
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.scale(1, h / w);
    canvas.drawCircle(Offset.zero, w / 2, Paint()..shader = RadialGradient(colors: [c, c.withValues(alpha: 0)]).createShader(Rect.fromCircle(center: Offset.zero, radius: w / 2)));
    canvas.restore();
  }
  @override
  bool shouldRepaint(_GlowPainter o) => o.c != c;
}

// ---------- miesto siluetas (deterministinis, kaip web) ----------
class _City extends StatelessWidget {
  final _P p;
  final double height;
  const _City({required this.p, required this.height});
  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: SizedBox(
          height: height,
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (r) {
              final c = Offset(r.width / 2, r.height);
              final m = Matrix4.identity()..translateByDouble(c.dx, c.dy, 0, 1)..scaleByDouble(1.2 * r.width / r.height, 1, 1, 1)..translateByDouble(-c.dx, -c.dy, 0, 1);
              return ui.Gradient.radial(c, r.height, const [Colors.black, Colors.black, Colors.transparent], const [0, .55, .98], TileMode.clamp, m.storage);
            },
            child: LayoutBuilder(builder: (c, box) => Stack(children: [
              Positioned.fill(child: CustomPaint(painter: _CityPainter(p))),
              _pinAt(box, .26, .30, 'Paris', p),
              _pinAt(box, .70, .42, 'Vilnius', p),
            ])),
          ),
        ),
      );
}

class _CityPainter extends CustomPainter {
  final _P p;
  _CityPainter(this.p);
  @override
  void paint(Canvas canvas, Size size) {
    final s = math.max(size.width / 1200, size.height / 240);
    canvas.save();
    canvas.translate((size.width - 1200 * s) / 2, size.height - 240 * s);
    canvas.scale(s);
    final ink = Paint()..color = p.topoInk;
    final win = Paint()..color = const Color(0xBFFFB066);
    double x = 0;
    var i = 0;
    while (x < 1200) {
      final w = 34.0 + (i * 37) % 52, h = 46.0 + (i * 53) % 130;
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, 240 - h, w, h), const Radius.circular(2)), ink);
      for (var wy = 240 - h + 10; wy < 230; wy += 15) {
        for (var wx = x + 5; wx < x + w - 7; wx += 12) {
          if (((wx * 7 + wy * 13 + i * 31).round() % 10) < 3) canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(wx, wy, 5, 7), const Radius.circular(1)), win);
        }
      }
      x += w + 6 + (i * 11) % 14;
      i++;
    }
    // TV bokštas ir kupolas
    canvas.drawPath(Path()..moveTo(300, 240)..relativeLineTo(14, -150)..relativeLineTo(6, -22)..relativeLineTo(6, 22)..relativeLineTo(14, 150)..close(), ink);
    final bar = Paint()..color = p.topoInk..strokeWidth = 5..style = PaintingStyle.stroke;
    canvas.drawLine(const Offset(292, 160), const Offset(336, 160), bar);
    canvas.drawLine(const Offset(286, 200), const Offset(342, 200), bar);
    canvas.drawPath(Path()..moveTo(820, 240)..lineTo(820, 170)..arcToPoint(const Offset(888, 170), radius: const Radius.circular(34))..lineTo(888, 240)..close(), ink);
    canvas.restore();
  }
  @override
  bool shouldRepaint(_CityPainter o) => o.p != p;
}

// ---------- žymeklis (kaip web .wl-pin) ----------
Widget _pinAt(BoxConstraints box, double fx, double fy, String label, _P p, {bool secret = false}) => Positioned(
      left: box.maxWidth * fx, top: box.maxHeight * fy,
      child: FractionalTranslation(translation: const Offset(-.5, -1), child: _Pin(label, p, secret: secret)),
    );

class _Pin extends StatelessWidget {
  final String label;
  final _P p;
  final bool secret;
  const _Pin(this.label, this.p, {this.secret = false});
  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(color: p.card, borderRadius: BorderRadius.circular(999), border: Border.all(color: p.border),
              boxShadow: const [BoxShadow(color: Color(0x2E000000), blurRadius: 6, offset: Offset(0, 2))]),
          child: Text(label, style: TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: p.fg)),
        ),
        const SizedBox(height: 3),
        SizedBox(width: 26, height: 30, child: Center(child: Transform.rotate(
          angle: -math.pi / 4,
          child: Container(
            width: 22, height: 22,
            decoration: BoxDecoration(
              color: secret ? const Color(0xFFB8863B) : p.accent,
              border: Border.all(color: Colors.white, width: 3),
              borderRadius: const BorderRadius.only(topLeft: Radius.circular(11), topRight: Radius.circular(11), bottomRight: Radius.circular(11)),
              boxShadow: const [BoxShadow(color: Color(0x4D000000), blurRadius: 8, offset: Offset(0, 3))],
            ),
            child: Center(child: Container(width: 6, height: 6, decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle))),
          ),
        ))),
      ]);
}

// ---------- telefonas ir jo scenos ----------
class _Phone extends StatelessWidget {
  final _P p;
  final double width;
  final Widget screen;
  const _Phone({required this.p, required this.width, required this.screen});
  @override
  Widget build(BuildContext context) => Container(
        width: width, height: width * 19.5 / 9, padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(color: p.phone, borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0x14FFFFFF)),
            boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 60, offset: Offset(0, 30), spreadRadius: -36)]),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: ColoredBox(color: p.land, child: FittedBox(fit: BoxFit.cover, child: SizedBox(width: 188, height: 188 * 19.5 / 9 - 12, child: screen))),
        ),
      );
}

class _MapPainter extends CustomPainter {
  final _P p;
  _MapPainter(this.p);
  @override
  void paint(Canvas canvas, Size size) {
    final s = math.max(size.width / 200, size.height / 430);
    canvas.save();
    canvas.translate((size.width - 200 * s) / 2, (size.height - 430 * s) / 2);
    canvas.scale(s);
    canvas.drawRect(const Rect.fromLTWH(0, 0, 200, 430), Paint()..color = p.land);
    canvas.drawPath(Path()..moveTo(-10, 310)..cubicTo(50, 288, 110, 336, 210, 302)..lineTo(210, 430)..lineTo(-10, 430)..close(), Paint()..color = p.water);
    final park = Paint()..color = p.park;
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(18, 52, 72, 58), const Radius.circular(8)), park);
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(120, 170, 60, 44), const Radius.circular(6)), park);
    final b = Paint()..color = p.fg.withValues(alpha: .09);
    for (final r in const [[16.0, 160.0, 30.0, 22.0], [76.0, 160.0, 26.0, 22.0], [16.0, 242.0, 30.0, 26.0], [76.0, 242.0, 26.0, 26.0], [150.0, 60.0, 30.0, 24.0], [150.0, 96.0, 30.0, 20.0], [16.0, 330.0, 26.0, 22.0], [60.0, 342.0, 24.0, 20.0]]) {
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(r[0], r[1], r[2], r[3]), const Radius.circular(2)), b);
    }
    void road(Offset a, Offset z, double w) => canvas.drawLine(a, z, Paint()..color = p.road..strokeWidth = w..strokeCap = StrokeCap.round);
    road(const Offset(0, 140), const Offset(200, 140), 7);
    road(const Offset(0, 226), const Offset(200, 226), 5);
    road(const Offset(58, 0), const Offset(58, 430), 6);
    road(const Offset(136, 0), const Offset(136, 300), 4);
    road(const Offset(0, 96), const Offset(200, 96), 3);
    road(const Offset(0, 290), const Offset(200, 290), 3);
    canvas.restore();
  }
  @override
  bool shouldRepaint(_MapPainter o) => o.p != p;
}

class _SceneMap extends StatelessWidget {
  final _P p;
  final bool secret;
  const _SceneMap(this.p, {this.secret = false});
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (c, box) => Stack(clipBehavior: Clip.none, children: [
        Positioned.fill(child: CustomPaint(painter: _MapPainter(p))),
        if (!secret) ...[
          _pinAt(box, .30, .34, 'Eiffel', p),
          _pinAt(box, .68, .52, 'Petra', p),
          _pinAt(box, .46, .74, 'Fuji', p),
          Positioned(left: box.maxWidth * .74 - 13, top: box.maxHeight * .22 - 13, child: Container(
            width: 26, height: 26, alignment: Alignment.center,
            decoration: BoxDecoration(color: p.accent, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 2),
                boxShadow: const [BoxShadow(color: Color(0x4D000000), blurRadius: 8, offset: Offset(0, 3))]),
            child: const Text('12', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
          )),
        ] else ...[
          Positioned(left: box.maxWidth * .5 - 44, top: box.maxHeight * .46 - 44,
              child: CustomPaint(size: const Size(88, 88), painter: _DashedRing(p.accent, p.accentSoft))),
          _pinAt(box, .5, .46, '?', p, secret: true),
          Positioned(left: 0, right: 0, top: box.maxHeight * .63, child: Center(child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(color: p.card, borderRadius: BorderRadius.circular(999), border: Border.all(color: p.border)),
            child: Text('≈ 300 m', style: TextStyle(fontFamily: _mono, fontSize: 9, fontWeight: FontWeight.w600, letterSpacing: .7, color: p.muted)),
          ))),
        ],
      ]));
}

class _DashedRing extends CustomPainter {
  final Color c, fill;
  _DashedRing(this.c, this.fill);
  @override
  void paint(Canvas canvas, Size size) {
    final o = size.center(Offset.zero), r = size.width / 2 - 1;
    canvas.drawCircle(o, r, Paint()..color = fill);
    final pen = Paint()..color = c..strokeWidth = 2..style = PaintingStyle.stroke;
    const n = 28;
    for (var i = 0; i < n; i++) {
      final a = i * 2 * math.pi / n;
      canvas.drawArc(Rect.fromCircle(center: o, radius: r), a, math.pi / n, false, pen);
    }
  }
  @override
  bool shouldRepaint(_DashedRing o) => o.c != c;
}

class _SceneFeed extends StatelessWidget {
  final _P p;
  final Spot? spot;
  final String title, story;
  const _SceneFeed(this.p, this.spot, this.title, this.story);
  @override
  Widget build(BuildContext context) {
    Widget chip(String s) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(color: p.accentSoft, borderRadius: BorderRadius.circular(999)),
          child: Text(s.toUpperCase(), style: TextStyle(fontFamily: _mono, fontSize: 8.5, fontWeight: FontWeight.w600, letterSpacing: .5, color: p.accent)),
        );
    Widget card({required Widget photo, required String c, required String t, required String s, String? vote}) => Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(color: p.card, borderRadius: BorderRadius.circular(12), border: Border.all(color: p.border),
              boxShadow: const [BoxShadow(color: Color(0x4D000000), blurRadius: 12, offset: Offset(0, 4), spreadRadius: -8)]),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            AspectRatio(aspectRatio: 4 / 3, child: photo),
            Padding(padding: const EdgeInsets.fromLTRB(9, 8, 9, 9), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              chip(c),
              const SizedBox(height: 4),
              Text(t, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: p.fg)),
              const SizedBox(height: 2),
              Text(s, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 9.5, height: 1.45, color: p.muted)),
              if (vote != null) ...[const SizedBox(height: 6), Text(vote, style: TextStyle(fontFamily: _mono, fontSize: 9, fontWeight: FontWeight.w600, color: p.accent))],
            ])),
          ]),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 14, 10, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        card(
          photo: spot == null ? ColoredBox(color: p.fg.withValues(alpha: .08)) : Photo(spot!.thumb.isNotEmpty ? spot!.thumb : spot!.photo),
          c: '📜 History', t: spot?.title ?? title, s: story, vote: '▲ 128 · 💬 12'),
        const SizedBox(height: 10),
        Opacity(opacity: .55, child: card(
          photo: DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(colors: [p.park, p.water], begin: Alignment.topLeft, end: Alignment.bottomRight))),
          c: '🤫 Secret', t: 'Hidden courtyard', s: 'Behind the old gate…')),
      ]),
    );
  }
}

class _SceneNight extends StatelessWidget {
  final Animation<double>? clock;
  const _SceneNight({this.clock});
  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
            colors: [Color(0xFF0A0F1E), Color(0xFF141A30), Color(0xFF1A2138)], stops: [0, .7, 1])),
        child: LayoutBuilder(builder: (c, box) {
          final w = box.maxWidth, h = box.maxHeight;
          final stars = const [(.16, .18, 0.0), (.38, .08, -1.0), (.58, .26, -2.0), (.82, .40, -.5), (.28, .44, -1.6)];
          return Stack(children: [
            for (final (x, y, d) in stars)
              Positioned(left: w * x, top: h * .6 * y, child: clock == null
                  ? const _Star(.8)
                  : AnimatedBuilder(animation: clock!, builder: (c, _) => _Star(.35 + .45 * (1 + math.sin((clock!.value * 4 + d / 3) * 2 * math.pi)) / 2))),
            Positioned(right: w * .16, top: h * .12, child: Container(width: 22, height: 22, decoration: const BoxDecoration(color: Color(0xFFF4F1DE), shape: BoxShape.circle,
                boxShadow: [BoxShadow(color: Color(0x59F4F1DE), blurRadius: 18, spreadRadius: 4)]))),
            Positioned.fill(child: CustomPaint(painter: _NightPainter())),
            Positioned(left: 10, bottom: 12, child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
              decoration: BoxDecoration(color: const Color(0xB80A0E1C), borderRadius: BorderRadius.circular(999), border: Border.all(color: const Color(0x1FFFFFFF))),
              child: const Text('21:40 ☾', style: TextStyle(fontFamily: _mono, fontSize: 9, fontWeight: FontWeight.w600, letterSpacing: .7, color: Color(0xFFCFD6EA))),
            )),
          ]);
        }),
      );
}

class _Star extends StatelessWidget {
  final double o;
  const _Star(this.o);
  @override
  Widget build(BuildContext context) => Opacity(opacity: o.clamp(0, 1).toDouble(),
      child: Container(width: 2, height: 2, decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle)));
}

class _NightPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    // viewBox 200×430, xMidYMax slice
    final s = math.max(size.width / 200, size.height / 430);
    canvas.save();
    canvas.translate((size.width - 200 * s) / 2, size.height - 430 * s);
    canvas.scale(s);
    final bld = Paint()..color = const Color(0xFF0C1120);
    const bs = [[8, 120, 34], [46, 170, 30], [80, 96, 40], [124, 150, 30], [158, 110, 36]];
    for (var bi = 0; bi < bs.length; bi++) {
      final [x, h, w] = bs[bi];
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x.toDouble(), 430.0 - h, w.toDouble(), h.toDouble()), const Radius.circular(2)), bld);
    }
    canvas.drawPath(Path()..moveTo(96, 334)..relativeLineTo(4, -34)..relativeLineTo(4, 34)..close(), bld);
    for (var bi = 0; bi < bs.length; bi++) {
      final [x, h, w] = bs[bi];
      for (var wy = 430 - h + 12; wy < 418; wy += 16) {
        for (var wx = x + 5; wx < x + w - 6; wx += 11) {
          if ((wx * 7 + wy * 13 + bi * 31) % 10 < 4) {
            canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(wx.toDouble(), wy.toDouble(), 5, 7), const Radius.circular(1)),
                Paint()..color = const Color(0xFFFFB066).withValues(alpha: .5 + ((wx + wy) % 5) / 10));
          }
        }
      }
    }
    canvas.drawRect(const Rect.fromLTWH(0, 424, 200, 6), Paint()..color = const Color(0xFF080D18));
    canvas.restore();
  }
  @override
  bool shouldRepaint(_NightPainter o) => false;
}

// ---------- trumpa peržiūra: 12 s ciklas, 3 scenos ----------
class _Preview extends StatelessWidget {
  final _P p;
  final _Copy t;
  final Animation<double> clock;
  final bool still, wide;
  final double phoneW;
  final Spot? photo;
  const _Preview({required this.p, required this.t, required this.clock, required this.still, required this.wide, required this.phoneW, this.photo});

  static double _sceneOpacity(double local) { // local: 0…12 s nuo scenos pradžios
    if (local >= 11.64) return (local - 11.64) / .36;
    if (local <= 3.6) return 1;
    if (local < 4) return 1 - (local - 3.6) / .4;
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    final scenes = [
      _SceneFeed(p, photo, 'Eiffel Tower', 'Built for the 1889 World’s Fair…'),
      _SceneMap(p),
      _SceneNight(clock: still ? null : clock),
    ];
    final phone = AnimatedBuilder(
      animation: clock,
      builder: (c, _) {
        final sec = clock.value * 12;
        return _Phone(p: p, width: phoneW, screen: Stack(fit: StackFit.expand, children: [
          for (var i = 0; i < 3; i++)
            Opacity(opacity: still ? (i == 0 ? 1 : 0) : _sceneOpacity((sec - i * 4) % 12).clamp(0, 1).toDouble(), child: scenes[i]),
        ]));
      },
    );
    final caps = AnimatedBuilder(
      animation: clock,
      builder: (c, _) {
        final sec = clock.value * 12;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < 3; i++) ...[
            if (i > 0) const SizedBox(height: 20),
            Builder(builder: (c) {
              final local = (sec - i * 4) % 12;
              final active = still || local < 4;
              return Opacity(
                opacity: active ? 1 : .5,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (!still) Container(
                    height: 3, margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(color: p.fg.withValues(alpha: .1), borderRadius: BorderRadius.circular(999)),
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(widthFactor: local < 4 ? local / 4 : 0,
                        child: Container(decoration: BoxDecoration(color: p.accent, borderRadius: BorderRadius.circular(999)))),
                  ),
                  Text(t.scenes[i].$1, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, letterSpacing: -.36, color: p.fg)),
                  const SizedBox(height: 4),
                  Text(t.scenes[i].$2, style: TextStyle(fontSize: 14, height: 1.6, color: p.muted)),
                ]),
              );
            }),
          ],
        ]);
      },
    );
    return wide
        ? Row(mainAxisAlignment: MainAxisAlignment.center, children: [phone, const SizedBox(width: 56), Flexible(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 416), child: caps))])
        : Column(children: [phone, const SizedBox(height: 32), ConstrainedBox(constraints: const BoxConstraints(maxWidth: 416), child: caps)]);
  }
}

// ---------- kaip tai veikia ----------
class _How extends StatelessWidget {
  final _P p;
  final List<String> steps;
  final bool row;
  const _How({required this.p, required this.steps, required this.row});
  @override
  Widget build(BuildContext context) {
    Widget card(int i) => Transform.rotate(
          angle: (i.isEven ? -.6 : .5) * math.pi / 180,
          child: _Card(
            p: p, padding: EdgeInsets.all(row ? 24 : 16),
            child: Flex(
              direction: row ? Axis.vertical : Axis.horizontal,
              crossAxisAlignment: row ? CrossAxisAlignment.start : CrossAxisAlignment.center,
              children: [
                Container(width: 36, height: 36, alignment: Alignment.center, decoration: BoxDecoration(color: p.accentSoft, shape: BoxShape.circle),
                    child: Text((i + 1).toString().padLeft(2, '0'), style: TextStyle(fontFamily: _mono, fontSize: 13, fontWeight: FontWeight.w600, color: p.accent))),
                SizedBox(width: 16, height: row ? 20 : 0),
                Flexible(fit: row ? FlexFit.loose : FlexFit.tight, child: Text(steps[i], style: TextStyle(fontSize: row ? 18 : 15, fontWeight: FontWeight.w500, height: 1.4, letterSpacing: -.15, color: p.fg))),
              ],
            ),
          ),
        );
    if (!row) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (var i = 0; i < steps.length; i++) ...[if (i > 0) const SizedBox(height: 12), card(i)]]);
    return Stack(children: [
      Positioned(left: 0, right: 0, top: 34, child: Container(height: 1, color: p.border)),
      IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var i = 0; i < steps.length; i++) ...[if (i > 0) const SizedBox(width: 16), Expanded(child: card(i))],
      ])),
    ]);
  }
}

// ---------- funkcijos ----------
class _Panels extends StatelessWidget {
  final _P p;
  final _Copy t;
  final double w;
  final Spot? petra;
  const _Panels({required this.p, required this.t, required this.w, this.petra});
  @override
  Widget build(BuildContext context) {
    final two = w >= 1024, gap = w >= 640 ? 16.0 : 12.0;
    Widget panel((String, String) c, Widget scene, {bool wide = false}) => _Card(
          p: p, radius: 24, padding: EdgeInsets.all(w >= 640 ? 32 : 24),
          child: wide && two
              ? Row(children: [
                  Expanded(child: _text(c)),
                  const SizedBox(width: 40),
                  _Phone(p: p, width: 210, screen: scene),
                ])
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  _text(c),
                  SizedBox(height: w >= 640 ? 20 : 16),
                  Center(child: Padding(padding: const EdgeInsets.only(top: 8), child: _Phone(p: p, width: 190, screen: scene))),
                ]),
        );
    final map = panel(t.map, _SceneMap(p), wide: true);
    final secret = panel(t.secret, _SceneMap(p, secret: true));
    final stories = panel(t.stories, _SceneFeed(p, petra, 'Petra', 'A city carved into rose-red rock…'));
    final light = panel(t.light, const _SceneNight(), wide: true);
    if (!two) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [map, SizedBox(height: gap), secret, SizedBox(height: gap), stories, SizedBox(height: gap), light]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      map, SizedBox(height: gap),
      IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: secret), SizedBox(width: gap), Expanded(child: stories)])),
      SizedBox(height: gap), light,
    ]);
  }

  Widget _text((String, String) c) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(c.$1, style: TextStyle(fontSize: w >= 640 ? 24 : 20, fontWeight: FontWeight.w600, letterSpacing: -.45, color: p.fg)),
        const SizedBox(height: 6),
        Text(c.$2, style: TextStyle(fontSize: 15, height: 1.6, color: p.muted)),
      ]);
}

class _SmallCards extends StatelessWidget {
  final _P p;
  final List<(String, String)> items;
  final bool row;
  const _SmallCards({required this.p, required this.items, required this.row});
  @override
  Widget build(BuildContext context) {
    Widget card(int i) => _Card(
          p: p, radius: 24, padding: const EdgeInsets.all(20),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(width: 40, height: 40, alignment: Alignment.center,
                decoration: BoxDecoration(color: p.accentSoft, borderRadius: BorderRadius.circular(14)), child: _svg(_smallIcons[i], 20, p.accent)),
            const SizedBox(width: 16),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(items[i].$1, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, letterSpacing: -.16, color: p.fg)),
              const SizedBox(height: 4),
              Text(items[i].$2, style: TextStyle(fontSize: 14, height: 1.55, color: p.muted)),
            ])),
          ]),
        );
    if (!row) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (var i = 0; i < 3; i++) ...[if (i > 0) const SizedBox(height: 12), card(i)]]);
    return IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (var i = 0; i < 3; i++) ...[if (i > 0) const SizedBox(width: 16), Expanded(child: card(i))],
    ]));
  }
}
