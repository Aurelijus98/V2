// Aurora search pin: where a searched place or address is on the street map.
//
// Two MapLibre Markers on the same coordinate, so the pin stays exactly on
// it while the map tilts, turns and zooms (terrain included):
//  * a flat one on the ground (pitch and rotation aligned with the map):
//    a soft contact shadow and a slow pulse ring;
//  * an upright one: a polished teardrop pin in the app's emerald accent
//    with a white core, a soft drop shadow and a glow.
// Plain DOM with CSS animation: no extra map frames. The pin waits hidden
// until the flight lands (drop()), then bounces in.
//
//   AuroraPin.set(lng, lat)   new place (replaces the old pin, hidden)
//   AuroraPin.drop()          the flight has landed: drop it in
//   AuroraPin.clear()         remove it
(function () {
  'use strict';

  var CSS = [
    '.aurora-pin,.aurora-pin-ground{position:relative;width:0;height:0;pointer-events:none}',
    '.aurora-pin .body{position:absolute;left:-20px;top:-56px;width:40px;height:56px;',
    'transform-origin:50% 100%;opacity:0;will-change:transform,opacity;',
    'filter:drop-shadow(0 5px 6px rgba(0,0,0,.38)) drop-shadow(0 0 9px rgba(25,204,116,.55))}',
    '.aurora-pin .body svg{display:block;width:40px;height:56px}',
    '.aurora-saved .body{transform:scale(.82)!important;animation:none!important;opacity:1!important;',
    'filter:drop-shadow(0 4px 5px rgba(0,0,0,.4))}',
    '.aurora-pin-ground>div{position:absolute;left:0;top:0;border-radius:50%;transform:translate(-50%,-50%)}',
    '.aurora-pin-ground .shadow{width:30px;height:30px;opacity:0;',
    'background:radial-gradient(circle,rgba(0,0,0,.5) 0,rgba(0,0,0,.22) 40%,rgba(0,0,0,0) 70%)}',
    '.aurora-pin-ground .ring{width:72px;height:72px;opacity:0;border:2px solid rgba(110,231,183,.9);',
    'background:radial-gradient(circle,rgba(25,204,116,.32) 0,rgba(25,204,116,.08) 55%,rgba(25,204,116,0) 70%);',
    'box-shadow:0 0 14px rgba(25,204,116,.55)}',
    '.aurora-pin.dropped .body{animation:aurora-pin-drop .95s cubic-bezier(.25,.8,.3,1) forwards}',
    '.aurora-pin-ground.dropped .shadow{animation:aurora-pin-shadow .95s ease-out forwards}',
    '.aurora-pin-ground.dropped .ring{animation:aurora-pin-pulse 2.4s cubic-bezier(.2,.7,.4,1) .75s infinite}',
    '.aurora-pin.leaving .body,.aurora-pin-ground.leaving>div{animation:none;transition:opacity .18s ease-in;opacity:0}',
    '@keyframes aurora-pin-drop{',
    '0%{transform:translateY(-90px) scale(.92);opacity:0}',
    '14%{opacity:1}',
    '46%{transform:translateY(0) scale(1.08,.88)}',
    '62%{transform:translateY(-14px) scale(.97,1.04)}',
    '78%{transform:translateY(0) scale(1.03,.97)}',
    '89%{transform:translateY(-3px) scale(1)}',
    '100%{transform:none;opacity:1}}',
    '@keyframes aurora-pin-shadow{0%{transform:translate(-50%,-50%) scale(.3);opacity:0}',
    '46%{transform:translate(-50%,-50%) scale(1.1);opacity:1}100%{transform:translate(-50%,-50%) scale(1);opacity:1}}',
    '@keyframes aurora-pin-pulse{0%{transform:translate(-50%,-50%) scale(.18);opacity:.95}',
    '70%{opacity:.25}100%{transform:translate(-50%,-50%) scale(1);opacity:0}}',
    '@media (prefers-reduced-motion:reduce){.aurora-pin.dropped .body{animation:none;opacity:1}',
    '.aurora-pin-ground.dropped .shadow{animation:none;opacity:1}.aurora-pin-ground.dropped .ring{animation:none}}',
  ].join('');

  /// A teardrop pin, 40 x 56, tip at the bottom centre. [inner] is drawn in
  /// the white core (a dot, or a small car).
  function svg(key, light, mid, deep, inner) {
    return '<svg viewBox="0 0 40 56" xmlns="http://www.w3.org/2000/svg" aria-hidden="true">' +
      '<defs>' +
      '<linearGradient id="apg-' + key + '" x1="0" y1="0" x2="0.35" y2="1">' +
      '<stop offset="0" stop-color="' + light + '"/><stop offset=".55" stop-color="' + mid + '"/>' +
      '<stop offset="1" stop-color="' + deep + '"/></linearGradient>' +
      '<radialGradient id="aph-' + key + '" cx=".32" cy=".24" r=".55">' +
      '<stop offset="0" stop-color="#fff" stop-opacity=".55"/><stop offset="1" stop-color="#fff" stop-opacity="0"/>' +
      '</radialGradient></defs>' +
      '<path d="M20 55C20 55 3 34.5 3 20.5A17 17 0 0 1 37 20.5C37 34.5 20 55 20 55Z" ' +
      'fill="url(#apg-' + key + ')" stroke="#fff" stroke-opacity=".92" stroke-width="2.2"/>' +
      '<path d="M20 52C20 52 5 33.5 5 20.5A15 15 0 0 1 35 20.5" fill="url(#aph-' + key + ')"/>' +
      '<circle cx="20" cy="20.5" r="' + (inner ? 8.6 : 6.6) + '" fill="#fff"/>' +
      (inner || '<circle cx="20" cy="20.5" r="3.1" fill="' + deep + '"/>') +
      '</svg>';
  }

  var SVG = svg('search', '#5BF0A8', '#19CC74', '#0B8F50');
  var KINDS = {
    pin: svg('pin', '#D6BCFF', '#9C6BFF', '#5E35B1'),
    car: svg('car', '#9CCBFF', '#3D8BFF', '#1557C0',
      // A small car seen from the side.
      '<path d="M13.2 23.6v-2.4l1.6-4.1c.3-.7.9-1.1 1.6-1.1h7.2c.7 0 1.3.4 1.6 1.1l1.6 4.1v2.4' +
      'c0 .5-.4.9-.9.9h-.9a1.3 1.3 0 0 1-2.6 0h-5.8a1.3 1.3 0 0 1-2.6 0h-.9c-.5 0-.9-.4-.9-.9Z' +
      'M15.4 20.6h9.2l-1.1-2.9c-.1-.2-.3-.3-.5-.3h-6c-.2 0-.4.1-.5.3Z" fill="#1557C0"/>'),
  };

  var map = null;
  var pin = null, ground = null;      // Markers
  var pinEl = null, groundEl = null;  // their elements
  var at = null;                      // [lng, lat] or null
  var dropped = false;
  var dropTimer = 0;
  var clearTimer = 0;

  function style() {
    if (document.getElementById('aurora-pin-css')) return;
    var s = document.createElement('style');
    s.id = 'aurora-pin-css';
    s.textContent = CSS;
    document.head.appendChild(s);
  }

  function build() {
    style();
    groundEl = document.createElement('div');
    groundEl.className = 'aurora-pin-ground';
    groundEl.innerHTML = '<div class="ring"></div><div class="shadow"></div>';
    pinEl = document.createElement('div');
    pinEl.className = 'aurora-pin';
    pinEl.innerHTML = '<div class="body">' + SVG + '</div>';
    ground = new maplibregl.Marker({
      element: groundEl, anchor: 'center', pitchAlignment: 'map', rotationAlignment: 'map',
    });
    pin = new maplibregl.Marker({
      element: pinEl, anchor: 'center', pitchAlignment: 'viewport', rotationAlignment: 'viewport',
    });
  }

  function restartAnimations() {
    [pinEl, groundEl].forEach(function (el) {
      el.classList.remove('dropped', 'leaving');
      void el.offsetWidth; // restart the CSS animation
      if (dropped) el.classList.add('dropped');
    });
  }

  function place() {
    if (!map || !at || !globalThis.maplibregl) return;
    if (!pin) build();
    ground.setLngLat(at);
    pin.setLngLat(at);
    if (!ground._map) ground.addTo(map);
    if (!pin._map) pin.addTo(map);
  }

  function attach(next) {
    if (map === next) return;
    if (pin) { pin.remove(); ground.remove(); }
    map = next;
    if (at) { place(); restartAnimations(); }
    saved.forEach(function (s) { s.marker.remove(); });
    placeSaved();
  }

  function set(lng, lat) {
    if (!isFinite(lng) || !isFinite(lat)) return;
    clearTimeout(dropTimer);
    clearTimeout(clearTimer);
    at = [lng, lat];
    dropped = false;
    place();
    if (pinEl) restartAnimations();
    // Safety net: drop even if the landing is never reported.
    dropTimer = setTimeout(drop, 9000);
  }

  function drop() {
    clearTimeout(dropTimer);
    if (!at || dropped) return;
    dropped = true;
    place();
    if (pinEl) restartAnimations();
  }

  function clear() {
    clearTimeout(dropTimer);
    clearTimeout(clearTimer);
    at = null;
    dropped = false;
    if (!pin) return;
    var p = pin, g = ground, pe = pinEl, ge = groundEl;
    pe.classList.add('leaving');
    ge.classList.add('leaving');
    clearTimer = setTimeout(function () {
      clearTimer = 0;
      if (at) return; // a new search took the pin meanwhile
      p.remove();
      g.remove();
      pe.classList.remove('leaving', 'dropped');
      ge.classList.remove('leaving', 'dropped');
    }, 180);
  }

  // ------------------------------------------------ the user's own places
  var saved = new Map(); // id -> {marker, kind, lng, lat}
  var savedList = [];

  function savedElement(kind) {
    style();
    var el = document.createElement('div');
    el.className = 'aurora-pin aurora-saved dropped';
    el.innerHTML = '<div class="body">' + (KINDS[kind] || KINDS.pin) + '</div>';
    return el;
  }

  function placeSaved() {
    if (!map || !globalThis.maplibregl) return;
    var keep = new Set();
    savedList.forEach(function (p) {
      if (!p || !isFinite(p.lng) || !isFinite(p.lat)) return;
      var id = String(p.id);
      keep.add(id);
      var s = saved.get(id);
      if (!s || s.kind !== p.kind) {
        if (s) s.marker.remove();
        s = {
          kind: p.kind,
          marker: new maplibregl.Marker({
            element: savedElement(p.kind), anchor: 'center',
            pitchAlignment: 'viewport', rotationAlignment: 'viewport',
          }),
        };
        saved.set(id, s);
      }
      s.marker.setLngLat([p.lng, p.lat]);
      if (s.marker._map !== map) s.marker.addTo(map);
    });
    saved.forEach(function (s, id) {
      if (!keep.has(id)) { s.marker.remove(); saved.delete(id); }
    });
  }

  /// The user's pins and parked car: [{id, kind: 'pin'|'car', lng, lat}].
  function setSaved(list) {
    savedList = Array.isArray(list) ? list : [];
    placeSaved();
  }

  globalThis.AuroraPin = {
    setSaved: setSaved,
    get saved() { return savedList.slice(); },
    attach: attach,
    set: set,
    drop: drop,
    clear: clear,
    get position() { return at ? at.slice() : null; },
    get dropped() { return dropped; },
    // Read-only street-map camera, for checks.
    get camera() {
      if (!map) return null;
      var c = map.getCenter();
      return { pitch: map.getPitch(), zoom: map.getZoom(), bearing: map.getBearing(), lng: c.lng, lat: c.lat };
    },
  };
})();
