// Aurora Globe: view-cone predictive chunk streaming (Minecraft / Unreal style).
//
// Only streams what you are actually looking at or moving toward — never a
// massive 360-degree tile flood behind the camera:
//  1. Overture 3D buildings (pmtiles://): pre-read into RAM for the tight
//     view-cone starting at z11, so buildings are already standing when you
//     descend to street level (0 ms handoff, zero pop-in).
//  2. Filtered DEM (aurora-dem://) & z9–11 colour-matched satellite
//     (aurora-sat://): pre-decoded in background workers into bounded ready
//     caches for the exact 4–6 tiles under your cursor / view centre.
//  3. Cursor-aware focus: on PC, zooming aims at the mouse cursor, so the
//     next zoom-in levels (z+1, z+2) warm right under the cursor as well as
//     the screen centre, plus the immediate z-1 parent tiles for instant zoom-out.
(function () {
  'use strict';

  var MAX_TILES = 144;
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
    var next = [];
    var seen = new Set();
    for (var i = 0; i < urls.length; i++) {
      var u = urls[i];
      if (!done.has(u) && !seen.has(u)) {
        seen.add(u);
        next.push(u);
      }
    }
    this.queue = next;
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
      var mp = /^(.*)\/(\d+)\/(\d+)\/(\d+)$/.exec(url);
      if (!mp) return Promise.resolve();
      return prefetch(mp[1], +mp[2], +mp[3], +mp[4]);
    }
    // Pre-decode & pre-filter DEM tiles in the worker pool (0 ms handoff).
    if (url.indexOf('aurora-dem://') === 0) {
      var md = /\/(\d+)\/(\d+)\/(\d+)\.[a-z]+(\?|$)/.exec(url);
      if (md && globalThis.AuroraTerrain && AuroraTerrain.warm) {
        return AuroraTerrain.warm(+md[1], +md[2], +md[3]);
      }
      url = 'https://' + url.slice(13);
    }
    // Pre-calibrate & pre-correct z9–11 satellite tiles in the worker pool.
    if (url.indexOf('aurora-sat://') === 0) {
      var ms = /\/tile\/(\d+)\/(\d+)\/(\d+)/.exec(url);
      if (ms && +ms[1] >= 9 && +ms[1] <= 11 && globalThis.AuroraImagery && AuroraImagery.warmTile) {
        return AuroraImagery.warmTile(+ms[1], +ms[3], +ms[2]);
      }
      url = 'https://' + url.slice(13);
    }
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
      x -= Math.round(x - cx);
      var y = mercY(ll.lat);
      if (x < r.x0) r.x0 = x;
      if (x > r.x1) r.x1 = x;
      if (y < r.y0) r.y0 = y;
      if (y > r.y1) r.y1 = y;
    }
    var span = 3 * Math.max(w, h) / (512 * Math.pow(2, map.getZoom()));
    var cy = mercY(c.lat);
    r.x0 = Math.max(r.x0, cx - span); r.x1 = Math.min(r.x1, cx + span);
    r.y0 = Math.max(r.y0, cy - span); r.y1 = Math.min(r.y1, cy + span);
    return isFinite(r.x0) && isFinite(r.y0) ? r : null;
  }

  function tileZoom(src, zoom) {
    var z = zoom + Math.log2(512 / src.tileSize);
    z = src.round ? Math.round(z) : Math.floor(z);
    return Math.min(src.maxzoom, Math.max(src.minzoom, z));
  }

  /// URLs of [src] covering rect [r] at tile zoom [z], prioritized toward the
  /// predicted focus (px, py) and (when moving) along heading unit vector
  /// (ux, uy); [skip] is a tile range already on screen.
  function tiles(src, r, z, px, py, cap, skip, ux, uy) {
    var n = Math.pow(2, z);
    var x0 = Math.floor(r.x0 * n), x1 = Math.floor(r.x1 * n);
    var y0 = Math.max(0, Math.floor(r.y0 * n)), y1 = Math.min(n - 1, Math.floor(r.y1 * n));
    var hasDir = ux !== undefined && uy !== undefined && (ux !== 0 || uy !== 0);
    var out = [];
    for (var y = y0; y <= y1; y++) {
      for (var x = x0; x <= x1; x++) {
        if (skip && skip.z === z && x >= skip.x0 && x <= skip.x1 && y >= skip.y0 && y <= skip.y1) continue;
        var dx = (x + 0.5) / n - px, dy = (y + 0.5) / n - py;
        var d2 = dx * dx + dy * dy;
        // Slightly favour tiles directly aligned with the camera's travel heading.
        var score = hasDir ? d2 * (1.0 - 0.35 * ((dx * ux + dy * uy) / (Math.sqrt(d2) + 1e-9))) : d2;
        out.push({ x: ((x % n) + n) % n, y: y, d: score });
      }
    }
    out.sort(function (a, b) { return a.d - b.d; });
    if (out.length > cap) out.length = cap;
    return out.map(function (t) {
      return src.template.replace('{z}', z).replace('{x}', t.x).replace('{y}', t.y);
    });
  }

  /// Tight focus chunk around Mercator point (px, py) at tile zoom [z].
  function focusTiles(src, px, py, z, halfTiles, cap) {
    var n = Math.pow(2, z);
    var span = halfTiles / n;
    var r = {
      x0: px - span, x1: px + span,
      y0: Math.max(0, py - span), y1: Math.min(1, py + span),
    };
    return tiles(src, r, z, px, py, cap, null);
  }

  function range(r, z) {
    var n = Math.pow(2, z);
    return { z: z, x0: Math.floor(r.x0 * n), x1: Math.floor(r.x1 * n), y0: Math.floor(r.y0 * n), y1: Math.floor(r.y1 * n) };
  }

  /// Starts view-cone predictive chunk streaming for [map].
  function watch(map, options) {
    var specs = (options && options.sources) || [];
    var desktop = !options || options.desktop !== false;
    var fetchers = specs.map(function (s) { return new Fetcher(s.limit || 2); });
    var last = null, vx = 0, vy = 0, vz = 0, timer = 0;
    var cursor = null; // { x, y, t } in canvas pixels
    var canvas = map.getCanvas && map.getCanvas();
    var canvasSize = {
      w: (canvas && canvas.clientWidth) || 800,
      h: (canvas && canvas.clientHeight) || 600,
    };
    map.on('resize', function () {
      var cv = map.getCanvas && map.getCanvas();
      if (cv) { canvasSize.w = cv.clientWidth || canvasSize.w; canvasSize.h = cv.clientHeight || canvasSize.h; }
    });
    if (desktop && canvas && canvas.addEventListener) {
      canvas.addEventListener('pointermove', function (e) {
        cursor = { x: e.offsetX, y: e.offsetY, t: performance.now() };
      }, { passive: true });
    }

    function focusMercator(cx, cy) {
      if (cursor && performance.now() - cursor.t < 4000) {
        try {
          var ll = map.unproject([cursor.x, cursor.y]);
          if (ll && isFinite(ll.lng) && isFinite(ll.lat)) {
            var fx = mercX(ll.lng);
            fx -= Math.round(fx - cx);
            var fy = mercY(ll.lat);
            // Clamp cursor focus near the viewport so horizon hovers don't wander.
            if (Math.hypot(fx - cx, fy - cy) < 0.25) return [fx, fy];
          }
        } catch (e) { /* fallback to centre */ }
      }
      return [cx, cy];
    }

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

    function sampleMotion() {
      var zoom = map.getZoom();
      if (zoom < 3.5) { last = null; vx = vy = vz = 0; return; }
      var c = map.getCenter();
      var cx = mercX(c.lng), cy = mercY(c.lat);
      var now = performance.now();
      if (last) {
        var dt = (now - last.t) / 1000;
        if (dt > 0.55) {
          vx = vy = vz = 0;
        } else if (dt > 0.008) {
          var a = 0.55, ddx = cx - last.x;
          ddx -= Math.round(ddx);
          vx += a * (ddx / dt - vx);
          vy += a * ((cy - last.y) / dt - vy);
          vz += a * ((zoom - last.z) / dt - vz);
        }
      }
      last = { x: cx, y: cy, z: zoom, t: now };
    }

    function shiftedRect(view, cx, cy, dx, dy, scaleFactor) {
      var px = cx + dx, py = cy + dy;
      return {
        x0: px + (view.x0 - cx) * scaleFactor,
        x1: px + (view.x1 - cx) * scaleFactor,
        y0: py + (view.y0 - cy) * scaleFactor,
        y1: py + (view.y1 - cy) * scaleFactor,
      };
    }

    function plan(idle) {
      var zoom = map.getZoom();
      if (zoom < 3.5) { last = null; return; }
      var c = map.getCenter();
      var cx = mercX(c.lng), cy = mercY(c.lat);
      if (idle) {
        vx = vy = vz = 0;
        last = { x: cx, y: cy, z: zoom, t: performance.now() };
      }

      var view = viewRect(map, canvasSize);
      if (!view) return;
      var worldPx = 512 * Math.pow(2, zoom);
      var panSpeedPx = Math.hypot(vx, vy) * worldPx;
      var moving = Math.abs(vz) > 0.04 || panSpeedPx > 28;
      if (!idle && !moving) return;

      var focus = focusMercator(cx, cy);
      var fx = focus[0], fy = focus[1];
      var speed = Math.hypot(vx, vy);
      var ux = speed > 1e-9 ? vx / speed : 0;
      var uy = speed > 1e-9 ? vy / speed : 0;

      // Pre-warm colour calibration cells right ahead of cursor/flight path.
      if (globalThis.AuroraImagery && zoom >= 4.0 && zoom <= 11.5 &&
          globalThis.AuroraMapLibre && AuroraMapLibre.imagery === 'satellite') {
        var warmX = fx + vx * 0.45, warmY = Math.max(0.01, Math.min(0.99, fy + vy * 0.45));
        var flng = ((warmX * 360 - 180) + 540) % 360 - 180;
        var flat = Math.atan(Math.sinh(Math.PI * (1 - 2 * warmY))) * 180 / Math.PI;
        AuroraImagery.warm(flng, flat);
      }

      // Dual-horizon predictive lookahead: near band (0.45 s) enters viewport
      // next, far band (1.05 s) keeps continuous flights pre-cached ahead.
      var nearLead = 0.45;
      var farLead = 1.05;
      var pzNear = Math.min(map.getMaxZoom(), Math.max(3.5, zoom + Math.max(-1.0, Math.min(1.4, vz * nearLead))));
      var pzFar = Math.min(map.getMaxZoom(), Math.max(3.5, zoom + Math.max(-1.5, Math.min(2.0, vz * farLead))));
      var nearRect = shiftedRect(view, cx, cy, vx * nearLead, vy * nearLead, Math.pow(2, zoom - pzNear));
      var farRect = shiftedRect(view, cx, cy, vx * farLead, vy * farLead, Math.pow(2, zoom - pzFar));
      var nearPx = cx + vx * nearLead, nearPy = cy + vy * nearLead;
      var farPx = cx + vx * farLead, farPy = cy + vy * farLead;

      specs.forEach(function (spec, i) {
        if (spec.minZoom && zoom < spec.minZoom) return;
        if (spec.maxZoom && zoom > spec.maxZoom) return;
        if (spec.layer) {
          var ly = map.getLayer(spec.layer);
          if (!ly || (ly.maxzoom && zoom >= ly.maxzoom)) return;
          // A hidden layer (the photo under the vector map) loads nothing.
          if (map.getLayoutProperty(spec.layer, 'visibility') === 'none') return;
        }
        var src = resolve(spec);
        if (!src) return;
        var cap = spec.cap || (desktop ? 14 : 8);
        var z = tileZoom(src, zoom);
        var onScreen = range(view, z);
        var urls = [];
        var isBuildings = src.template.indexOf('pmtiles://') === 0;

        if (idle) {
          // 1. Tight view-cone zoom-IN chunks (z+1, z+2) right where you look.
          var zIn1 = isBuildings ? Math.max(13, tileZoom(src, zoom + 1.2)) : tileZoom(src, zoom + 1);
          if (zIn1 > z || (isBuildings && zoom < 13.5)) {
            urls = urls.concat(focusTiles(src, fx, fy, Math.min(src.maxzoom, zIn1), 0.9, Math.min(cap, 6)));
          }
          var zIn2 = tileZoom(src, zoom + 2);
          if (!isBuildings && zIn2 > zIn1) {
            urls = urls.concat(focusTiles(src, fx, fy, zIn2, 0.75, 4));
          }
          // 2. Immediate 20% pan fringe at current zoom (instant first drag).
          var w = (view.x1 - view.x0), h = (view.y1 - view.y0);
          var ring = { x0: view.x0 - w * 0.2, x1: view.x1 + w * 0.2, y0: view.y0 - h * 0.2, y1: view.y1 + h * 0.2 };
          urls = urls.concat(tiles(src, ring, z, cx, cy, Math.min(cap, 8), onScreen));
          // 3. Tight zoom-OUT parent chunk (z-1) so backing out is instant.
          var zOut = tileZoom(src, zoom - 1);
          if (zOut < z) {
            urls = urls.concat(focusTiles(src, cx, cy, zOut, 1.0, 4));
          }
        } else {
          // Active zoom-in: pre-warm the next 1–2 detail layers right under
          // the cursor/target BEFORE reaching them.
          if (vz > 0.22) {
            var aimX = fx + vx * 0.35, aimY = fy + vy * 0.35;
            var targetZ1 = isBuildings
              ? Math.min(src.maxzoom, Math.max(13, tileZoom(src, zoom + 1.2)))
              : tileZoom(src, zoom + 1.15);
            urls = urls.concat(focusTiles(src, aimX, aimY, targetZ1, 0.85, Math.min(cap, 6)));
            if (!isBuildings && vz > 0.7) {
              var targetZ2 = tileZoom(src, zoom + 2.0);
              if (targetZ2 > targetZ1) urls = urls.concat(focusTiles(src, aimX, aimY, targetZ2, 0.65, 4));
            }
          } else if (vz < -0.22) {
            // Active zoom-out: pre-warm parent levels before tiles drop down.
            var parentZ1 = tileZoom(src, zoom - 1.15);
            if (parentZ1 < z) urls = urls.concat(focusTiles(src, cx, cy, parentZ1, 1.1, 4));
            if (vz < -0.8) {
              var parentZ2 = tileZoom(src, zoom - 2.1);
              if (parentZ2 < parentZ1) urls = urls.concat(focusTiles(src, cx, cy, parentZ2, 1.0, 3));
            }
          }
          // Directional travel cone (flying/panning N/S/E/W): near lead first,
          // then far lead along velocity vector so leading edges never go blank.
          if (panSpeedPx > 28) {
            var zNear = tileZoom(src, pzNear);
            urls = urls.concat(tiles(src, nearRect, zNear, nearPx, nearPy, Math.min(cap, 8), onScreen, ux, uy));
            if (panSpeedPx > 140) {
              var zFar = tileZoom(src, pzFar);
              var nearRange = range(nearRect, zFar);
              urls = urls.concat(tiles(src, farRect, zFar, farPx, farPy, Math.min(cap, 6), nearRange, ux, uy));
            }
          }
        }
        fetchers[i].plan(urls);
      });
    }

    map.on('move', function () {
      sampleMotion();
      if (timer) return;
      timer = setTimeout(function () { timer = 0; plan(false); }, 75);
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

  /// Quietly warms the initial zoom-in pyramid (z5–z9 centre 2×2) and colour
  /// cells around the starting view so the first dive from the globe is instant.
  function warmInitial(map, config) {
    if (!map || !config) return;
    try {
      var c = map.getCenter();
      var photo = config.imagery === 'satellite';
      if (photo && globalThis.AuroraImagery) AuroraImagery.warm(c.lng, c.lat);
      var cx = mercX(c.lng), cy = mercY(c.lat);
      if (config.satellite && photo) {
        for (var z = 5; z <= 9; z++) {
          var n = 1 << z;
          var tx = Math.floor(cx * n), ty = Math.floor(cy * n);
          for (var dy = 0; dy <= 1; dy++) {
            for (var dx = 0; dx <= 1; dx++) {
              var x = ((tx + dx - (cx * n - tx < 0.5 ? 1 : 0)) % n + n) % n;
              var y = Math.max(0, Math.min(n - 1, ty + dy - (cy * n - ty < 0.5 ? 1 : 0)));
              warm(config.satellite.replace('{z}', z).replace('{x}', x).replace('{y}', y));
            }
          }
        }
      }
    } catch (e) { /* optional */ }
  }

  globalThis.AuroraTiles = {
    wrap: wrap, prefetch: prefetch, watch: watch, warm: warm, warmInitial: warmInitial,
    mercX: mercX, mercY: mercY,
  };
})();
