// Aurora Globe: faint depth contours over seas and lakes (web).
//
// Lines every 20 m down to 100 m, then 150, 200, 300, 500 m and deeper,
// with small monospace labels ("40 m"), at low opacity (0.15-0.25), fading
// in from medium zoom. The depths are real: the free AWS Terrain Tiles
// (terrarium encoding), whose sea floor comes from ETOPO1, GEBCO, SRTM15+
// and NOAA coastal models. Tiles are decoded and contoured (marching
// squares, smoothed, joined and simplified) in a worker.
//
// The lines go into a plain GeoJSON source ('aurora-bathymetry', features
// {depth, label, major}). To use GEBCO or EMODnet vector tiles instead,
// replace that source with a vector source whose lines carry the same
// properties and set `sourceLayer` below; the two layers stay as they are.
(function () {
  'use strict';

  var SOURCE = 'aurora-bathymetry';
  var LINES = 'aurora-bathymetry-lines';
  var LABELS = 'aurora-bathymetry-labels';
  var TILES = 'https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png';
  var LEVELS = [20, 40, 60, 80, 100, 150, 200, 300, 500, 750, 1000, 1500, 2000, 3000, 4000, 5000, 6000];
  var MIN_ZOOM = 8.5;
  var CACHE = 120;

  // ------------------------------------------------------------ worker
  var WORKER_SRC = '(' + function () {
    var distorted = null;
    function canvasDistorted() {
      if (distorted !== null) return distorted;
      distorted = true;
      try {
        var ctx = new OffscreenCanvas(5, 5).getContext('2d', { willReadFrequently: true });
        for (var t = 0; t < 25; t++) {
          var n = t * 4;
          ctx.fillStyle = 'rgb(' + n + ',' + (n + 1) + ',' + (n + 2) + ')';
          ctx.fillRect(t % 5, Math.floor(t / 5), 1, 1);
        }
        var d = ctx.getImageData(0, 0, 5, 5).data;
        distorted = false;
        for (var i = 0; i < 100; i++) {
          if (i % 4 !== 3 && d[i] !== i) { distorted = true; break; }
        }
      } catch (e) { distorted = true; }
      return distorted;
    }

    function read(bitmap) {
      var w = bitmap.width, h = bitmap.height;
      function canvas() {
        // One unit of red is 256 m: a distorted read would draw rings of
        // false contours. Better none.
        if (canvasDistorted()) return Promise.reject(new Error('distorted canvas'));
        var ctx = new OffscreenCanvas(w, h).getContext('2d', { willReadFrequently: true });
        ctx.drawImage(bitmap, 0, 0);
        return Promise.resolve(ctx.getImageData(0, 0, w, h).data);
      }
      if (typeof VideoFrame === 'undefined') return canvas();
      var frame = new VideoFrame(bitmap, { timestamp: 0 });
      var format = frame.format || '';
      if (!(format.indexOf('RGB') === 0 || format.indexOf('BGR') === 0)) { frame.close(); return canvas(); }
      var px = new Uint8ClampedArray(w * h * 4);
      return frame.copyTo(px, { rect: { x: 0, y: 0, width: w, height: h }, layout: [{ offset: 0, stride: w * 4 }] })
        .then(function () {
          frame.close();
          if (format.indexOf('BGR') === 0) {
            for (var i = 0; i < px.length; i += 4) { var r = px[i]; px[i] = px[i + 2]; px[i + 2] = r; }
          }
          return px;
        }, function () { frame.close(); return canvas(); });
    }

    /// Heights at the tile's grid corners (0…N), each the mean of the
    /// pixels around it, then softened twice (no pixel steps in the lines).
    /// Returns null immediately for dry-land tiles (no depths below -10 m).
    function grid(px, w) {
      var N = w, G = N + 1;
      var e = new Float32Array(w * w);
      var minRaw = Infinity;
      for (var i = 0, j = 0; i < e.length; i++, j += 4) {
        var val = px[j] * 256 + px[j + 1] + px[j + 2] / 256 - 32768;
        e[i] = val;
        if (val < minRaw) minRaw = val;
      }
      if (minRaw > -10) return null;
      var g = new Float32Array(G * G);
      for (var y = 0; y <= N; y++) {
        for (var x = 0; x <= N; x++) {
          var x0 = Math.max(0, x - 1), x1 = Math.min(N - 1, x), y0 = Math.max(0, y - 1), y1 = Math.min(N - 1, y);
          g[y * G + x] = (e[y0 * N + x0] + e[y0 * N + x1] + e[y1 * N + x0] + e[y1 * N + x1]) / 4;
        }
      }
      for (var pass = 0; pass < 2; pass++) {
        var o = new Float32Array(g.length);
        for (y = 0; y <= N; y++) {
          for (x = 0; x <= N; x++) {
            var s = 0, c = 0;
            for (var dy = -1; dy <= 1; dy++) {
              var yy = y + dy;
              if (yy < 0 || yy > N) continue;
              for (var dx = -1; dx <= 1; dx++) {
                var xx = x + dx;
                if (xx < 0 || xx > N) continue;
                s += g[yy * G + xx]; c++;
              }
            }
            o[y * G + x] = s / c;
          }
        }
        g = o;
      }
      return { g: g, G: G };
    }

    /// Marching squares at [level]: joined polylines in tile pixels.
    function contour(d, level) {
      var g = d.g, G = d.G, segs = [];
      function at(ax, ay, bx, by) {
        var va = g[ay * G + ax], vb = g[by * G + bx];
        var t = (level - va) / (vb - va);
        return [ax + (bx - ax) * t, ay + (by - ay) * t];
      }
      for (var y = 0; y < G - 1; y++) {
        for (var x = 0; x < G - 1; x++) {
          var a = g[y * G + x] < level, b = g[y * G + x + 1] < level;
          var c = g[(y + 1) * G + x + 1] < level, dd = g[(y + 1) * G + x] < level;
          var code = (a ? 8 : 0) | (b ? 4 : 0) | (c ? 2 : 0) | (dd ? 1 : 0);
          if (code === 0 || code === 15) continue;
          var top = function () { return at(x, y, x + 1, y); };
          var right = function () { return at(x + 1, y, x + 1, y + 1); };
          var bottom = function () { return at(x, y + 1, x + 1, y + 1); };
          var left = function () { return at(x, y, x, y + 1); };
          switch (code) {
            case 1: case 14: segs.push([left(), bottom()]); break;
            case 2: case 13: segs.push([bottom(), right()]); break;
            case 3: case 12: segs.push([left(), right()]); break;
            case 4: case 11: segs.push([top(), right()]); break;
            case 6: case 9: segs.push([top(), bottom()]); break;
            case 7: case 8: segs.push([left(), top()]); break;
            case 5: segs.push([left(), top()], [bottom(), right()]); break;
            case 10: segs.push([top(), right()], [left(), bottom()]); break;
          }
        }
      }
      // Join segments end to end.
      function key(p) { return Math.round(p[0] * 1000) + ',' + Math.round(p[1] * 1000); }
      var ends = new Map();
      segs.forEach(function (s, i) {
        [0, 1].forEach(function (k) {
          var kk = key(s[k]);
          var list = ends.get(kk);
          if (!list) ends.set(kk, list = []);
          list.push(i);
        });
      });
      var used = new Uint8Array(segs.length), lines = [];
      function next(p, skip) {
        var list = ends.get(key(p)) || [];
        for (var i = 0; i < list.length; i++) if (!used[list[i]] && list[i] !== skip) return list[i];
        return -1;
      }
      for (var i = 0; i < segs.length; i++) {
        if (used[i]) continue;
        used[i] = 1;
        var line = [segs[i][0], segs[i][1]];
        for (var dir = 0; dir < 2; dir++) {
          for (;;) {
            var tip = dir ? line[0] : line[line.length - 1];
            var j = next(tip, -1);
            if (j < 0) break;
            used[j] = 1;
            var s = segs[j];
            var other = key(s[0]) === key(tip) ? s[1] : s[0];
            if (dir) line.unshift(other); else line.push(other);
          }
        }
        if (line.length >= 3) lines.push(simplify(line, 0.35));
      }
      return lines;
    }

    function simplify(pts, tol) {
      if (pts.length < 3) return pts;
      var keep = new Uint8Array(pts.length);
      keep[0] = keep[pts.length - 1] = 1;
      var stack = [[0, pts.length - 1]];
      while (stack.length) {
        var r = stack.pop(), a = pts[r[0]], b = pts[r[1]];
        var dx = b[0] - a[0], dy = b[1] - a[1], len = Math.hypot(dx, dy) || 1e-9;
        var best = -1, far = tol;
        for (var i = r[0] + 1; i < r[1]; i++) {
          var d = Math.abs((pts[i][0] - a[0]) * dy - (pts[i][1] - a[1]) * dx) / len;
          if (d > far) { far = d; best = i; }
        }
        if (best >= 0) { keep[best] = 1; stack.push([r[0], best], [best, r[1]]); }
      }
      return pts.filter(function (p, i) { return keep[i]; });
    }

    self.onmessage = function (e) {
      var msg = e.data;
      fetch(msg.url, { priority: 'low' }).then(function (res) {
        if (!res.ok) throw new Error('HTTP ' + res.status);
        return res.blob();
      }).then(function (blob) {
        return createImageBitmap(blob, { colorSpaceConversion: 'none', premultiplyAlpha: 'none' });
      }).then(function (bitmap) {
        return read(bitmap).then(function (px) {
          var w = bitmap.width;
          bitmap.close();
          var d = grid(px, w);
          if (!d) return { size: w, lines: [] };
          var lowest = Infinity;
          for (var i = 0; i < d.g.length; i++) if (d.g[i] < lowest) lowest = d.g[i];
          var out = [];
          msg.levels.forEach(function (depth) {
            if (-depth <= lowest) return;
            contour(d, -depth).forEach(function (line) { out.push({ depth: depth, line: line }); });
          });
          return { size: w, lines: out };
        });
      }).then(function (result) {
        self.postMessage({ id: msg.id, result: result });
      }).catch(function (err) {
        self.postMessage({ id: msg.id, error: String(err && err.message || err) });
      });
    };
  } + ')();';

  var worker = null;
  var nextId = 1;
  var pending = new Map();

  function getWorker() {
    if (worker !== null) return worker;
    try {
      if (typeof OffscreenCanvas === 'undefined' && typeof VideoFrame === 'undefined') throw new Error('no reader');
      worker = new Worker(URL.createObjectURL(new Blob([WORKER_SRC], { type: 'text/javascript' })));
      worker.onmessage = function (e) {
        var job = pending.get(e.data.id);
        if (!job) return;
        pending.delete(e.data.id);
        if (e.data.error) job.reject(new Error(e.data.error)); else job.resolve(e.data.result);
      };
    } catch (err) {
      worker = false;
    }
    return worker;
  }

  var tiles = new Map(); // 'z/x/y' → Promise<[features]>

  /// Contour features of one terrain tile (lng/lat lines).
  function tile(z, x, y) {
    var key = z + '/' + x + '/' + y;
    var known = tiles.get(key);
    if (known) {
      tiles.delete(key);
      tiles.set(key, known);
      return known;
    }
    var w = getWorker();
    if (!w) return Promise.resolve([]);
    var p = new Promise(function (resolve, reject) {
      var id = nextId++;
      pending.set(id, { resolve: resolve, reject: reject });
      w.postMessage({ id: id, url: TILES.replace('{z}', z).replace('{x}', x).replace('{y}', y), levels: LEVELS });
    }).then(function (r) {
      var n = Math.pow(2, z);
      function lng(px) { return (x + px / r.size) / n * 360 - 180; }
      function lat(py) {
        var m = (y + py / r.size) / n;
        return Math.atan(Math.sinh(Math.PI * (1 - 2 * m))) * 180 / Math.PI;
      }
      return r.lines.map(function (l) {
        return {
          type: 'Feature',
          properties: {
            depth: l.depth,
            label: l.depth + ' m',
            major: l.depth % 100 === 0 || l.depth >= 150,
          },
          geometry: {
            type: 'LineString',
            coordinates: l.line.map(function (p) { return [+lng(p[0]).toFixed(6), +lat(p[1]).toFixed(6)]; }),
          },
        };
      });
    }).catch(function () { return []; });
    tiles.set(key, p);
    while (tiles.size > CACHE) tiles.delete(tiles.keys().next().value);
    return p;
  }

  /// Terrain level for a map zoom: coarse data needs no more.
  function demZoom(zoom) { return Math.max(6, Math.min(10, Math.round(zoom) - 3)); }

  function attach(map, options) {
    var o = options || {};
    var font = o.font || ['Noto Sans Regular'];
    var version = 0, shown = '', lastCount = 0;
    var pendingData = null;

    function before() {
      var id = o.before && o.before();
      return id && map.getLayer(id) ? id : undefined;
    }

    function ensure() {
      if (!map.getSource(SOURCE)) {
        map.addSource(SOURCE, { type: 'geojson', data: { type: 'FeatureCollection', features: [] }, tolerance: 0.6, buffer: 32 });
        shown = '';
        lastCount = 0;
      }
      if (!map.getLayer(LINES)) {
        map.addLayer({
          id: LINES,
          type: 'line',
          source: SOURCE,
          minzoom: MIN_ZOOM,
          layout: { 'line-join': 'round', 'line-cap': 'round' },
          paint: {
            'line-color': '#cfe6ff',
            'line-width': ['interpolate', ['linear'], ['zoom'], 9, ['case', ['get', 'major'], 0.8, 0.55], 16, ['case', ['get', 'major'], 1.3, 0.9]],
            'line-opacity': ['interpolate', ['linear'], ['zoom'], MIN_ZOOM, 0, 10, 0.15, 13, 0.22, 18, 0.2],
          },
        }, before());
      }
      if (!map.getLayer(LABELS)) {
        map.addLayer({
          id: LABELS,
          type: 'symbol',
          source: SOURCE,
          minzoom: 10,
          layout: {
            'symbol-placement': 'line',
            'text-field': ['get', 'label'],
            'text-font': font,
            'text-size': ['interpolate', ['linear'], ['zoom'], 10, 9, 16, 10.5],
            'text-letter-spacing': 0.04,
            'text-max-angle': 28,
            'symbol-spacing': 520,
            'text-padding': 10,
            'text-pitch-alignment': 'viewport',
            'text-rotation-alignment': 'map',
          },
          paint: {
            'text-color': '#dcefff',
            'text-opacity': ['interpolate', ['linear'], ['zoom'], 10, 0, 11, 0.24, 14, 0.3],
            'text-halo-color': 'rgba(4, 12, 24, 0.45)',
            'text-halo-width': 0.8,
          },
        }, before());
      }
    }

    function tileCoord(lng, lat, n) {
      var tx = Math.floor((lng + 180) / 360 * n);
      var s = Math.sin(Math.max(-85, Math.min(85, lat)) * Math.PI / 180);
      var ty = Math.floor((0.5 - Math.log((1 + s) / (1 - s)) / (4 * Math.PI)) * n);
      return [tx, Math.max(0, Math.min(n - 1, ty))];
    }

    function flushPending() {
      if (!pendingData || (map.isMoving && map.isMoving())) return;
      var p = pendingData;
      pendingData = null;
      var source = map.getSource(SOURCE);
      if (!source || !source.setData) return;
      if (p.features.length > 0 || lastCount > 0) {
        source.setData({ type: 'FeatureCollection', features: p.features });
        lastCount = p.features.length;
      }
      shown = p.key;
    }

    function update() {
      if (!styleReady(map) || (map.isMoving && map.isMoving())) return;
      flushPending();
      var zoom = map.getZoom();
      if (zoom < MIN_ZOOM - 0.3) return;
      try { ensure(); } catch (e) { return; }
      var z = demZoom(zoom), n = 1 << z;
      var c = map.getCenter();
      var ctr = tileCoord(c.lng, c.lat, n);
      var cx = ctr[0], cy = ctr[1];
      // Only fetch the tiles actually intersecting the viewport (clamped to
      // ±2 around centre so tilted horizons stay small): 2–6 tiles vs 25.
      var x0 = cx - 1, x1 = cx + 1, y0 = cy - 1, y1 = cy + 1;
      try {
        var b = map.getBounds();
        if (b) {
          var nw = tileCoord(b.getWest(), b.getNorth(), n);
          var se = tileCoord(b.getEast(), b.getSouth(), n);
          if (se[0] >= nw[0]) {
            x0 = Math.max(cx - 2, nw[0]);
            x1 = Math.min(cx + 2, se[0]);
          }
          y0 = Math.max(Math.max(0, cy - 2), nw[1]);
          y1 = Math.min(Math.min(n - 1, cy + 2), se[1]);
        }
      } catch (e) { /* fallback to ±1 around centre */ }
      var want = [];
      for (var ty = Math.max(0, y0); ty <= Math.min(n - 1, y1); ty++) {
        for (var tx = x0; tx <= x1; tx++) want.push([z, ((tx % n) + n) % n, ty]);
      }
      var key = want.map(function (t) { return t.join('/'); }).join(' ');
      if (key === shown) return;
      var mine = ++version;
      Promise.all(want.map(function (t) { return tile(t[0], t[1], t[2]); })).then(function (lists) {
        if (mine !== version) return;
        var features = [];
        lists.forEach(function (l) { for (var i = 0; i < l.length; i++) features.push(l[i]); });
        pendingData = { key: key, features: features };
        flushPending();
      });
    }

    var timer = null;
    function cancel() {
      if (timer) { clearTimeout(timer); timer = null; }
    }
    function soon() {
      cancel();
      timer = setTimeout(function () { timer = null; update(); }, 360);
    }
    map.on('movestart', cancel);
    map.on('move', cancel);
    map.on('moveend', soon);
    map.on('idle', soon);
    // A style update from Flutter drops what the style JSON does not list.
    map.on('style.load', function () { shown = ''; lastCount = 0; pendingData = null; soon(); });
    soon();
  }

  function styleReady(map) {
    var style = map.style;
    return style ? !!style._loaded : map.isStyleLoaded();
  }

  globalThis.AuroraBathymetry = {
    /// options: {before: () => layer id to insert under, font: [fontstack]}.
    attach: attach,
    source: SOURCE,
    layers: [LINES, LABELS],
  };
})();
