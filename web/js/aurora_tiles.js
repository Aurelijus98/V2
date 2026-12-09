// Aurora Globe: tiles fetched before the map asks for them.
//
// 1. Buildings ahead of a flight. The Overture buildings come from one
//    PMTiles archive read with HTTP range requests, which the browser cache
//    does not reliably keep. Tiles around a flight's destination are read
//    into memory while the globe is still flying, and the pmtiles://
//    protocol hands them to MapLibre when it asks (each once), so buildings
//    stand there on arrival instead of popping up afterwards.
//
// 2. Predicted tiles while the map moves (watch). From the camera's recent
//    motion the view about 0.8 s ahead is predicted, and the photo,
//    terrain, street and building tiles it will need are requested at low
//    priority, so they come from the browser cache (or memory) by the time
//    MapLibre wants them. When the map rests, the ring just outside the
//    view and the next zoom level out are fetched too: panning or zooming
//    out from a still view shows no empty tiles.
(function () {
  'use strict';

  var MAX_TILES = 48;
  var ready = new Map(); // 'pmtiles://…/z/x/y' → Promise<data | null>
  var pmtiles = null; // the pmtiles:// tile function wrap() was given

  /// MapLibre protocol function around the pmtiles:// tile function.
  function wrap(tile) {
    pmtiles = tile;
    return function (params, abort) {
      var hit = params.type !== 'json' ? ready.get(params.url) : undefined;
      if (!hit) return tile(params, abort);
      ready.delete(params.url);
      return hit.then(function (data) {
        return data ? { data: data } : tile(params, abort);
      }, function () {
        return tile(params, abort);
      });
    };
  }

  /// Starts reading tile z/x/y of [source] ('pmtiles://https://…').
  function prefetch(source, z, x, y) {
    var tile = pmtiles;
    if (!tile) return Promise.resolve(null);
    var url = source + '/' + z + '/' + x + '/' + y;
    if (ready.has(url)) return ready.get(url);
    var p = Promise.resolve(tile({ url: url, type: 'arrayBuffer' }, new AbortController()))
      .then(function (res) { return res && res.data && res.data.byteLength ? res.data : null; })
      .catch(function () { return null; });
    ready.set(url, p);
    // Unused after two minutes (the user went elsewhere): let it go.
    setTimeout(function () { if (ready.get(url) === p) ready.delete(url); }, 120000);
    while (ready.size > MAX_TILES) ready.delete(ready.keys().next().value);
    return p;
  }

  // ------------------------------------------------------------ watch

  function mercX(lng) { return (lng + 180) / 360; }
  function mercY(lat) {
    var r = Math.max(-85.05, Math.min(85.05, lat)) * Math.PI / 180;
    return (1 - Math.log(Math.tan(r) + 1 / Math.cos(r)) / Math.PI) / 2;
  }

  /// A few low-priority requests at a time, newest plan first.
  function Fetcher(limit) {
    this.limit = limit;
    this.active = 0;
    this.queue = [];
    this.done = new Set();
  }
  Fetcher.prototype.plan = function (urls) {
    var done = this.done;
    this.queue = urls.filter(function (u) { return !done.has(u); });
    this.pump();
  };
  Fetcher.prototype.pump = function () {
    var self = this;
    function finished() { self.active--; self.pump(); }
    while (this.active < this.limit && this.queue.length) {
      var url = this.queue.shift();
      if (this.done.has(url)) continue;
      if (this.done.size > 6000) this.done.clear();
      this.done.add(url);
      this.active++;
      load(url).then(finished, finished);
    }
  };

  function load(url) {
    if (url.indexOf('pmtiles://') === 0) {
      var m = /^(.*)\/(\d+)\/(\d+)\/(\d+)$/.exec(url);
      if (!m) return Promise.resolve();
      return prefetch(m[1], +m[2], +m[3], +m[4]);
    }
    // The filtered DEM (aurora_terrain.js) reads the plain https tile.
    if (url.indexOf('aurora-dem://') === 0) url = 'https://' + url.slice(13);
    // So does the colour-matched photo (aurora_imagery.js).
    if (url.indexOf('aurora-sat://') === 0) url = 'https://' + url.slice(13);
    // Same URL and mode as MapLibre's own request: it then reads the
    // browser cache instead of the network.
    return fetch(url, { credentials: 'same-origin', priority: 'low' })
      .then(function (r) { return r.ok ? r.arrayBuffer() : null; })
      .catch(function () { return null; });
  }

  /// Web-mercator rectangle the map shows (the near part when tilted).
  function viewRect(map, size) {
    var w = (size && size.w) || 800, h = (size && size.h) || 600;
    var top = map.getPitch() > 35 ? h * 0.3 : 0;
    var pts = [[0, top], [w / 2, top], [w, top], [0, h], [w, h]];
    var r = { x0: Infinity, y0: Infinity, x1: -Infinity, y1: -Infinity };
    var c = map.getCenter();
    var cx = mercX(c.lng);
    for (var i = 0; i < pts.length; i++) {
      var ll = map.unproject(pts[i]);
      if (!ll || !isFinite(ll.lng) || !isFinite(ll.lat)) continue;
      var x = mercX(ll.lng);
      x -= Math.round(x - cx); // same side of the antimeridian as the centre
      var y = mercY(ll.lat);
      if (x < r.x0) r.x0 = x;
      if (x > r.x1) r.x1 = x;
      if (y < r.y0) r.y0 = y;
      if (y > r.y1) r.y1 = y;
    }
    // Never more than a few screens: a view out to the horizon would
    // otherwise ask for a whole region.
    var span = 4 * Math.max(w, h) / (512 * Math.pow(2, map.getZoom()));
    var cy = mercY(c.lat);
    r.x0 = Math.max(r.x0, cx - span); r.x1 = Math.min(r.x1, cx + span);
    r.y0 = Math.max(r.y0, cy - span); r.y1 = Math.min(r.y1, cy + span);
    return isFinite(r.x0) && isFinite(r.y0) ? r : null;
  }

  function tileZoom(src, zoom) {
    // MapLibre's covering zoom: raster sources round, vector ones floor.
    var z = zoom + Math.log2(512 / src.tileSize);
    z = src.round ? Math.round(z) : Math.floor(z);
    return Math.min(src.maxzoom, Math.max(src.minzoom, z));
  }

  /// URLs of [src] covering rect [r] at tile zoom [z], nearest to (px, py)
  /// first; [skip] is a tile range already on screen.
  function tiles(src, r, z, px, py, cap, skip) {
    var n = Math.pow(2, z);
    var x0 = Math.floor(r.x0 * n), x1 = Math.floor(r.x1 * n);
    var y0 = Math.max(0, Math.floor(r.y0 * n)), y1 = Math.min(n - 1, Math.floor(r.y1 * n));
    var out = [];
    for (var y = y0; y <= y1; y++) {
      for (var x = x0; x <= x1; x++) {
        if (skip && skip.z === z && x >= skip.x0 && x <= skip.x1 && y >= skip.y0 && y <= skip.y1) continue;
        var dx = (x + 0.5) / n - px, dy = (y + 0.5) / n - py;
        out.push({ x: ((x % n) + n) % n, y: y, d: dx * dx + dy * dy });
      }
    }
    out.sort(function (a, b) { return a.d - b.d; });
    if (out.length > cap) out.length = cap;
    return out.map(function (t) {
      return src.template.replace('{z}', z).replace('{x}', t.x).replace('{y}', t.y);
    });
  }

  function range(r, z) {
    var n = Math.pow(2, z);
    return { z: z, x0: Math.floor(r.x0 * n), x1: Math.floor(r.x1 * n), y0: Math.floor(r.y0 * n), y1: Math.floor(r.y1 * n) };
  }

  /// Starts predicting for [map]. options.sources: [{id, template?,
  /// terrain?, minZoom?, maxZoom?, layer?, cap?, limit?}] (template overrides the source's own
  /// tile URL; terrain: the source feeds the 3D terrain, one zoom coarser).
  function watch(map, options) {
    var specs = (options && options.sources) || [];
    var desktop = !options || options.desktop !== false;
    var fetchers = specs.map(function (s) { return new Fetcher(s.limit || 3); });
    var last = null, vx = 0, vy = 0, vz = 0, timer = 0;
    var canvasSize = {
      w: (map.getCanvas && map.getCanvas().clientWidth) || 800,
      h: (map.getCanvas && map.getCanvas().clientHeight) || 600,
    };
    map.on('resize', function () {
      var cv = map.getCanvas && map.getCanvas();
      if (cv) { canvasSize.w = cv.clientWidth || canvasSize.w; canvasSize.h = cv.clientHeight || canvasSize.h; }
    });

    function resolve(spec) {
      var src = map.getSource(spec.id);
      if (!src) return null;
      var template = spec.template || (src.tiles && src.tiles[0]);
      if (!template) return null;
      var raster = src.type === 'raster' || src.type === 'raster-dem';
      return {
        template: template,
        tileSize: (src.tileSize || 512) * (spec.terrain ? 2 : 1),
        maxzoom: src.maxzoom == null ? 22 : src.maxzoom,
        minzoom: src.minzoom || 0,
        round: raster,
      };
    }

    function plan(idle) {
      var zoom = map.getZoom();
      if (zoom < 6) { last = null; return; }
      var c = map.getCenter();
      var cx = mercX(c.lng), cy = mercY(c.lat);
      var now = performance.now();
      if (idle) {
        vx = vy = vz = 0;
      } else if (last) {
        var dt = (now - last.t) / 1000;
        if (dt > 0.6) { vx = vy = vz = 0; }
        else if (dt > 0.01) {
          var a = 0.5, ddx = cx - last.x;
          ddx -= Math.round(ddx);
          vx += a * (ddx / dt - vx);
          vy += a * ((cy - last.y) / dt - vy);
          vz += a * ((zoom - last.z) / dt - vz);
        }
      }
      last = { x: cx, y: cy, z: zoom, t: now };

      var view = viewRect(map, canvasSize);
      if (!view) return;
      var lead = 0.8;
      var pz = Math.min(map.getMaxZoom(), zoom + Math.max(-1.5, Math.min(1.5, vz * lead)));
      var px = cx + vx * lead, py = cy + vy * lead;
      var s = Math.pow(2, zoom - pz);
      var ahead = {
        x0: px + (view.x0 - cx) * s, x1: px + (view.x1 - cx) * s,
        y0: py + (view.y0 - cy) * s, y1: py + (view.y1 - cy) * s,
      };
      var moving = Math.abs(vz) > 0.05 || Math.hypot(vx, vy) * 512 * Math.pow(2, zoom) > 40;
      if (!idle && !moving) return;
      // During rapid zooming, skip speculative forward prefetch so we do not
      // compete with the on-screen tiles MapLibre is decoding right now.
      if (!idle && Math.abs(vz) > 1.2) return;

      specs.forEach(function (spec, i) {
        if (spec.minZoom && zoom < spec.minZoom) return;
        if (spec.maxZoom && zoom > spec.maxZoom) return;
        if (spec.layer) {
          // Only while that layer shows at this zoom.
          var ly = map.getLayer(spec.layer);
          if (!ly || (ly.maxzoom && zoom >= ly.maxzoom)) return;
        }
        var src = resolve(spec);
        if (!src) return;
        var cap = spec.cap || (desktop ? 24 : 16);
        var z = tileZoom(src, zoom);
        var onScreen = range(view, z);
        var urls;
        if (idle) {
          // The ring around the view, then the next two coarser levels
          // the source really has (above a source's maxzoom the first
          // zoom steps out still use the same tiles, so look further):
          // zooming out of a still view finds them ready, not in squares.
          var w = (view.x1 - view.x0), h = (view.y1 - view.y0);
          var ring = { x0: view.x0 - w * 0.25, x1: view.x1 + w * 0.25, y0: view.y0 - h * 0.25, y1: view.y1 + h * 0.25 };
          urls = tiles(src, ring, z, cx, cy, cap, onScreen);
          var prev = z, levels = 0;
          for (var k = 1; k <= 5 && levels < 2; k++) {
            var zOut = tileZoom(src, zoom - k);
            if (zOut >= prev) continue;
            prev = zOut;
            levels++;
            var f = Math.pow(2, k);
            var out = { x0: cx - w * f / 2, x1: cx + w * f / 2, y0: cy - h * f / 2, y1: cy + h * f / 2 };
            urls = urls.concat(tiles(src, out, zOut, cx, cy, cap, null));
          }
        } else {
          urls = tiles(src, ahead, tileZoom(src, pz), px, py, cap, onScreen);
        }
        fetchers[i].plan(urls);
      });
    }

    map.on('move', function () {
      if (timer) return;
      timer = setTimeout(function () { timer = 0; plan(false); }, 120);
    });
    map.on('idle', function () { plan(true); });
  }

  /// Low-priority fetch of [url] into the browser cache (once).
  var fetched = new Set();
  function warm(url) {
    if (fetched.has(url)) return;
    if (fetched.size > 4000) fetched.clear();
    fetched.add(url);
    load(url);
  }

  globalThis.AuroraTiles = { wrap: wrap, prefetch: prefetch, watch: watch, warm: warm, mercX: mercX, mercY: mercY };
})();
