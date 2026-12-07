// Orai: Open-Meteo (nemokamas, be rakto, CORS leidžiamas). Prognozė + oro kokybė / žiedadulkės.
// Mėnulio fazė skaičiuojama telefone.
import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

class Hour {
  final DateTime t;
  final double temp;
  final int code, rain;
  final bool day;
  const Hour(this.t, this.temp, this.code, this.rain, this.day);
}

class Day {
  final DateTime date;
  final int code, rain, uv;
  final double hi, lo, precip, wind;
  final DateTime? sunrise, sunset;
  const Day({required this.date, required this.code, required this.hi, required this.lo, required this.rain, required this.uv,
      required this.precip, required this.wind, this.sunrise, this.sunset});
}

class Weather {
  final double lat, lon;
  final DateTime now; // vietos laikas
  final double temp, feels, humidity, dew, pressure, wind, gusts, windDir, visibility, uv, clouds, precip;
  final int code;
  final bool day;
  final List<Hour> hours; // nuo dabartinės valandos, 24 val.
  final List<Day> days; // 10 dienų
  Air? air;
  Weather({required this.lat, required this.lon, required this.now, required this.temp, required this.feels, required this.humidity,
      required this.dew, required this.pressure, required this.wind, required this.gusts, required this.windDir, required this.visibility,
      required this.uv, required this.clouds, required this.precip, required this.code, required this.day, required this.hours, required this.days});
  Day get today => days.first;
}

class Air {
  final int? aqi;
  final double? pm25, pm10, ozone, no2;
  final Map<String, double> pollen; // tik Europoje
  const Air({this.aqi, this.pm25, this.pm10, this.ozone, this.no2, this.pollen = const {}});
}

double _d(dynamic v) => (v as num?)?.toDouble() ?? 0;
DateTime? _t(dynamic v) => v == null ? null : DateTime.tryParse('$v');

final _cache = <String, (DateTime, Weather)>{};

/// [lat]/[lon] apvalinami ~10 km tikslumu – tas pats rezultatas kešuojamas 15 min.
Future<Weather> fetchWeather(double lat, double lon, {bool air = false}) async {
  final la = (lat * 10).round() / 10, lo = (lon * 10).round() / 10, key = '$la,$lo';
  final hit = _cache[key];
  if (hit != null && DateTime.now().difference(hit.$1).inMinutes < 15 && (!air || hit.$2.air != null)) return hit.$2;
  final u = Uri.https('api.open-meteo.com', '/v1/forecast', {
    'latitude': '$la', 'longitude': '$lo', 'timezone': 'auto', 'forecast_days': '10',
    'current': 'temperature_2m,relative_humidity_2m,apparent_temperature,is_day,precipitation,weather_code,cloud_cover,pressure_msl,'
        'wind_speed_10m,wind_direction_10m,wind_gusts_10m,dew_point_2m,visibility,uv_index',
    'hourly': 'temperature_2m,weather_code,precipitation_probability,is_day',
    'daily': 'weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset,uv_index_max,precipitation_probability_max,'
        'precipitation_sum,wind_speed_10m_max',
  });
  final r = await http.get(u).timeout(const Duration(seconds: 12));
  if (r.statusCode != 200) throw Exception('Weather unavailable (${r.statusCode})');
  final j = jsonDecode(r.body) as Map<String, dynamic>;
  final c = j['current'] as Map<String, dynamic>, h = j['hourly'] as Map<String, dynamic>, d = j['daily'] as Map<String, dynamic>;
  final now = _t(c['time']) ?? DateTime.now();
  final ht = (h['time'] as List).map((x) => DateTime.parse('$x')).toList();
  final start = math.max(0, ht.indexWhere((x) => !x.isBefore(DateTime(now.year, now.month, now.day, now.hour))));
  List v(Map m, String k) => (m[k] as List?) ?? const [];
  final hours = <Hour>[
    for (var i = start; i < math.min(ht.length, start + 25); i++)
      Hour(ht[i], _d(v(h, 'temperature_2m')[i]), (v(h, 'weather_code')[i] as num?)?.toInt() ?? 0,
          (v(h, 'precipitation_probability')[i] as num?)?.toInt() ?? 0, v(h, 'is_day')[i] == 1),
  ];
  final dt = v(d, 'time');
  final days = <Day>[
    for (var i = 0; i < dt.length; i++)
      Day(date: DateTime.parse('${dt[i]}'), code: (v(d, 'weather_code')[i] as num?)?.toInt() ?? 0, hi: _d(v(d, 'temperature_2m_max')[i]),
          lo: _d(v(d, 'temperature_2m_min')[i]), rain: (v(d, 'precipitation_probability_max')[i] as num?)?.toInt() ?? 0,
          uv: _d(v(d, 'uv_index_max')[i]).round(), precip: _d(v(d, 'precipitation_sum')[i]), wind: _d(v(d, 'wind_speed_10m_max')[i]),
          sunrise: _t(v(d, 'sunrise')[i]), sunset: _t(v(d, 'sunset')[i])),
  ];
  final w = Weather(
    lat: la, lon: lo, now: now, temp: _d(c['temperature_2m']), feels: _d(c['apparent_temperature']), humidity: _d(c['relative_humidity_2m']),
    dew: _d(c['dew_point_2m']), pressure: _d(c['pressure_msl']), wind: _d(c['wind_speed_10m']), gusts: _d(c['wind_gusts_10m']),
    windDir: _d(c['wind_direction_10m']), visibility: _d(c['visibility']), uv: _d(c['uv_index']), clouds: _d(c['cloud_cover']),
    precip: _d(c['precipitation']), code: (c['weather_code'] as num?)?.toInt() ?? 0, day: c['is_day'] == 1, hours: hours, days: days,
  );
  if (air) w.air = await fetchAir(la, lo).catchError((_) => const Air());
  _cache[key] = (DateTime.now(), w);
  return w;
}

