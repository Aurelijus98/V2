// Aurora Globe: terrain for the street-level map.
//
// The free global elevation model (Mapterhorn, mostly Copernicus GLO-30)
// is a surface model: in cities it carries a bump wherever a building
// stands, so MapLibre would lift every building by its own height. Each
// elevation tile is therefore "opened" (a minimum then a maximum filter
// over ~110 m): bumps narrower than that, buildings and city blocks,
// disappear, while hills, valleys and mountain slopes keep their shape.
// The work runs in a worker; MapLibre receives the result as an
// ImageBitmap.
//
// Pixels are never read back through a canvas where the browser distorts
// canvas reads against fingerprinting (Brave, Firefox resistFingerprinting):
// one unit of red is 256 m in terrarium, so the noise would put spikes all
// over the map. The worker reads them through VideoFrame (exact everywhere),
// a canvas only where VideoFrame is missing and the canvas reads true, or
// else hands MapLibre the original tile untouched. Single-pixel spikes left
// in the data become the median of their neighbours.
//
// The decoded heights are kept for the camera guard, which must know the
// ground under the eye even where MapLibre has no tile (behind the view).
(function () {
  'use strict';

  var PREFIX = 'aurora-dem://';
  var CACHE_TILES = 40;
  var EARTH = 40075016.686;

  // ------------------------------------------------------------ worker
  var WORKER_SRC = '(' + function () {
    // Same test as MapLibre: do canvas reads return what was drawn?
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

    function readVideoFrame(bitmap) {
      var w = bitmap.width, h = bitmap.height;
      var frame = new VideoFrame(bitmap, { timestamp: 0 });
      var format = frame.format || '';
      if (!(format.indexOf('RGB') === 0 || format.indexOf('BGR') === 0)) {
        frame.close();
        return Promise.reject(new Error('VideoFrame format ' + format));
      }
      var px = new Uint8ClampedArray(w * h * 4);
      return frame.copyTo(px, { rect: { x: 0, y: 0, width: w, height: h }, layout: [{ offset: 0, stride: w * 4 }] })
        .then(function () {
          frame.close();
          if (format.indexOf('BGR') === 0) {
            for (var i = 0; i < px.length; i += 4) { var r = px[i]; px[i] = px[i + 2]; px[i + 2] = r; }
          }
          return px;
        }, function (err) { frame.close(); throw err; });
    }

    /// RGBA bytes of [bitmap], exactly as encoded: through VideoFrame
    /// wherever it exists (never distorted), else a canvas if it reads true.
    function read(bitmap, forceCanvas) {
      function canvas() {
        if (canvasDistorted()) return Promise.reject(new Error('distorted canvas'));
        var ctx = new OffscreenCanvas(bitmap.width, bitmap.height).getContext('2d', { willReadFrequently: true });
        ctx.drawImage(bitmap, 0, 0);
        return Promise.resolve(ctx.getImageData(0, 0, bitmap.width, bitmap.height).data);
      }
      if (forceCanvas || typeof VideoFrame === 'undefined') return canvas();
      return readVideoFrame(bitmap).catch(canvas);
    }

    /// Single-pixel spikes and pits (a bad sample, or any read noise left)
    /// become the median of their 3×3 neighbourhood.
    function despike(e, w, h) {
      var out = new Float32Array(e);
      var v = new Float32Array(9);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          var c = e[y * w + x];
          // Cheap test first: only a value outside all its neighbours.
          var lo = Infinity, hi = -Infinity, k = 0;
          for (var dy = -1; dy <= 1; dy++) {
            var yy = Math.min(h - 1, Math.max(0, y + dy)) * w;
            for (var dx = -1; dx <= 1; dx++) {
              var n = e[yy + Math.min(w - 1, Math.max(0, x + dx))];
              v[k++] = n;
              if (dx === 0 && dy === 0) continue;
              if (n < lo) lo = n;
              if (n > hi) hi = n;
            }
          }
          if (c <= hi + 60 && c >= lo - 60) continue;
          v.sort();
          out[y * w + x] = v[4];
        }
      }
      return out;
    }

    function decode(bitmap, forceCanvas) {
      var w = bitmap.width, h = bitmap.height;
      return read(bitmap, forceCanvas).then(function (px) {
        var elev = new Float32Array(w * h);
        for (var i = 0, j = 0; i < elev.length; i++, j += 4) {
          elev[i] = px[j] * 256 + px[j + 1] + px[j + 2] / 256 - 32768;
        }
        return { w: w, h: h, elev: despike(elev, w, h) };
      });
    }

    // Separable min (or max) filter over a (2r+1)² square.
    function filter(src, w, h, r, isMax) {
      var tmp = new Float32Array(src.length);
      var out = new Float32Array(src.length);
      var x, y, k, v, m;
      for (y = 0; y < h; y++) {
        var row = y * w;
        for (x = 0; x < w; x++) {
          m = src[row + x];
          for (k = Math.max(0, x - r); k <= Math.min(w - 1, x + r); k++) {
            v = src[row + k];
            if (isMax ? v > m : v < m) m = v;
          }
          tmp[row + x] = m;
        }
      }
      for (x = 0; x < w; x++) {
        for (y = 0; y < h; y++) {
          m = tmp[y * w + x];
          for (k = Math.max(0, y - r); k <= Math.min(h - 1, y + r); k++) {
            v = tmp[k * w + x];
            if (isMax ? v > m : v < m) m = v;
          }
          out[y * w + x] = m;
        }
      }
      return out;
    }

    self.onmessage = function (e) {
      var msg = e.data;
      fetch(msg.url).then(function (res) {
        if (!res.ok) throw new Error('HTTP ' + res.status);
        return res.blob();
      }).then(function (blob) {
        return createImageBitmap(blob, { colorSpaceConversion: 'none', premultiplyAlpha: 'none' });
      }).then(function (bitmap) {
        return decode(bitmap, msg.forceCanvas).then(function (d) {
          bitmap.close();
          return d;
        }, function (err) { bitmap.close(); throw err; });
      }).then(function (d) {
        var elev = d.elev;
        if (msg.radius > 0) {
          elev = filter(filter(elev, d.w, d.h, msg.radius, false), d.w, d.h, msg.radius, true);
        }
        var heights = new Int16Array(elev.length);
        for (var i = 0; i < elev.length; i++) {
          heights[i] = Math.max(-32768, Math.min(32767, Math.round(elev[i])));
        }
        if (!msg.encode) {
          self.postMessage({ id: msg.id, w: d.w, h: d.h, heights: heights }, [heights.buffer]);
          return;
        }
        // Straight into an ImageBitmap: no canvas read, nothing to distort.
        var px = new Uint8ClampedArray(d.w * d.h * 4);
        for (var j = 0, p = 0; j < elev.length; j++, p += 4) {
          var v = Math.max(0, Math.min(65535.996, elev[j] + 32768));
          var whole = Math.floor(v);
          px[p] = whole >> 8;
          px[p + 1] = whole & 255;
          px[p + 2] = Math.floor((v - whole) * 256);
          px[p + 3] = 255;
        }
        return createImageBitmap(new ImageData(px, d.w, d.h), { premultiplyAlpha: 'none', colorSpaceConversion: 'none' })
          .then(function (image) {
            self.postMessage({ id: msg.id, w: d.w, h: d.h, heights: heights, image: image },
              [heights.buffer, image]);
          });
      }).catch(function (err) {
        self.postMessage({ id: msg.id, error: String(err && err.message || err) });
      });
    };
  } + ')();';

  var workers = null;
  var rr = 0;
  var nextId = 1;
  var pending = new Map();

  function getWorker() {
    if (workers !== null) {
      if (!workers) return false;
      return workers[(rr++) % workers.length];
    }
    try {
      if (typeof OffscreenCanvas === 'undefined' || typeof createImageBitmap === 'undefined') {
        throw new Error('no OffscreenCanvas');
      }
      var url = URL.createObjectURL(new Blob([WORKER_SRC], { type: 'text/javascript' }));
      var count = Math.max(2, Math.min(3, Math.floor((navigator.hardwareConcurrency || 4) / 2)));
      workers = [];
      for (var i = 0; i < count; i++) {
        var w = new Worker(url);
        w.onmessage = function (e) {
          var job = pending.get(e.data.id);
          if (!job) return;
          pending.delete(e.data.id);
          if (e.data.error) job.reject(new Error(e.data.error)); else job.resolve(e.data);
        };
        workers.push(w);
      }
    } catch (err) {
      workers = false;
    }
    return workers ? workers[(rr++) % workers.length] : false;
  }

  function run(url, radius, encode, forceCanvas) {
    var w = getWorker();
    if (!w) return Promise.reject(new Error('no worker'));
    return new Promise(function (resolve, reject) {
      var id = nextId++;
      pending.set(id, { resolve: resolve, reject: reject });
      w.postMessage({ id: id, url: url, radius: radius, encode: encode, forceCanvas: !!forceCanvas });
    });
  }

  // ------------------------------------------------------------- tiles
  var template = null; // https://…/{z}/{x}/{y}.webp
  var tiles = new Map(); // 'z/x/y' → {w, h, heights} (filtered metres)
  var loading = new Map(); // 'z/x/y' → Promise

  /// Opening radius in pixels: ~55 m, none where pixels are coarse.
  function radiusFor(z, y) {
    if (z < 10) return 0;
    var n = 1 << z;
    var lat = Math.atan(Math.sinh(Math.PI * (1 - 2 * (y + 0.5) / n)));
    var pixel = EARTH * Math.cos(lat) / (512 * n);
    return Math.max(0, Math.min(6, Math.round(55 / pixel)));
  }

  function remember(key, data) {
    tiles.delete(key);
    tiles.set(key, { w: data.w, h: data.h, heights: data.heights });
    while (tiles.size > CACHE_TILES) tiles.delete(tiles.keys().next().value);
  }

  function fill(z, x, y) {
    return template.replace('{z}', z).replace('{x}', x).replace('{y}', y);
  }

  /// Loads one tile into the height cache (no PNG): for the camera guard.
  function want(z, x, y) {
    var key = z + '/' + x + '/' + y;
    if (tiles.has(key) || loading.has(key) || !template) return;
    var p = run(fill(z, x, y), radiusFor(z, y), false).then(function (data) {
      remember(key, data);
    }).catch(function () {}).then(function () { loading.delete(key); });
    loading.set(key, p);
  }

  /// MapLibre protocol: aurora-dem://host/{z}/{x}/{y}.webp
  function protocol(params) {
    var url = 'https://' + params.url.slice(PREFIX.length);
    var m = /\/(\d+)\/(\d+)\/(\d+)\.[a-z]+(\?|$)/.exec(url);
    var z = m ? +m[1] : 0, x = m ? +m[2] : 0, y = m ? +m[3] : 0;
    return run(url, m ? radiusFor(z, y) : 0, true).then(function (data) {
      if (m) remember(z + '/' + x + '/' + y, data);
      return { data: data.image };
    }, function () {
      // No worker, or no way to read pixels exactly: the original tile
      // (MapLibre reads it safely itself) still gives terrain.
      return fetch(url).then(function (res) {
        if (!res.ok) throw new Error('HTTP ' + res.status);
        return res.arrayBuffer();
      }).then(function (buffer) { return { data: buffer }; });
    });
  }

  /// Filtered ground height (metres, no exaggeration) or NaN if unknown.
  /// Starts loading the tile at [z] when it is missing.
  function sample(lng, lat, z) {
    z = Math.max(0, Math.min(12, Math.floor(z)));
    var sn = Math.sin(Math.max(-85, Math.min(85, lat)) * Math.PI / 180);
    var mx = (lng + 180) / 360;
    var my = 0.5 - Math.log((1 + sn) / (1 - sn)) / (4 * Math.PI);
    for (var zz = z; zz >= Math.max(0, z - 5); zz--) {
      var n = 1 << zz;
      var fx = mx * n, fy = my * n;
      var x = Math.floor(fx), y = Math.floor(fy);
      if (x < 0 || y < 0 || x >= n || y >= n) continue;
      var t = tiles.get(zz + '/' + x + '/' + y);
      if (zz === z && !t) want(zz, x, y);
      if (!t) continue;
      var px = Math.max(0, Math.min(t.w - 1.001, (fx - x) * t.w - 0.5));
      var py = Math.max(0, Math.min(t.h - 1.001, (fy - y) * t.h - 0.5));
      var ix = Math.floor(px), iy = Math.floor(py);
      var ax = px - ix, ay = py - iy;
      var i = iy * t.w + ix;
      var hgt = t.heights;
      return (hgt[i] * (1 - ax) + hgt[i + 1] * ax) * (1 - ay) +
        (hgt[i + t.w] * (1 - ax) + hgt[i + t.w + 1] * ax) * ay;
    }
    return NaN;
  }

  var registered = false;

  globalThis.AuroraTerrain = {
    /// Registers the protocol; [tiles] is the source's https template.
    install: function (tilesTemplate) {
      template = tilesTemplate;
      if (registered || !globalThis.maplibregl) return;
      registered = true;
      maplibregl.addProtocol('aurora-dem', protocol);
    },
    /// The style's tile URL for a https template.
    url: function (tilesTemplate) { return tilesTemplate.replace(/^https:\/\//, PREFIX); },
    sample: sample,
    /// Debug: decode one tile ({w, h, heights}), optionally via a canvas.
    _run: function (url, forceCanvas) { return run(url, 0, false, forceCanvas); },
  };
})();
