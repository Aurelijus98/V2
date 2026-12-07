// Tie patys formatai kaip svetainėje (ago, atstumai, koordinatės, Vikipedijos tarimo skliaustų valymas)
import 'dart:math' as math;

String ago(String iso) {
  final d = DateTime.tryParse(iso);
  if (d == null) return '';
  final s = DateTime.now().difference(d).inSeconds;
  if (s < 60) return 'now';
  if (s < 3600) return '${s ~/ 60}m';
  if (s < 86400) return '${s ~/ 3600}h';
  if (s < 86400 * 30) return '${s ~/ 86400}d';
  return d.toUtc().toIso8601String().substring(0, 10);
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
String fmtWhen(String iso) {
  final d = DateTime.tryParse(iso);
  if (d == null) return '';
  if (DateTime.now().difference(d).inDays < 30) { final a = ago(iso); return a == 'now' ? 'just now' : '$a ago'; }
  return '${_months[d.month - 1]} ${d.year}';
}

String fmtNum(int n) => n.abs() >= 10000 ? '${(n / 1000).toStringAsFixed(0)}k' : n.abs() >= 1000 ? '${(n / 1000).toStringAsFixed(1)}k' : '$n';
String fmtDist(double? m) => m == null ? '' : m < 1000 ? '${m.round()} m' : m < 100000 ? '${(m / 1000).toStringAsFixed(1)} km' : '${(m / 1000).round()} km';
String fmtCoord(double lat, double lon) =>
    '${lat.abs().toStringAsFixed(4)}° ${lat >= 0 ? 'N' : 'S'}, ${lon.abs().toStringAsFixed(4)}° ${lon >= 0 ? 'E' : 'W'}';

/// Fotografavimo data + vietinis Saulės laikas (kaip svetainėje)
String fmtTaken(String iso, double lon) {
  final d = DateTime.tryParse(iso)?.toUtc();
  if (d == null) return '';
  final solar = d.add(Duration(milliseconds: (lon / 15 * 3600e3).round()));
  return '${d.toIso8601String().substring(0, 10)} ${solar.toIso8601String().substring(11, 16)}';
}

String sourceName(String u) {
  final h = Uri.tryParse(u)?.host.replaceFirst(RegExp(r'^www\.'), '') ?? '';
  return RegExp('wikimedia|wikipedia').hasMatch(h) ? 'Wikimedia Commons' : h;
}

// Vikipedijos tarimo skliaustai („( KOL-ə-SEE-əm; Italian: Colosseo [kolosˈsɛːo])“) – skaitytojui tik triukšmas
final _ipa = RegExp(r'\s*\((?=[^()]*[ˈˌəɛɔʊʃʒθðŋɪæɑːɐʁ])[^()]*\)');
String tidy(String t) => t.replaceAll(_ipa, '').replaceAll(RegExp(r'[ \t]{2,}'), ' ').replaceAllMapped(RegExp(r' ([,.;:])'), (m) => m[1]!).trim();

double haversine(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371e3, rad = math.pi / 180;
  final dLat = (lat2 - lat1) * rad, dLon = (lon2 - lon1) * rad;
  final a = math.pow(math.sin(dLat / 2), 2) + math.cos(lat1 * rad) * math.cos(lat2 * rad) * math.pow(math.sin(dLon / 2), 2);
  return 2 * r * math.asin(math.sqrt(a));
}
