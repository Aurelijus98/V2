/// Names of every analytics event (snake_case, max 64 chars). Keep in sync
/// with `server/events/sql/views.sql`.
abstract final class AnalyticsEvents {
  static const sessionStart = 'session_start';
  static const sessionEnd = 'session_end';
  static const sessionResume = 'session_resume';
  static const consentGranted = 'consent_granted';

  /// A tap on the map or globe. Props: lat, lng (3 decimals), zoom, pitch,
  /// bearing, view (globe | map), hit (moon | globe | <map layer> | space),
  /// reacted (true when the app did something).
  static const mapTap = 'map_tap';

  /// A tap on the map where nothing was under the finger and nothing reacted.
  static const deadTap = 'dead_tap';
  static const mapLongPress = 'map_long_press';

  /// 3+ taps within 1 s in a small radius.
  static const rageTap = 'rage_tap';

  /// One per gesture: kind (pan,zoom,pitch,rotate joined by +), start/end
  /// zoom, pitch, bearing, duration_ms, view.
  static const gesture = 'gesture';

  static const buttonTap = 'button_tap';
  static const sheetOpen = 'sheet_open';
  static const sheetClose = 'sheet_close';

  static const searchFocus = 'search_focus';
  static const searchQuery = 'search_query';
  static const searchSelect = 'search_select';

  static const locationOn = 'location_on';
  static const locationOff = 'location_off';
  static const locationError = 'location_error';
  static const imageryChange = 'imagery_change';

  static const error = 'error';
  static const appLoad = 'app_load';
  static const globeFirstRender = 'globe_first_render';
}
