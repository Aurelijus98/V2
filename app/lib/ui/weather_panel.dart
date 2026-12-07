// Orų skydelis (kaip senajame projekte): dabar, kas valandą, temperatūros kreivė, 10 dienų, vėjas, slėgis, UV,
// matomumas, drėgmė, saulėtekis / saulėlydis, mėnulis, oro kokybė, žiedadulkės. Duomenys – Open-Meteo.
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/weather.dart';
import 'widgets.dart';

String _deg(double t) => '${t.round()}°';
String _hm(DateTime? t) => t == null ? '–' : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
const _wd = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// Mažas ženkliukas žemėlapyje: „☁ 5°“
class WeatherChip extends StatelessWidget {
  final Weather? w;
  final VoidCallback onTap;
  const WeatherChip({super.key, required this.w, required this.onTap});
  @override
  Widget build(BuildContext context) {
    if (w == null) return const SizedBox();
    final (icon, label) = wmo(w!.code, day: w!.day);
    return Tooltip(
      message: label,
      child: GestureDetector(
        onTap: onTap,
        child: Glass(
          padding: const EdgeInsets.fromLTRB(10, 5, 12, 5),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(icon, style: const TextStyle(fontSize: 15)),
            const SizedBox(width: 6),
            Text(_deg(w!.temp), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          ]),
        ),
      ),
    );
  }
}

Future<void> showWeather(BuildContext context, double lat, double lon, String place) => Navigator.of(context).push(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => WeatherPanel(lat: lat, lon: lon, place: place),
    ));

class WeatherPanel extends StatefulWidget {
  final double lat, lon;
  final String place;
  const WeatherPanel({super.key, required this.lat, required this.lon, required this.place});
  @override
  State<WeatherPanel> createState() => _WeatherPanelState();
}