Future<Air> fetchAir(double lat, double lon) async {
  const pollen = ['alder', 'birch', 'grass', 'mugwort', 'olive', 'ragweed'];
  final u = Uri.https('air-quality-api.open-meteo.com', '/v1/air-quality', {
    'latitude': '$lat', 'longitude': '$lon', 'timezone': 'auto',
    'current': ['european_aqi', 'pm2_5', 'pm10', 'ozone', 'nitrogen_dioxide', for (final p in pollen) '${p}_pollen'].join(','),
  });
  final r = await http.get(u).timeout(const Duration(seconds: 12));
  if (r.statusCode != 200) return const Air();
  final c = ((jsonDecode(r.body) as Map)['current'] as Map?) ?? {};
  double? n(String k) => (c[k] as num?)?.toDouble();
  return Air(aqi: n('european_aqi')?.round(), pm25: n('pm2_5'), pm10: n('pm10'), ozone: n('ozone'), no2: n('nitrogen_dioxide'),
      pollen: {for (final p in pollen) if (n('${p}_pollen') != null) p: n('${p}_pollen')!});
}

/// WMO orų kodas → ženkliukas ir pavadinimas
(String, String) wmo(int code, {bool day = true}) => switch (code) {
      0 => (day ? '☀️' : '🌙', 'Clear'),
      1 => (day ? '🌤' : '🌙', 'Mainly clear'),
      2 => (day ? '⛅' : '☁️', 'Partly cloudy'),
      3 => ('☁️', 'Cloudy'),
      45 || 48 => ('🌫', 'Fog'),
      51 || 53 || 55 => ('🌦', 'Drizzle'),
      56 || 57 => ('🌧', 'Freezing drizzle'),
      61 => ('🌦', 'Light rain'),
      63 => ('🌧', 'Rain'),
      65 => ('🌧', 'Heavy rain'),
      66 || 67 => ('🌧', 'Freezing rain'),
      71 => ('🌨', 'Light snow'),
      73 => ('🌨', 'Snow'),
      75 => ('❄️', 'Heavy snow'),
      77 => ('🌨', 'Snow grains'),
      80 || 81 => ('🌦', 'Showers'),
      82 => ('⛈', 'Heavy showers'),
      85 || 86 => ('🌨', 'Snow showers'),
      95 => ('⛈', 'Thunderstorm'),
      96 || 99 => ('⛈', 'Thunderstorm, hail'),
      _ => ('🌡', 'Weather'),
    };

// ---- Mėnulis ----
class Moon {
  final double age, lit; // dienos nuo jaunaties, apšviesta dalis 0..1
  const Moon(this.age, this.lit);
  static const synodic = 29.530588853;
  factory Moon.at(DateTime t) {
    final ref = DateTime.utc(2000, 1, 6, 18, 14); // jaunatis
    final days = t.toUtc().difference(ref).inSeconds / 86400;
    final age = ((days % synodic) + synodic) % synodic;
    return Moon(age, (1 - math.cos(2 * math.pi * age / synodic)) / 2);
  }
  String get name => age < 1.84566 ? 'New moon' : age < 5.53699 ? 'Waxing crescent' : age < 9.22831 ? 'First quarter'
      : age < 12.91963 ? 'Waxing gibbous' : age < 16.61096 ? 'Full moon' : age < 20.30228 ? 'Waning gibbous'
      : age < 23.99361 ? 'Last quarter' : age < 27.68493 ? 'Waning crescent' : 'New moon';
  String get icon => const ['🌑', '🌒', '🌓', '🌔', '🌕', '🌖', '🌗', '🌘'][((age / synodic) * 8 + .5).floor() % 8];
  double get daysToFull { final d = synodic / 2 - age; return d >= 0 ? d : d + synodic; }
  double get daysToNew => synodic - age;
}
