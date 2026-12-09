/// Minimal user-agent parser for the browser / OS columns (pure, tested).
({String browser, String os, String osVersion}) parseUserAgent(String ua) {
  String browser = 'Other';
  String? bv(RegExp re) => re.firstMatch(ua)?.group(1)?.split('.').first;
  if (RegExp('HeadlessChrome').hasMatch(ua)) {
    browser = 'HeadlessChrome ${bv(RegExp(r'HeadlessChrome/([\d.]+)')) ?? ''}';
  } else if (ua.contains('Edg/')) {
    browser = 'Edge ${bv(RegExp(r'Edg/([\d.]+)')) ?? ''}';
  } else if (ua.contains('OPR/')) {
    browser = 'Opera ${bv(RegExp(r'OPR/([\d.]+)')) ?? ''}';
  } else if (ua.contains('SamsungBrowser/')) {
    browser = 'Samsung ${bv(RegExp(r'SamsungBrowser/([\d.]+)')) ?? ''}';
  } else if (ua.contains('Firefox/') || ua.contains('FxiOS/')) {
    browser = 'Firefox ${bv(RegExp(r'(?:Firefox|FxiOS)/([\d.]+)')) ?? ''}';
  } else if (ua.contains('CriOS/') || ua.contains('Chrome/')) {
    browser = 'Chrome ${bv(RegExp(r'(?:CriOS|Chrome)/([\d.]+)')) ?? ''}';
  } else if (ua.contains('Safari/') && ua.contains('Version/')) {
    browser = 'Safari ${bv(RegExp(r'Version/([\d.]+)')) ?? ''}';
  }
  String os = 'Other';
  String osVersion = '';
  final android = RegExp(r'Android ([\d.]+)').firstMatch(ua);
  final ios = RegExp(r'(?:iPhone )?OS ([\d_]+) like Mac OS X').firstMatch(ua);
  final win = RegExp(r'Windows NT ([\d.]+)').firstMatch(ua);
  final mac = RegExp(r'Mac OS X ([\d_]+)').firstMatch(ua);
  if (android != null) {
    os = 'Android';
    osVersion = android.group(1)!;
  } else if (ios != null) {
    os = 'iOS';
    osVersion = ios.group(1)!.replaceAll('_', '.');
  } else if (win != null) {
    os = 'Windows';
    osVersion = win.group(1)!;
  } else if (mac != null) {
    os = 'macOS';
    osVersion = mac.group(1)!.replaceAll('_', '.');
  } else if (ua.contains('CrOS')) {
    os = 'ChromeOS';
  } else if (ua.contains('Linux')) {
    os = 'Linux';
  }
  return (browser: browser.trim(), os: os, osVersion: osVersion);
}