class _WeatherPanelState extends State<WeatherPanel> {
  late Future<Weather> _w = fetchWeather(widget.lat, widget.lon, air: true);

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xFF0B1020),
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          title: Text(widget.place.isEmpty ? 'Weather' : widget.place, overflow: TextOverflow.ellipsis),
          actions: [IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh), onPressed: () => setState(() => _w = fetchWeather(widget.lat, widget.lon, air: true)))],
        ),
        body: FutureBuilder<Weather>(
          future: _w,
          builder: (c, snap) {
            if (snap.hasError) {
              return Center(child: Padding(padding: const EdgeInsets.all(30), child: Text('Weather is not available right now.\n${snap.error}',
                  textAlign: TextAlign.center, style: const TextStyle(color: C.muted))));
            }
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            return _body(snap.data!);
          },
        ),
      );

  Widget _body(Weather w) {
    final (icon, label) = wmo(w.code, day: w.day);
    final wide = MediaQuery.sizeOf(context).width >= 700;
    final tiles = <Widget>[
      _Tile('FEELS LIKE', Icons.thermostat, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _big(_deg(w.feels)),
        _note(w.feels < w.temp - 1.5 ? 'Wind makes it feel colder.' : w.feels > w.temp + 1.5 ? 'Humidity makes it feel warmer.' : 'Similar to the actual temperature.'),
      ])),
      _Tile('HUMIDITY', Icons.water_drop_outlined, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _big('${w.humidity.round()}%'), _note('The dew point is ${_deg(w.dew)} right now.'),
      ])),
      _Tile('WIND', Icons.air, Row(children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _big('${w.wind.round()}', unit: ' km/h'),
          _note('Gusts ${w.gusts.round()} km/h\nFrom the ${_compass(w.windDir)}'),
        ])),
        SizedBox(width: 74, height: 74, child: CustomPaint(painter: _Compass(w.windDir))),
      ])),
      _Tile('PRESSURE', Icons.speed, Row(children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [_big('${w.pressure.round()}', unit: ' hPa'), _note(w.pressure < 1000 ? 'Low' : w.pressure > 1025 ? 'High' : 'Normal')])),
        SizedBox(width: 74, height: 74, child: CustomPaint(painter: _Gauge(((w.pressure - 960) / 90).clamp(0, 1)))),
      ])),
      _Tile('UV INDEX', Icons.wb_sunny_outlined, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _big('${w.uv.round()}'), Text(_uvLabel(w.uv), style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8), _Bar((w.uv / 11).clamp(0, 1).toDouble(), const [Color(0xFF5BD68A), Color(0xFFFFD84D), Color(0xFFFF8A3D), Color(0xFFE5484D), Color(0xFFB57BFF)]),
        const SizedBox(height: 6), _note('Max today: ${w.today.uv}'),
      ])),
      _Tile('VISIBILITY', Icons.visibility_outlined, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _big(w.visibility >= 1000 ? '${(w.visibility / 1000).round()}' : '${w.visibility.round()}', unit: w.visibility >= 1000 ? ' km' : ' m'),
        _note(w.visibility >= 10000 ? 'Perfectly clear view.' : w.visibility >= 4000 ? 'Light haze.' : 'Poor visibility – take care.'),
      ])),
      _Tile('SUNRISE & SUNSET', Icons.wb_twilight, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(height: 70, width: double.infinity, child: CustomPaint(painter: _SunArc(w.today.sunrise, w.today.sunset, w.now))),
        const SizedBox(height: 6),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text('↑ ${_hm(w.today.sunrise)}'), Text('↓ ${_hm(w.today.sunset)}')]),
        if (w.today.sunrise != null && w.today.sunset != null) _note('Daylight ${_dur(w.today.sunset!.difference(w.today.sunrise!))}'),
      ])),
      _moonTile(w),
      if (w.air != null && w.air!.aqi != null) _airTile(w.air!),
      if (w.air != null && w.air!.pollen.isNotEmpty) _pollenTile(w.air!),
    ];
    return ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 30), children: [
      // dabar
      Center(child: Column(children: [
        Text(icon, style: const TextStyle(fontSize: 54)),
        Text(_deg(w.temp), style: const TextStyle(fontSize: 76, fontWeight: FontWeight.w300, height: 1)),
        Text(label, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        Text('H:${_deg(w.today.hi)}  L:${_deg(w.today.lo)}  ·  Feels like ${_deg(w.feels)}', style: const TextStyle(color: C.muted, fontSize: 15)),
      ])),
      const SizedBox(height: 18),
      // kas valandą
      _Card(title: 'HOURLY FORECAST', icon: Icons.schedule, child: SizedBox(
        height: 96,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: w.hours.length,
          separatorBuilder: (_, _) => const SizedBox(width: 14),
          itemBuilder: (_, i) {
            final h = w.hours[i];
            return Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Text(i == 0 ? 'Now' : h.t.hour.toString().padLeft(2, '0'), style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(wmo(h.code, day: h.day).$1, style: const TextStyle(fontSize: 22)),
              Text(h.rain >= 20 ? '${h.rain}%' : '', style: const TextStyle(color: Color(0xFF7FC8FF), fontSize: 11, fontWeight: FontWeight.w700)),
              Text(_deg(h.temp), style: const TextStyle(fontWeight: FontWeight.w700)),
            ]);
          },
        ),
      )),
      // temperatūros kreivė
      _Card(title: 'TEMPERATURE · NEXT 24 HOURS', icon: Icons.show_chart, child: SizedBox(height: 120, child: CustomPaint(painter: _Chart(w.hours), size: Size.infinite))),
      // 10 dienų
      _Card(title: '10-DAY FORECAST', icon: Icons.calendar_month, child: Column(children: [
        for (final (i, d) in w.days.indexed) _dayRow(d, i, w),
      ])),
      if (w.days.length > 1) _tomorrow(w.days[1]),
      const SizedBox(height: 4),
      LayoutBuilder(builder: (c, box) {
        final cols = wide ? 3 : 2, gap = 12.0, tw = (box.maxWidth - gap * (cols - 1)) / cols;
        return Wrap(spacing: gap, runSpacing: gap, children: [for (final t in tiles) SizedBox(width: tw, child: t)]);
      }),
      const SizedBox(height: 18),
      Center(child: TextButton(
        onPressed: () => launchUrl(Uri.parse('https://open-meteo.com/'), mode: LaunchMode.externalApplication),
        child: const Text('Live weather data by Open-Meteo', style: TextStyle(color: C.muted)),
      )),
    ]);
  }

  Widget _dayRow(Day d, int i, Weather w) {
    final lo = w.days.map((x) => x.lo).reduce(math.min), hi = w.days.map((x) => x.hi).reduce(math.max);
    final span = math.max(1, hi - lo);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(children: [
        SizedBox(width: 54, child: Text(i == 0 ? 'Today' : _wd[d.date.weekday - 1], style: const TextStyle(fontWeight: FontWeight.w600))),
        SizedBox(width: 34, child: Text(wmo(d.code).$1, style: const TextStyle(fontSize: 20))),
        SizedBox(width: 38, child: Text(d.rain >= 20 ? '${d.rain}%' : '', style: const TextStyle(color: Color(0xFF7FC8FF), fontSize: 12, fontWeight: FontWeight.w700))),
        SizedBox(width: 36, child: Text(_deg(d.lo), textAlign: TextAlign.right, style: const TextStyle(color: C.muted))),
        const SizedBox(width: 10),
        Expanded(child: LayoutBuilder(builder: (c, b) {
          final l = (d.lo - lo) / span * b.maxWidth, r = (d.hi - lo) / span * b.maxWidth;
          return Stack(children: [
            Container(height: 5, decoration: BoxDecoration(color: const Color(0x22FFFFFF), borderRadius: BorderRadius.circular(9))),
            Positioned(left: l, width: math.max(6, r - l), child: Container(height: 5, decoration: BoxDecoration(borderRadius: BorderRadius.circular(9),
                gradient: LinearGradient(colors: [_tempColor(d.lo), _tempColor(d.hi)])))),
          ]);
        })),
        const SizedBox(width: 10),
        SizedBox(width: 36, child: Text(_deg(d.hi), style: const TextStyle(fontWeight: FontWeight.w700))),
      ]),
    );
  }

  Widget _tomorrow(Day d) {
    final (icon, label) = wmo(d.code);
    return _Card(title: 'TOMORROW', icon: Icons.event, child: Row(children: [
      Text(icon, style: const TextStyle(fontSize: 40)),
      const SizedBox(width: 14),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        Text('H:${_deg(d.hi)}  L:${_deg(d.lo)}${d.rain > 0 ? '  ·  Rain ${d.rain}%' : ''}', style: const TextStyle(color: C.muted)),
        Text('Wind up to ${d.wind.round()} km/h${d.precip >= .1 ? '  ·  ${d.precip.toStringAsFixed(1)} mm' : ''}', style: const TextStyle(color: C.muted)),
      ])),
    ]));
  }

  Widget _moonTile(Weather w) {
    final m = Moon.at(DateTime.now());
    return _Tile('MOON', Icons.dark_mode_outlined, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [Text(m.icon, style: const TextStyle(fontSize: 34)), const SizedBox(width: 10), _big('${(m.lit * 100).round()}%')]),
      Text(m.name, style: const TextStyle(fontWeight: FontWeight.w700)),
      _note(m.daysToFull < 1 ? 'Full moon today' : 'Full moon in ${m.daysToFull.round()} days'),
    ]));
  }

  Widget _airTile(Air a) {
    final v = a.aqi!;
    final (txt, col) = v <= 20 ? ('Good', const Color(0xFF5BD68A)) : v <= 40 ? ('Fair', const Color(0xFFB8E05B)) : v <= 60 ? ('Moderate', const Color(0xFFFFD84D))
        : v <= 80 ? ('Poor', const Color(0xFFFF8A3D)) : v <= 100 ? ('Very poor', const Color(0xFFE5484D)) : ('Extremely poor', const Color(0xFFB57BFF));
    return _Tile('AIR QUALITY', Icons.masks_outlined, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _big('$v'), Text(txt, style: TextStyle(fontWeight: FontWeight.w700, color: col)),
      const SizedBox(height: 8), _Bar((v / 100).clamp(0, 1).toDouble(), const [Color(0xFF5BD68A), Color(0xFFFFD84D), Color(0xFFFF8A3D), Color(0xFFE5484D), Color(0xFFB57BFF)]),
      const SizedBox(height: 6),
      _note('${[if (a.pm25 != null) 'PM2.5 ${a.pm25!.round()}', if (a.pm10 != null) 'PM10 ${a.pm10!.round()}', if (a.ozone != null) 'O₃ ${a.ozone!.round()}'].join(' · ')} µg/m³'),
    ]));
  }

  Widget _pollenTile(Air a) {
    String lvl(double g) => g < 1 ? 'None' : g < 10 ? 'Low' : g < 50 ? 'Moderate' : g < 100 ? 'High' : 'Very high';
    final top = a.pollen.entries.toList()..sort((x, y) => y.value.compareTo(x.value));
    return _Tile('POLLEN', Icons.local_florist_outlined, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _big(lvl(top.first.value)),
      const SizedBox(height: 4),
      for (final e in top.take(4))
        Text('${e.key[0].toUpperCase()}${e.key.substring(1)}: ${lvl(e.value)}', style: const TextStyle(color: C.muted, fontSize: 13)),
    ]));
  }
}

