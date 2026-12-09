import 'package:flutter/widgets.dart';

import '../../core/analytics/analytics.dart';

/// Reports every sheet / dialog / menu that opens or closes (modal routes),
/// whatever screen shows it. Full-screen page routes are reported as `page`.
class AnalyticsRouteObserver extends NavigatorObserver {
  static String _kind(Route<dynamic> r) {
    if (r is PopupRoute) return 'sheet';
    return 'page';
  }

  static String _id(Route<dynamic> r) =>
      r.settings.name ??
      r.runtimeType.toString().replaceAll(RegExp(r'<.*'), '');

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute == null) return; // the home route
    Analytics.instance.track(AnalyticsEvents.sheetOpen, {
      'id': _id(route),
      'kind': _kind(route),
    });
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute == null) return;
    Analytics.instance.track(AnalyticsEvents.sheetClose, {
      'id': _id(route),
      'kind': _kind(route),
    });
  }
}
