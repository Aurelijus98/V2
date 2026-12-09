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
// (aurora_shadows.js), a living water surface with sun glints and surf
// (aurora_water.js), faint depth contours (aurora_bathymetry.js) with
// monospace labels (aurora_glyphs.js), and the photo in one colour at every
// zoom (aurora_imagery.js); setSun() follows the app's sun.
(function () {
  'use strict';

  var maps = [];
  var config = {};
  var loading = null;
  var desktop = !/Mobi/.test(navigator.userAgent);
  var SHADOWS = 'aurora-shadows';
  var WATER = 'aurora-water';
  var INSTANCES = 'aurora-instances';
  var sun = null; // [azimuth, elevation, strength, tint]
  var paused = false;
  var sky = null; // the latest setSky() value

  /// The photo is shown ('satellite') or not ('vector', the default): no
  /// photo tile is fetched ahead for a map that does not show it.
  function photo() { return config.imagery === 'satellite'; }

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
  /// reach, photo requests in flight.
  var LIMITS = {
    high: { pixelRatio: 2, shadowMap: 4096, shadowRadius: 1600, images: 16, waterFps: 30 },
    mid: { pixelRatio: 2, shadowMap: 2048, shadowRadius: 1000, images: 16, waterFps: 24 },
    low: { pixelRatio: 1.5, shadowMap: 1024, shadowRadius: 700, images: 12, waterFps: 15 },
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
      if (AuroraTiles.warmInitial) {
        map.once('load', function () { AuroraTiles.warmInitial(map, config); });
      }
    }
    smoothGestures(map);
    // The sky of the app's latest moment, once the style can take it.
    map.once('load', function () { if (sky) { try { map.setSky(sky); } catch (e) { /* style sky */ } } });
    // Keep up to 24 recycled 3D-terrain RTT textures alive across brief wheel
    // pauses instead of gl.deleteTexture-ing the entire pool every 200 ms.
    try {
      var painter = map.painter;
      if (painter && typeof painter.clearRTTPool === 'function' && !painter.__auroraRtt) {
        painter.__auroraRtt = true;
        var origClear = painter.clearRTTPool;
        var keep = desktop ? 24 : 8;
        painter.clearRTTPool = function () {
          var pool = this._rttObjectRecyclePool;
          if (!pool || pool.length <= keep) return;
          while (pool.length > keep) {
            var old = pool.shift();
            if (old && old.texture && old.texture.destroy) old.texture.destroy();
          }
        };
        // Still release everything if destroyRTTResources runs.
        if (typeof painter.destroyRTTResources === 'function') {
          var origDestroy = painter.destroyRTTResources;
          painter.destroyRTTResources = function () {
            origClear.call(this);
            return origDestroy.call(this);
          };
        }
      }
    } catch (e) { /* default RTT pool */ }
    if (globalThis.AuroraGps) {
      try { AuroraGps.attach(map); } catch (e) { /* no puck */ }
    }
    if (globalThis.AuroraPin) {
      try { AuroraPin.attach(map); } catch (e) { /* no search pin */ }
    }
    try { capPitch(map); } catch (e) { /* free tilt */ }
    if (globalThis.AuroraShadows) {
      try {
        AuroraShadows.guardCamera(map, { demSource: config.demSource || 'terrain', layerId: SHADOWS });
      } catch (e) { /* MapLibre keeps its own terrain check */ }
      keepShadows(map);
    }
    if (globalThis.AuroraWater) keepWater(map);
    if (globalThis.AuroraInstances) keepInstances(map);
    if (globalThis.AuroraBathymetry) {
      try {
        AuroraBathymetry.attach(map, {
          before: function () { return config.linesBelow; },
          font: globalThis.AuroraGlyphs && AuroraGlyphs.installed ? [AuroraGlyphs.font] : ['Noto Sans Regular'],
        });
      } catch (e) { /* no depth lines */ }
    }
    if (globalThis.AuroraImagery && AuroraImagery.warmView) {
      var warmTimer = null;
      var warmSoon = function () {
        if (warmTimer) clearTimeout(warmTimer);
        warmTimer = setTimeout(function () {
          warmTimer = null;
          if (photo() && !(map.isMoving && map.isMoving())) AuroraImagery.warmView(map);
        }, 350);
      };
      map.on('movestart', function () { if (warmTimer) { clearTimeout(warmTimer); warmTimer = null; } });
      map.on('moveend', warmSoon);
      map.on('idle', warmSoon);
    }
  }

  /// Tilt follows zoom: up to the full tilt from z15, easing to flat by z8.
  /// Every camera write (gestures, wheel, flights) is clamped on its way in,
  /// so zooming out levels the view in the same frames, with no jump; zooming
  /// back in never tilts by itself. A move that still ends above the cap
  /// (a fling's tail) eases down. Mirrors MapLibreCloseupController.pitchCap.
  function pitchCap(map, zoom) {
    var t = Math.min(Math.max((zoom - 8) / 7, 0), 1);
    return map.getMaxPitch() * t * t * (3 - 2 * t);
  }

  function capPitch(map) {
    if (map.__auroraPitchCap) return;
    map.__auroraPitchCap = true;
    ['jumpTo', 'easeTo', 'flyTo'].forEach(function (name) {
      var orig = map[name];
      if (typeof orig !== 'function') return;
      map[name] = function (options) {
        if (options && typeof options === 'object') {
          var zoom = typeof options.zoom === 'number' ? options.zoom : map.getZoom();
          var pitch = typeof options.pitch === 'number' ? options.pitch : map.getPitch();
          var cap = pitchCap(map, zoom);
          if (pitch > cap + 0.01) {
            options = Object.assign({}, options, { pitch: cap });
          }
        }
        return orig.apply(this, [options].concat([].slice.call(arguments, 1)));
      };
    });
    map.on('moveend', function () {
      if (map.isMoving()) return;
      var cap = pitchCap(map, map.getZoom());
      if (map.getPitch() > cap + 0.5) map.easeTo({ pitch: cap, duration: 320 });
    });
  }
  globalThis.AuroraPitchCap = function (zoom, max) {
    return pitchCap({ getMaxPitch: function () { return max; } }, zoom);
  };

  /// Buttery hands: a longer, softer glide after a drag or flick, and a wheel
  /// that zooms a little less per notch (MapLibre eases each step itself).
  function smoothGestures(map) {
    try {
      map.dragPan.enable({
        linearity: 0.2,
        easing: function (t) { return 1 - Math.pow(1 - t, 4); },
        deceleration: 1700,
        maxSpeed: 2000,
      });
    } catch (e) { /* default inertia */ }
    try {
      map.scrollZoom.setWheelZoomRate(1 / 280);
      map.scrollZoom.setZoomRate(1 / 100);
      // Eliminate MapLibre's 40 ms `singleWheelWait` hitch on discrete Windows
      // mouse wheels (integer deltaY=100/120 fails MapLibre's 4.000244 check).
      var sz = map.scrollZoom;
      if (sz && typeof sz.wheel === 'function' && !sz.__auroraWheel) {
        sz.__auroraWheel = true;
        var origWheel = sz.wheel;
        sz.wheel = function (e) {
          if (e && !e.ctrlKey && (e.deltaMode === 1 || Math.abs(e.deltaY) >= 48)) {
            this._type = 'wheel';
            var now = globalThis.maplibregl && typeof maplibregl.now === 'function'
              ? maplibregl.now() : performance.now();
            this._lastWheelEventTime = now;
          }
          return origWheel.call(this, e);
        };
      }
    } catch (e) { /* default wheel */ }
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

  /// The water surface (aurora_water.js), under the roads and trails, put
  /// back after a style update like the shadows.
  function keepWater(map) {
    var timer = null;
    function check() {
      timer = null;
      if (map.getLayer(WATER)) return;
      if (!styleReady(map)) { timer = setTimeout(check, 250); return; }
      try {
        var layer = AuroraWater.create({ id: WATER, source: 'osm', fps: limits.waterFps });
        var below = config.linesBelow && map.getLayer(config.linesBelow) ? config.linesBelow : undefined;
        map.addLayer(layer, below);
        // Hide the custom 3D layer below z11.4 so MapLibre does not split its
        // 3D terrain Render-To-Texture into two full stacks at regional zooms.
        if (typeof map.setLayerZoomRange === 'function') map.setLayerZoomRange(WATER, 11.4, 24);
        if (sun) layer.setSun(sun[0], sun[1]);
      } catch (e) {
        console.warn('[Aurora] water off', e);
      }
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
      });
      map.addLayer(layer, map.getLayer(INSTANCES) ? INSTANCES : undefined);
      if (sun) layer.setSun(sun[0], sun[1], sun[2], sun[3]);
    } catch (e) {
      console.warn('[Aurora] shadows off', e);
    }
  }

  /// GPU-instanced 3D objects (markers, campsites, opt-in trees) drawn on top
  /// of shadows in one instanced WebGL2 draw call per archetype.
  function keepInstances(map) {
    var timer = null;
    function check() {
      timer = null;
      if (map.getLayer(INSTANCES)) return;
      if (!styleReady(map)) { timer = setTimeout(check, 250); return; }
      try {
        var layer = AuroraInstances.create({ id: INSTANCES, source: 'osm' });
        map.addLayer(layer);
        if (typeof map.setLayerZoomRange === 'function') map.setLayerZoomRange(INSTANCES, 13.5, 24);
        if (sun) layer.setSun(sun[0], sun[1]);
      } catch (e) {
        console.warn('[Aurora] instances off', e);
      }
    }
    function soon() { if (!timer) timer = setTimeout(check, 60); }
    ['load', 'style.load', 'styledata', 'idle'].forEach(function (e) { map.on(e, soon); });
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
      try {
        var water = map.getLayer(WATER);
        var w = water && water.implementation;
        if (w && w.setSun) w.setSun(azimuth, elevation);
      } catch (e) { /* no water on this map */ }
      try {
        var inst = map.getLayer(INSTANCES);
        var ins = inst && inst.implementation;
        if (ins && ins.setSun) ins.setSun(azimuth, elevation);
      } catch (e) { /* no instances on this map */ }
    });
  }

  // Dedicated off-thread Web Worker for all 3D geometry parsing/triangulation
  // (building shadows, water polygons, and instanced 3D object buffers).
  var meshWorker = null;
  var meshSeq = 0;
  var meshPending = new Map();
  function getMeshWorker() {
    if (meshWorker !== null) return meshWorker;
    if (typeof Worker === 'undefined') return (meshWorker = false);
    try {
      meshWorker = new Worker(abs('js/aurora_mesh_worker.js' + BUILD));
      meshWorker.onmessage = function (e) {
        var d = e.data;
        if (!d) return;
        var cb = meshPending.get(d.jobId);
        if (!cb) return;
        meshPending.delete(d.jobId);
        if (d.error) cb.reject(new Error(d.error));
        else cb.resolve(d);
      };
      meshWorker.onerror = function (err) {
        meshPending.forEach(function (cb) { cb.reject(err); });
        meshPending.clear();
        meshWorker = false;
      };
    } catch (e) {
      meshWorker = false;
    }
    return meshWorker;
  }
  globalThis.AuroraMeshWorker = {
    available: function () { return !!getMeshWorker(); },
    run: function (type, payload, transfers) {
      var w = getMeshWorker();
      if (!w) return Promise.reject(new Error('mesh worker unavailable'));
      var id = ++meshSeq;
      payload.type = type;
      payload.jobId = id;
      return new Promise(function (resolve, reject) {
        meshPending.set(id, { resolve: resolve, reject: reject });
        try {
          w.postMessage(payload, transfers || []);
        } catch (err) {
          meshPending.delete(id);
          reject(err);
        }
      });
    },
  };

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
      optional('js/aurora_imagery.js' + BUILD, 'AuroraImagery'),
      optional('js/aurora_water.js' + BUILD, 'AuroraWater'),
      optional('js/aurora_instances.js' + BUILD, 'AuroraInstances'),
      optional('js/aurora_bathymetry.js' + BUILD, 'AuroraBathymetry'),
      optional('js/aurora_glyphs.js' + BUILD, 'AuroraGlyphs'),
      optional('js/aurora_gps.js' + BUILD, 'AuroraGps'),
      optional('js/aurora_pin.js' + BUILD, 'AuroraPin'),
    ]).then(function (loaded) {
      var module = loaded[0];
      try {
        // Balanced worker pool + smooth per-frame GPU texture upload pacing +
        // deep zoom-pyramid cache (Google Earth style: instant zoom back out/in).
        var cores = navigator.hardwareConcurrency || 4;
        module.setWorkerCount(Math.max(2, Math.min(4, cores - 2)));
        module.setMaxParallelImageRequests(limits.images);
        if (module.config) {
          module.config.MAX_PARALLEL_IMAGE_REQUESTS_PER_FRAME = 3;
          module.config.MAX_TILE_CACHE_ZOOM_LEVELS = desktop ? 14 : 7;
        }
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
      // Monospace labels (aurora_glyphs.js).
      var glyphs = config.glyphs || null;
      if (glyphs && globalThis.AuroraGlyphs) {
        try {
          AuroraGlyphs.install();
          glyphs = AuroraGlyphs.url(glyphs);
        } catch (e) { glyphs = config.glyphs; }
      }
      // City lights over the night map, not black squares (see lightsProtocol).
      var lights = config.lights || null;
      if (lights && typeof OffscreenCanvas !== 'undefined' && typeof createImageBitmap !== 'undefined') {
        try {
          globalThis.maplibregl.addProtocol('aurora-lights', lightsProtocol);
          lights = lights.replace(/^https:\/\//, LIGHTS);
        } catch (e) { lights = config.lights; }
      }
      return { dem: dem, satellite: satellite, glyphs: glyphs, lights: lights };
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
    if (config.satellite && photo()) {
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

  /// NASA Black Marble tiles are warm lights on a dark bluish ground: that
  /// ground becomes transparent and each light keeps its colour with
  /// its brightness as alpha, so the lights glow over the night map instead
  /// of covering it with black tiles.
  var LIGHTS = 'aurora-lights://';

  /// The lights are processed in a worker (aurora_lights_worker.js): a
  /// smooth 2x upsample with a soft glow, and no pixel loop on the map's
  /// thread while zooming. Without workers or OffscreenCanvas there, the old
  /// main-thread path below stands in.
  var lightsWorker = null;
  var lightsSeq = 0;
  var lightsPending = new Map();
  function getLightsWorker() {
    if (lightsWorker !== null) return lightsWorker;
    if (typeof Worker === 'undefined' || typeof OffscreenCanvas === 'undefined') return (lightsWorker = false);
    try {
      lightsWorker = new Worker(abs('js/aurora_lights_worker.js' + BUILD));
      lightsWorker.onmessage = function (e) {
        var d = e.data || {};
        var cb = lightsPending.get(d.id);
        if (!cb) { if (d.image && d.image.close) d.image.close(); return; }
        lightsPending.delete(d.id);
        if (d.error) cb.reject(new Error(d.error));
        else cb.resolve(d.image);
      };
      lightsWorker.onerror = function (err) {
        lightsPending.forEach(function (cb) { cb.reject(err); });
        lightsPending.clear();
        lightsWorker = false;
      };
    } catch (e) {
      lightsWorker = false;
    }
    return lightsWorker;
  }

  function lightsProtocol(params, abortController) {
    var worker = getLightsWorker();
    if (!worker) return lightsProtocolMain(params, abortController);
    var url = 'https://' + params.url.slice(LIGHTS.length);
    var id = ++lightsSeq;
    var signal = abortController && abortController.signal;
    return new Promise(function (resolve, reject) {
      lightsPending.set(id, { resolve: resolve, reject: reject });
      if (signal) {
        signal.addEventListener('abort', function () {
          if (!lightsPending.has(id)) return;
          lightsPending.delete(id);
          try { worker.postMessage({ cancel: id }); } catch (e) { /* gone */ }
          reject(new DOMException('Aborted', 'AbortError'));
        });
      }
      worker.postMessage({ id: id, url: url });
    }).then(function (image) { return { data: image }; });
  }

  function lightsProtocolMain(params, abortController) {
    var url = 'https://' + params.url.slice(LIGHTS.length);
    var signal = abortController && abortController.signal;
    return fetch(url, { signal: signal }).then(function (r) {
      if (!r.ok) throw new Error('HTTP ' + r.status);
      return r.blob();
    }).then(function (blob) {
      return createImageBitmap(blob);
    }).then(function (bmp) {
      var w = bmp.width, h = bmp.height;
      var canvas = new OffscreenCanvas(w, h);
      var g = canvas.getContext('2d', { willReadFrequently: true });
      g.drawImage(bmp, 0, 0);
      if (bmp.close) bmp.close();
      var img = g.getImageData(0, 0, w, h), d = img.data;
      for (var i = 0; i < d.length; i += 4) {
        // The ground is bluish (red under ~35), the lamps warm: red alone
        // tells them apart.
        // Faint sodium-orange glow for dim lights, warm white city cores.
        var r = d[i];
        var a = (r - 30) / 225;
        if (a <= 0) { d[i + 3] = 0; continue; }
        var t = Math.min(1, Math.max(0, (r - 60) / 170));
        d[i] = 255;
        d[i + 1] = 170 + 56 * t;
        d[i + 2] = 90 + 80 * t;
        d[i + 3] = 125 * Math.pow(Math.min(1, a), 2.2);
      }
      return createImageBitmap(img, { premultiplyAlpha: 'none' });
    }).then(function (image) { return { data: image }; });
  }

  /// Sky, horizon and fog colours for the app's sun (MapLibre sky spec).
  function setSky(value) {
    sky = value || null;
    if (!sky) return;
    maps.forEach(function (map) {
      try { if (map.isStyleLoaded()) map.setSky(sky); } catch (e) { /* removed map */ }
    });
  }

  /// One paint property on every map that has the layer.
  function setPaint(layer, property, value) {
    maps.forEach(function (map) {
      try {
        if (map.getLayer(layer)) map.setPaintProperty(layer, property, value);
      } catch (e) { /* removed map */ }
    });
  }

  /// 'vector' or 'satellite' (see photo()); the water surface follows.
  function setImagery(mode) {
    config.imagery = mode === 'satellite' ? 'satellite' : 'vector';
    if (globalThis.AuroraWater && AuroraWater.setStylized) AuroraWater.setStylized(!photo());
    maps.forEach(function (map) { try { map.triggerRepaint(); } catch (e) { /* removed */ } });
  }

  globalThis.AuroraMapLibre = {
    load: load, settled: settled, prefetch: prefetch, setSun: setSun, setPaused: setPaused,
    setImagery: setImagery, setSky: setSky, setPaint: setPaint,
    get tier() { return tier; },
    get imagery() { return photo() ? 'satellite' : 'vector'; },
  };
})();