String _compass(double d) => const ['north', 'north-east', 'east', 'south-east', 'south', 'south-west', 'west', 'north-west'][((d % 360) / 45).round() % 8];
String _uvLabel(double u) => u < 3 ? 'Low' : u < 6 ? 'Moderate' : u < 8 ? 'High' : u < 11 ? 'Very high' : 'Extreme';
String _dur(Duration d) => '${d.inHours} h ${d.inMinutes % 60} min';
Color _tempColor(double t) => t <= -10 ? const Color(0xFF7F9CFF) : t <= 0 ? const Color(0xFF6FD3FF) : t <= 10 ? const Color(0xFF5BD68A)
    : t <= 20 ? const Color(0xFFFFD84D) : t <= 28 ? const Color(0xFFFF8A3D) : const Color(0xFFE5484D);

Widget _big(String t, {String unit = ''}) => Text.rich(TextSpan(children: [
      TextSpan(text: t, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w600)),
      if (unit.isNotEmpty) TextSpan(text: unit, style: const TextStyle(fontSize: 15, color: C.muted)),
    ]));
Widget _note(String t) => Padding(padding: const EdgeInsets.only(top: 4), child: Text(t, style: const TextStyle(color: C.muted, fontSize: 13, height: 1.35)));

class _Card extends StatelessWidget {
  final String title;
  final IconData icon;
  final Widget child;
  const _Card({required this.title, required this.icon, required this.child});
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        decoration: BoxDecoration(color: const Color(0x14FFFFFF), borderRadius: BorderRadius.circular(18), border: Border.all(color: C.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Icon(icon, size: 14, color: C.muted), const SizedBox(width: 6), Text(title, style: const TextStyle(color: C.muted, fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: .6))]),
          const Divider(color: C.line, height: 18),
          child,
        ]),
      );
}

