// Aurora Globe: MapLibre GL JS for the maplibre Flutter package, from this
// site instead of a CDN, plus what the package does not do itself.
//
// load(config) imports the bundled MapLibre GL JS v6 and PMTiles before the
// first map, and publishes them as `maplibregl` and `pmtiles`, which the
// package's loader then uses as they are. On the way it
//  * wraps the pmtiles:// protocol the package registers, so building tiles
//    read ahead of a flight come from memory (aurora_tiles.js);
//  * notes every map the package creates, to predict the tiles it is about
//    to need (AuroraTiles.watch) and to tell Flutter whether its view has
//    finished loading (settled).
// prefetch(destination) warms the tiles of a flight's destination.
//
// Street level (web only): terrain without the building bumps of the
// surface model (aurora_terrain.js), real-time sun shadows on buildings and
// slopes, and a camera that stays out of mountains and buildings
// (aurora_shadows.js), and low-poly trees in woods and parks
// (aurora_trees.js); setSun() follows the app's sun.
(function () {
  'use strict';

  var maps = [];
  var config = {};
  var loading = null;
  var desktop = !/Mobi/.test(navigator.userAgent);
  var SHADOWS = 'aurora-shadows';
  var sun = null; // [azimuth, elevation, strength, tint]
  var paused = false;

  /// How much this device can take: 'high' (desktops), 'mid' (most
  /// phones), 'low' (phones with little memory or few cores).
  var tier = (function () {
    var ua = navigator.userAgent;
    var mobile = /Mobi|Android|iPhone|iPad/i.test(ua) ||
      (navigator.maxTouchPoints > 1 && /Macintosh/.test(ua));
    var memory = navigator.deviceMemory || (mobile ? 4 : 8);
    var cores = navigator.hardwareConcurrency || 4;
    if (!mobile) return memory <= 4 || cores <= 4 ? 'mid' : 'high';
    return memory <= 3 || cores <= 4 ? 'low' : 'mid';
  })();
  /// Per tier: drawing-buffer density cap (phones report 2.6–3.5, which
  /// costs 2–3× the pixels for little visible gain), shadow map and its
  /// reach, trees, photo requests in flight.
  var LIMITS = {
    high: { pixelRatio: 2, shadowMap: 4096, shadowRadius: 1600, trees: 9000, treeNear: 360, images: 32 },
    mid: { pixelRatio: 2, shadowMap: 2048, shadowRadius: 1000, trees: 3500, treeNear: 200, images: 20 },
    low: { pixelRatio: 1.5, shadowMap: 1024, shadowRadius: 700, trees: 1200, treeNear: 120, images: 12 },
  };
  var limits = LIMITS[tier];

  function abs(path) { return new URL(path, document.baseURI).href; }

  function script(src) {
    return new Promise(function (resolve, reject) {
      var s = document.createElement('script');
      s.src = src;
      s.async = true;
      s.onload = resolve;
      s.onerror = reject;
      document.head.appendChild(s);
    });
  }

  function stylesheet(href) {
    if (document.querySelector('link[data-aurora-maplibre]')) return;
    var link = document.createElement('link');
    link.rel = 'stylesheet';
    link.href = href;
    link.setAttribute('data-aurora-maplibre', '');
    document.head.appendChild(link);
  }

  function seen(map) {
    maps.push(map);
    if (maps.length > 4) maps.shift();
    try {
      if (window.devicePixelRatio > limits.pixelRatio) map.setPixelRatio(limits.pixelRatio);
    } catch (e) { /* full density */ }
    if (globalThis.AuroraTiles && config.watch) {
      AuroraTiles.watch(map, { sources: config.watch, desktop: desktop });
    }
    if (globalThis.AuroraShadows) {
      try {
        AuroraShadows.guardCamera(map, { demSource: config.demSource || 'terrain', layerId: SHADOWS });
      } catch (e) { /* MapLibre keeps its own terrain check */ }
      keepShadows(map);
    }
    if (config.ground) {
      try { groundChoice(map, config.ground); } catch (e) { /* drawn map everywhere */ }
    }
  }

  /// Street level: the drawn map where OpenStreetMap knows the ground, the
  /// photo where it does not (deserts, savanna, unmapped land, which were a
  /// blank sheet). Decided for the whole view at once, never patch by patch,
  /// from what the drawn layers cover on screen, and eased over ~1 s.
  /// g: {satellite, low, drawn: [ids], probe: [ids], start, full}.
  function groundChoice(map, g) {
    var k = 1, target = 1, shown = -1, at = 0, last = 0;
    function step(a, b, x) {
      var t = Math.min(1, Math.max(0, (x - a) / (b - a)));
      return t * t * (3 - 2 * t);
    }
    function measure(force) {
      var now = Date.now();
      if (!force && now - last < 500) return;
      if (!styleReady(map) || map.getZoom() < g.start - 0.3) return;
      // Only on loaded tiles: a tile on its way covers nothing yet.
      if (!map.isSourceLoaded('osm')) return;
      var layers = g.probe.filter(function (id) { return map.getLayer(id); });
      if (!layers.length) return;
      last = now;
      var canvas = map.getCanvas();
      var w = canvas.clientWidth, h = canvas.clientHeight;
      var hit = 0, n = 0;
      for (var i = 0; i < 6; i++) {
        for (var j = 0; j < 4; j++) {
          // The lower part of the screen: the sky at the top has nothing.
          var x = w * (i + 0.5) / 6, y = h * (0.35 + 0.65 * (j + 0.5) / 4);
          n++;
          if (map.queryRenderedFeatures([x, y], { layers: layers }).length) hit++;
        }
      }
      var t = step(0.3, 0.6, hit / n);
      if (Math.abs(t - target) > 0.02) {
        target = t;
        map.triggerRepaint();
      }
    }
    function opacity(id, value) {
      var layer = map.getLayer(id);
      if (!layer) return;
      var prop = layer.type === 'raster' ? 'raster-opacity'
        : layer.type === 'background' ? 'background-opacity'
        : layer.type === 'fill' ? 'fill-opacity' : null;
      if (prop) map.setPaintProperty(id, prop, value);
    }
    function apply(v) {
      shown = v;
      var s = g.start, f = g.full;
      opacity(g.satellite, ['interpolate', ['linear'], ['zoom'], 4, 0, 5.8, 1, s, 1, f, 1 - v]);
      opacity(g.low, ['interpolate', ['linear'], ['zoom'], s, 1, f, 1 - v]);
      g.drawn.forEach(function (id) {
        opacity(id, ['interpolate', ['linear'], ['zoom'], s, 0, f, v]);
      });
      // Photo tiles at street level only where the photo shows.
      var sat = map.getLayer(g.satellite);
      if (sat) map.setLayerZoomRange(g.satellite, sat.minzoom || 0, v > 0.98 ? f + 0.1 : 24);
    }
    map.on('render', function () {
      if (Math.abs(target - k) < 0.004) {
        at = 0;
        if (k !== target) { k = target; apply(k); }
        return;
      }
      var now = performance.now();
      var dt = Math.min(0.5, (now - (at || now)) / 1000);
      at = now;
      k += (target - k) * (1 - Math.exp(-dt / 0.35));
      // A handful of style updates per change, not one per frame.
      if (Math.abs(k - shown) > 0.06) apply(k);
      map.triggerRepaint();
    });
    map.on('move', function () { measure(false); });
    map.on('idle', function () { measure(true); });
    // A style update from Flutter puts the JSON values back.
    map.on('style.load', function () { shown = -1; if (k !== 1) apply(k); });
  }

  /// A style update from Flutter drops layers the style JSON does not list:
  /// put the shadow layer back whenever it is missing.
  function keepShadows(map) {
    var timer = null;
    function check() {
      timer = null;
      if (map.getLayer(SHADOWS)) return;
      if (styleReady(map)) addShadows(map);
      else timer = setTimeout(check, 250);
    }
    function soon() { if (!timer) timer = setTimeout(check, 30); }
    ['load', 'style.load', 'styledata', 'idle'].forEach(function (e) { map.on(e, soon); });
  }

  /// The style is parsed (isStyleLoaded() also waits for every tile, which
  /// at street level with live lighting may never happen).
  function styleReady(map) {
    var style = map.style;
    return style ? !!style._loaded : map.isStyleLoaded();
  }

  /// Real sun shadows on buildings, streets and slopes (WebGL2 shadow map).
  function addShadows(map) {
    try {
      if (!config.shadows || !styleReady(map) || map.getLayer(SHADOWS)) return;
      var layer = AuroraShadows.create({
        id: SHADOWS,
        source: config.shadows,
        radius: limits.shadowRadius,
        mapSize: limits.shadowMap,
        terrainExaggeration: config.terrainExaggeration || 1,
        streetExaggeration: 1,
        demSource: config.demSource || 'terrain',
        trees: config.trees || null,
        treeMax: limits.trees,
        treeNear: limits.treeNear,
      });
      map.addLayer(layer);
      if (sun) layer.setSun(sun[0], sun[1], sun[2], sun[3]);
    } catch (e) {
      console.warn('[Aurora] shadows off', e);
    }
  }

  /// Sun direction (degrees), shadow strength 0…1 and the colour a fully
  /// shaded surface is multiplied by.
  function setSun(azimuth, elevation, strength, tint) {
    sun = [azimuth, elevation, strength, tint];
    maps.forEach(function (map) {
      try {
        var layer = map.getLayer(SHADOWS);
        var impl = layer && layer.implementation;
        if (impl && impl.setSun) impl.setSun(azimuth, elevation, strength, tint);
      } catch (e) { /* no shadows on this map */ }
    });
  }

  /// A copy of the module namespace (which is frozen), so the pmtiles
  /// protocol the package registers can be wrapped; every map is noted on
  /// its first repaint request (the constructor makes one).
  // The deploy replaces the marker with the commit, so a browser never
  // mixes our scripts from two versions (an old cached one is not reused).
  var BUILD = '?v=__AURORA_BUILD__';

  function adopt(module) {
    var ns = {};
    Object.keys(module).forEach(function (k) { ns[k] = module[k]; });
    ns.addProtocol = function (name, fn) {
      if (name === 'pmtiles' && globalThis.AuroraTiles) fn = AuroraTiles.wrap(fn);
      return module.addProtocol(name, fn);
    };
    var proto = module.Map.prototype;
    if (!proto.__aurora) {
      proto.__aurora = true;
      var repaint = proto.triggerRepaint;
      proto.triggerRepaint = function () {
        if (!this.__auroraSeen) {
          this.__auroraSeen = true;
          try { seen(this); } catch (e) { /* the map works without it */ }
        }
        // Hidden behind the globe: no frames at all (the package cannot
        // pause a map on the web); the last request is kept for resume.
        if (paused) { this.__auroraDirty = true; return; }
        return repaint.apply(this, arguments);
      };
    }
    return ns;
  }

  /// Resolves once MapLibre GL JS, PMTiles and the street-level scripts are
  /// in place, with {dem}: the terrain tile URL for the style (the
  /// filtered one when aurora_terrain.js runs), or null when they could not
  /// be loaded (the package then loads its own MapLibre GL JS).
  function load(options) {
    config = options || {};
    if (loading) return loading;
    if (globalThis.maplibregl) return (loading = Promise.resolve(null));
    var base = config.base || 'vendor/';
    stylesheet(abs(base + 'maplibre-gl/maplibre-gl.css'));
    // Street-level extras: the map works without them.
    function optional(src, global) {
      return globalThis[global] ? null : script(abs(src)).catch(function () {});
    }
    loading = Promise.all([
      import(abs(base + 'maplibre-gl/maplibre-gl.mjs')),
      globalThis.pmtiles ? null : script(abs(base + 'pmtiles/pmtiles.js')),
      optional(base + 'earcut/earcut.min.js', 'earcut'),
      optional('js/aurora_terrain.js' + BUILD, 'AuroraTerrain'),
      optional('js/aurora_shadows.js' + BUILD, 'AuroraShadows'),
      optional('js/aurora_trees.js' + BUILD, 'AuroraTrees'),
      optional('js/aurora_imagery.js' + BUILD, 'AuroraImagery'),
    ]).then(function (loaded) {
      var module = loaded[0];
      try {
        // Tiles parse on more cores; more photo tiles in flight.
        var cores = navigator.hardwareConcurrency || 4;
        module.setWorkerCount(Math.max(2, Math.min(8, cores - 2)));
        module.setMaxParallelImageRequests(limits.images);
      } catch (e) { /* defaults */ }
      globalThis.maplibregl = adopt(module);
      var dem = config.dem || null;
      if (dem && globalThis.AuroraTerrain) {
        AuroraTerrain.install(dem);
        dem = AuroraTerrain.url(dem);
      }
      // One colour for the photo at every zoom (aurora_imagery.js).
      var satellite = config.satellite || null;
      if (satellite && globalThis.AuroraImagery) {
        try {
          AuroraImagery.install(satellite);
          satellite = AuroraImagery.url(satellite);
        } catch (e) { satellite = config.satellite; }
      }
      return { dem: dem, satellite: satellite };
    }).catch(function (e) {
      console.warn('[Aurora] bundled MapLibre GL JS not loaded', e);
      loading = null;
      return null;
    });
    return loading;
  }

  /// Whether the newest map has every tile of its view (true without one).
  function settled() {
    var map = maps[maps.length - 1];
    if (!map) return true;
    try { return map.areTilesLoaded(); } catch (e) { return true; }
  }

  function tileAt(lng, lat, z) {
    var n = Math.pow(2, z);
    return [
      Math.min(n - 1, Math.max(0, Math.floor(AuroraTiles.mercX(lng) * n))),
      Math.min(n - 1, Math.max(0, Math.floor(AuroraTiles.mercY(lat) * n))),
    ];
  }

  function around(template, lng, lat, z, radius) {
    var t = tileAt(lng, lat, z), n = Math.pow(2, z);
    for (var dy = -radius; dy <= radius; dy++) {
      var y = t[1] + dy;
      if (y < 0 || y >= n) continue;
      for (var dx = -radius; dx <= radius; dx++) {
        var x = ((t[0] + dx) % n + n) % n;
        AuroraTiles.warm(template.replace('{z}', z).replace('{x}', x).replace('{y}', y));
      }
    }
  }

  /// Warms the tiles of a flight's destination: photo levels the descent
  /// passes through, terrain, streets, and the buildings into memory.
  /// d: {lng, lat, overture?: 'pmtiles://…'}.
  function prefetch(d) {
    if (!globalThis.AuroraTiles || !d) return;
    var lng = d.lng, lat = d.lat;
    if (config.satellite) {
      if (globalThis.AuroraImagery) AuroraImagery.warm(lng, lat);
      for (var z = 5; z <= 13; z++) {
        around(config.satellite, lng, lat, z + 1, z >= 10 && desktop ? 2 : 1);
      }
    }
    if (config.dem) {
      for (var zd = 9; zd <= 12; zd++) around(config.dem, lng, lat, zd, 1);
    }
    var map = maps[maps.length - 1];
    var osm = map && map.getSource && map.getSource('osm');
    if (osm && osm.tiles && osm.tiles[0]) {
      for (var zs = 12; zs <= 14; zs++) around(osm.tiles[0], lng, lat, zs, 1);
    }
    if (d.overture) {
      [14, 13].slice(0, desktop ? 2 : 1).forEach(function (zb) {
        var t = tileAt(lng, lat, zb);
        for (var by = -1; by <= 1; by++) {
          for (var bx = -1; bx <= 1; bx++) AuroraTiles.prefetch(d.overture, zb, t[0] + bx, t[1] + by);
        }
      });
    }
  }

  /// Stops (true) or resumes every map's rendering. Tiles already asked for
  /// keep loading; changes made meanwhile show on resume.
  function setPaused(value) {
    var was = paused;
    paused = !!value;
    if (!was || paused) return;
    maps.forEach(function (map) {
      if (!map.__auroraDirty) return;
      map.__auroraDirty = false;
      try { map.triggerRepaint(); } catch (e) { /* removed map */ }
    });
  }

  globalThis.AuroraMapLibre = {
    load: load, settled: settled, prefetch: prefetch, setSun: setSun, setPaused: setPaused,
    get tier() { return tier; },
  };
})();
