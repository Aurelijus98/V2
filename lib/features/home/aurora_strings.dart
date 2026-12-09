/// User-facing English copy for Aurora Globe.
abstract final class AuroraStrings {
  static const String appTitle = 'VeroMaps – Map of Hidden Places';

  // Timeline & controls
  static const String live = 'LIVE';
  static const String liveOnHint = 'Synced with real time';
  static const String liveOffHint = 'Back to real time';
  static const String playTimelapse = 'Play the 24-hour timelapse';
  static const String pauseTimelapse = 'Pause the timelapse';
  static const String changeTime = 'Change time';
  static const String collapseTime = 'Collapse the timeline';

  static const String pickDate = 'Pick a date';
  static const String loadingGlobe = 'Preparing the 3D globe…';
  static const String zoomIn = 'Zoom in';
  static const String zoomOut = 'Zoom out';
  static const String backToGlobe = 'Back to the globe';
  static const String map3d = '3D Map';
  static const String mapSatellite = 'Satellite';
  static const String switchToSatellite = 'Switch to satellite view';
  static const String switchTo3dMap = 'Switch to the 3D map';

  // Search & voice
  static const String searchHint = 'Search places…';
  static const String searchSearching = 'Searching…';
  static const String searchNoResults = 'No matches';
  static const String searchError = 'Search is unavailable right now';
  static const String voiceInput = 'Voice input';
  static const String voiceListening = 'Listening…';
  static const String voiceUnavailable = 'Voice input is not available here';
  static const String clearSearch = 'Clear search';

  // My location
  static const String myLocation = 'My location';
  static const String locating = 'Finding your position…';
  static const String stopLocation = 'Turn off my location';
  static const String locationServicesOff = 'Location services are turned off';
  static const String locationDenied = 'Location permission was denied';
  static const String locationFailed = 'Could not get your position';

  // Attribution dialog
  static const String attributionTitle = 'Map data & sources';
  static const String attributionTooltip = 'Sources & licenses';
  static const String close = 'Close';
  static const String spaceAttribution =
      'NASA Blue/Black Marble · NASA LRO (Moon) · Mapterhorn · '
      'Solar System Scope (CC BY 4.0)';
  static const String mapAttribution =
      'MapLibre Native · Esri World Imagery · © OpenStreetMap · OpenFreeMap · '
      'Overture Maps · Mapterhorn · NASA · Photon (Komoot)';
}