class _Tile extends StatelessWidget {
  final String title;
  final IconData icon;
  final Widget child;
  const _Tile(this.title, this.icon, this.child);
  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minHeight: 150),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: const Color(0x14FFFFFF), borderRadius: BorderRadius.circular(18), border: Border.all(color: C.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Icon(icon, size: 14, color: C.muted), const SizedBox(width: 6), Flexible(child: Text(title, style: const TextStyle(color: C.muted, fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: .6)))]),
          const SizedBox(height: 8),
          child,
        ]),
      );
}

class _Bar extends StatelessWidget {
  final double v;
  final List<Color> colors;
  const _Bar(this.v, this.colors);
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (c, b) => SizedBox(
        height: 10,
        child: Stack(clipBehavior: Clip.none, children: [
          Positioned.fill(top: 2, bottom: 2, child: DecoratedBox(decoration: BoxDecoration(borderRadius: BorderRadius.circular(9), gradient: LinearGradient(colors: colors)))),
          Positioned(left: (b.maxWidth - 10) * v, top: 0, child: Container(width: 10, height: 10,
              decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle, border: Border.all(color: const Color(0xFF0B1020), width: 2)))),
        ]),
      ));
}

class _Chart extends CustomPainter {
  final List<Hour> h;
  _Chart(this.h);
  @override
  void paint(Canvas c, Size s) {
    if (h.length < 2) return;
    final lo = h.map((x) => x.temp).reduce(math.min) - 1, hi = h.map((x) => x.temp).reduce(math.max) + 1;
    const top = 18.0, bottom = 18.0;
    Offset pt(int i) => Offset(i / (h.length - 1) * s.width, top + (1 - (h[i].temp - lo) / (hi - lo)) * (s.height - top - bottom));
    final path = Path()..moveTo(pt(0).dx, pt(0).dy);
    for (var i = 1; i < h.length; i++) {
      final a = pt(i - 1), b = pt(i), m = (a.dx + b.dx) / 2;
      path.cubicTo(m, a.dy, m, b.dy, b.dx, b.dy);
    }
    final fill = Path.from(path)..lineTo(s.width, s.height - bottom)..lineTo(0, s.height - bottom)..close();
    c.drawPath(fill, Paint()..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
        colors: [Color(0x55FFCF5A), Color(0x00FFCF5A)]).createShader(Offset.zero & s));
    c.drawPath(path, Paint()..color = C.acc..style = PaintingStyle.stroke..strokeWidth = 2.5);
    final tp = TextPainter(textDirection: TextDirection.ltr);
    for (var i = 0; i < h.length; i += 4) {
      final p = pt(i);
      c.drawCircle(p, 3, Paint()..color = Colors.white);
      tp.text = TextSpan(text: _deg(h[i].temp), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: C.txt));
      tp.layout();
      tp.paint(c, Offset((p.dx - tp.width / 2).clamp(0, s.width - tp.width), p.dy - 16));
      tp.text = TextSpan(text: h[i].t.hour.toString().padLeft(2, '0'), style: const TextStyle(fontSize: 10, color: C.muted));
      tp.layout();
      tp.paint(c, Offset((p.dx - tp.width / 2).clamp(0, s.width - tp.width), s.height - 13));
    }
  }

  @override
  bool shouldRepaint(_Chart o) => o.h != h;
}

