// Aurora GPS: the user's puck and Follow Mode for the street map.
//
// The puck is a MapLibre Marker laid flat on the ground (pitch and rotation
// aligned with the map): an accuracy circle sized in metres, a breathing
// glow, a dot and a heading cone. It is plain DOM with CSS animation, so it
// costs the map no extra frames. Fixes glide from one to the next.
//
// Follow Mode keeps the camera on the puck (and turns the map to the
// heading when asked). Dragging the map lets go; recenter() takes it back.
//
//   AuroraGps.set(lng, lat, accuracyMetres, headingDegrees|NaN)
//   AuroraGps.clear()
//   AuroraGps.follow(on, withHeading)
//   AuroraGps.recenter()
//   AuroraGps.onFollow(callback(following))
(function () {
  'use strict';

  var CSS = [
    '.aurora-puck{position:relative;width:0;height:0;pointer-events:none}',
    '.aurora-puck>div{position:absolute;left:0;top:0;transform:translate(-50%,-50%);border-radius:50%}',
    '.aurora-puck .acc{background:rgba(64,156,255,.13);border:1px solid rgba(96,170,255,.5);',
    'transition:width .4s ease-out,height .4s ease-out}',
    '.aurora-puck .halo{width:46px;height:46px;',
    'background:radial-gradient(circle,rgba(56,148,255,.55) 0,rgba(56,148,255,.18) 45%,rgba(56,148,255,0) 70%);',
    'animation:aurora-breathe 2.6s ease-in-out infinite}',
    '.aurora-puck .cone{width:84px;height:84px;border-radius:0;transform:translate(-50%,-100%);',
    'transform-origin:50% 100%;',
    'background:radial-gradient(circle at 50% 100%,rgba(70,160,255,.62) 0,rgba(70,160,255,.25) 42%,rgba(70,160,255,0) 70%);',
    'clip-path:polygon(50% 100%,14% 0,86% 0);display:none}',
    '.aurora-puck.heading .cone{display:block}',
    '.aurora-puck .dot{width:15px;height:15px;background:#2f8cff;border:3px solid #fff;',
    'box-shadow:0 0 0 1px rgba(0,0,0,.18),0 2px 6px rgba(0,0,0,.45),0 0 14px rgba(47,140,255,.9)}',
    '@keyframes aurora-breathe{0%,100%{transform:translate(-50%,-50%) scale(.78);opacity:.95}',
    '50%{transform:translate(-50%,-50%) scale(1.3);opacity:.45}}',
  ].join('');

  var EARTH = 40075016.686;

  var map = null;
  var marker = null;
  var el = null, acc = null;
  var fix = null;        // newest fix {lng, lat, accuracy, heading}
  var shown = null;      // where the puck is drawn now {lng, lat, heading}
  var from = null, start = 0, span = 0;
  var raf = 0;
  var following = false, withHeading = false;
  var busy = false;
  var easingUntil = 0;
  var listeners = [];

  function style() {
    if (document.getElementById('aurora-gps-css')) return;
    var s = document.createElement('style');
    s.id = 'aurora-gps-css';
    s.textContent = CSS;
    document.head.appendChild(s);
  }

  function build() {
    style();
    el = document.createElement('div');
    el.className = 'aurora-puck';
    acc = document.createElement('div');
    acc.className = 'acc';
    var halo = document.createElement('div');
    halo.className = 'halo';
    var cone = document.createElement('div');
    cone.className = 'cone';
    var dot = document.createElement('div');
    dot.className = 'dot';
    el.appendChild(acc);
    el.appendChild(halo);
    el.appendChild(cone);
    el.appendChild(dot);
  }

  function notify() {
    listeners.forEach(function (cb) { try { cb(following); } catch (e) { /* listener gone */ } });
  }

  function setFollowing(on) {
    if (following === on) return;
    following = on;
    notify();
  }

  /// Accuracy circle in screen pixels at the current zoom.
  function sizeAccuracy() {
    if (!map || !acc || !shown || !fix) return;
    var mpp = EARTH * Math.cos(shown.lat * Math.PI / 180) / (512 * Math.pow(2, map.getZoom()));
    var px = Math.max(0, Math.min(4000, 2 * fix.accuracy / mpp));
    acc.style.width = px + 'px';
    acc.style.height = px + 'px';
    acc.style.display = px > 18 ? 'block' : 'none';
  }

  function angleLerp(a, b, t) {
    var d = ((b - a + 540) % 360) - 180;
    return a + d * t;
  }

  function draw() {
    if (!marker || !shown) return;
    marker.setLngLat([shown.lng, shown.lat]);
    var hasHeading = shown.heading !== null && isFinite(shown.heading);
    el.classList.toggle('heading', hasHeading);
    if (hasHeading) marker.setRotation(shown.heading);
    sizeAccuracy();
    if (following && !busy && map && !map.isMoving() && performance.now() > easingUntil) {
      var camera = { center: [shown.lng, shown.lat] };
      if (withHeading && hasHeading) camera.bearing = shown.heading;
      try { map.jumpTo(camera); } catch (e) { /* map gone */ }
    }
  }

  function tick() {
    raf = 0;
    if (!fix || !from) return;
    var t = span > 0 ? Math.min(1, (performance.now() - start) / span) : 1;
    var e = 1 - Math.pow(1 - t, 3);
    shown = {
      lng: from.lng + (fix.lng - from.lng) * e,
      lat: from.lat + (fix.lat - from.lat) * e,
      heading: fix.heading === null ? null
        : from.heading === null ? fix.heading : angleLerp(from.heading, fix.heading, e),
    };
    draw();
    if (t < 1) raf = requestAnimationFrame(tick);
  }

  function ensureMarker() {
    if (!map || !globalThis.maplibregl) return;
    if (!el) build();
    if (!marker) {
      marker = new maplibregl.Marker({
        element: el,
        pitchAlignment: 'map',
        rotationAlignment: 'map',
        anchor: 'center',
      });
    }
    if (shown && !marker._map) marker.setLngLat([shown.lng, shown.lat]).addTo(map);
  }

  function attach(next) {
    if (map === next) return;
    if (marker) marker.remove();
    map = next;
    map.on('zoom', sizeAccuracy);
    // A drag (not a jump or flight of ours) lets Follow Mode go.
    map.on('dragstart', function (e) {
      if (e && e.originalEvent) setFollowing(false);
    });
    map.on('rotatestart', function (e) {
      if (e && e.originalEvent && withHeading) withHeading = false;
    });
    ensureMarker();
    if (shown) draw();
  }

  /// A new fix. heading: degrees from north, or NaN / null when unknown.
  function set(lng, lat, accuracy, heading) {
    if (!isFinite(lng) || !isFinite(lat)) return;
    var h = heading === null || heading === undefined || !isFinite(heading) ? null : ((heading % 360) + 360) % 360;
    var now = performance.now();
    var prevAt = fix ? fix.at : now;
    fix = { lng: lng, lat: lat, accuracy: Math.max(0, accuracy || 0), heading: h, at: now };
    from = shown ? { lng: shown.lng, lat: shown.lat, heading: shown.heading } : { lng: lng, lat: lat, heading: h };
    // Glide over most of the time between fixes (at most 1.2 s).
    span = Math.max(150, Math.min(1200, (now - prevAt) * 0.9));
    start = now;
    if (!shown) shown = { lng: lng, lat: lat, heading: h };
    ensureMarker();
    if (!raf) raf = requestAnimationFrame(tick);
  }

  function clear() {
    fix = null;
    shown = null;
    from = null;
    if (marker) marker.remove();
    setFollowing(false);
  }

  function follow(on, heading) {
    withHeading = !!heading;
    setFollowing(!!on && !!fix);
    ensureMarker();
  }

  /// Suspends automatic Follow Mode camera jumps while a programmatic flight
  /// (flyTo / handover) is running so jumpTo never aborts flyTo mid-descent.
  function setBusy(value) {
    busy = !!value;
  }

  /// Back on the user: Follow Mode on, and a smooth glide to the puck
  /// (closer and tilted if the view is far or flat).
  function recenter() {
    if (!map || !fix) return false;
    var at = shown || fix;
    var camera = {
      center: [at.lng, at.lat],
      zoom: Math.max(map.getZoom(), 16),
      pitch: Math.max(map.getPitch(), 45),
      duration: 1100,
      easing: function (t) { return 1 - Math.pow(1 - t, 5); },
    };
    if (withHeading && at.heading !== null) camera.bearing = at.heading;
    easingUntil = performance.now() + camera.duration;
    setFollowing(true);
    try { map.easeTo(camera); } catch (e) { return false; }
    return true;
  }

  function onFollow(cb) {
    if (typeof cb === 'function') listeners.push(cb);
  }

  globalThis.AuroraGps = {
    attach: attach,
    set: set,
    clear: clear,
    follow: follow,
    setBusy: setBusy,
    recenter: recenter,
    onFollow: onFollow,
    get following() { return following; },
    get position() { return shown ? [shown.lng, shown.lat] : null; },
  };
})();