class _Compass extends CustomPainter {
  final double dir;
  _Compass(this.dir);
  @override
  void paint(Canvas c, Size s) {
    final o = s.center(Offset.zero), r = s.shortestSide / 2 - 2;
    c.drawCircle(o, r, Paint()..color = const Color(0x33FFFFFF)..style = PaintingStyle.stroke..strokeWidth = 1.5);
    final tp = TextPainter(textDirection: TextDirection.ltr);
    for (final (i, l) in ['N', 'E', 'S', 'W'].indexed) {
      final a = i * math.pi / 2 - math.pi / 2;
      tp.text = TextSpan(text: l, style: TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: l == 'N' ? C.acc2 : C.muted));
      tp.layout();
      tp.paint(c, o + Offset(math.cos(a), math.sin(a)) * (r - 8) - Offset(tp.width / 2, tp.height / 2));
    }
    // rodyklė rodo, KUR pučia (iš dir į priešingą pusę)
    final a = (dir + 180) * math.pi / 180 - math.pi / 2, u = Offset(math.cos(a), math.sin(a));
    final tip = o + u * (r - 16), tail = o - u * (r - 16), n = Offset(-u.dy, u.dx) * 5;
    c.drawLine(tail, tip, Paint()..color = Colors.white..strokeWidth = 2.2..strokeCap = StrokeCap.round);
    c.drawPath(Path()..moveTo(tip.dx + u.dx * 4, tip.dy + u.dy * 4)..lineTo(tip.dx + n.dx - u.dx * 4, tip.dy + n.dy - u.dy * 4)
      ..lineTo(tip.dx - n.dx - u.dx * 4, tip.dy - n.dy - u.dy * 4)..close(), Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_Compass o) => o.dir != dir;
}

class _Gauge extends CustomPainter {
  final double v; // 0..1
  _Gauge(this.v);
  @override
  void paint(Canvas c, Size s) {
    final rect = Rect.fromCircle(center: s.center(Offset.zero), radius: s.shortestSide / 2 - 5);
    const start = math.pi * 0.75, sweep = math.pi * 1.5;
    c.drawArc(rect, start, sweep, false, Paint()..color = const Color(0x33FFFFFF)..style = PaintingStyle.stroke..strokeWidth = 6..strokeCap = StrokeCap.round);
    c.drawArc(rect, start, sweep * v, false, Paint()..color = C.acc..style = PaintingStyle.stroke..strokeWidth = 6..strokeCap = StrokeCap.round);
  }

  @override
  bool shouldRepaint(_Gauge o) => o.v != v;
}

class _SunArc extends CustomPainter {
  final DateTime? rise, set, now;
  _SunArc(this.rise, this.set, this.now);
  @override
  void paint(Canvas c, Size s) {
    final base = s.height - 6, rect = Rect.fromLTRB(8, 8, s.width - 8, base * 2 - 8);
    c.drawLine(Offset(0, base), Offset(s.width, base), Paint()..color = const Color(0x33FFFFFF)..strokeWidth = 1);
    c.drawArc(rect, math.pi, math.pi, false, Paint()..color = const Color(0x55FFCF5A)..style = PaintingStyle.stroke..strokeWidth = 2);
    if (rise == null || set == null || now == null) return;
    final k = (now!.difference(rise!).inMinutes / math.max(1, set!.difference(rise!).inMinutes));
    if (k < 0 || k > 1) return; // naktis – saulės nepiešiam
    final a = math.pi + math.pi * k;
    final p = rect.center + Offset(math.cos(a) * rect.width / 2, math.sin(a) * rect.height / 2);
    c.drawCircle(p, 7, Paint()..color = C.acc);
    c.drawCircle(p, 12, Paint()..color = const Color(0x44FFCF5A));
  }

  @override
  bool shouldRepaint(_SunArc o) => o.now != now;
}
