// Aurora Globe: terrain for the street-level map.
//
// The free global elevation model (Mapterhorn, mostly Copernicus GLO-30)
// is a surface model: in cities it carries a bump wherever a building
// stands, so MapLibre would lift every building by its own height. Each
// elevation tile is therefore "opened" (a minimum then a maximum filter
// over ~110 m): bumps narrower than that, buildings and city blocks,
// disappear, while hills, valleys and mountain slopes keep their shape.
// The work runs in a worker pool using an exact O(1)-per-pixel monotonic
// deque filter (zero GC churn, abort-aware); MapLibre receives an ImageBitmap.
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
  var CACHE_TILES = 48;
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

    // Reusable per-worker scratch buffers so tiles create near-zero GC churn.
    var sLen = 0, sSide = 0;
    var sElev = null, sTmp = null, sOut = null, sDq = null;
    var sV9 = new Float32Array(9);
    function ensureScratch(w, h) {
      var len = w * h, side = w > h ? w : h;
      if (len > sLen) {
        sLen = len;
        sElev = new Float32Array(len);
        sTmp = new Float32Array(len);
        sOut = new Float32Array(len);
      }
      if (side > sSide) {
        sSide = side;
        sDq = new Int32Array(side);
      }
    }

    /// Single-pixel spikes and pits (a bad sample, or any read noise left)
    /// become the median of their 3×3 neighbourhood.
    function despike(e, out, w, h) {
      var v = sV9;
      var len = w * h;
      for (var i = 0; i < len; i++) out[i] = e[i];
      for (var y = 0; y < h; y++) {
        var ym = y > 0 ? (y - 1) * w : 0;
        var y0 = y * w;
        var yp = y + 1 < h ? (y + 1) * w : (h - 1) * w;
        for (var x = 0; x < w; x++) {
          var c = e[y0 + x];
          var xm = x > 0 ? x - 1 : 0;
          var xp = x + 1 < w ? x + 1 : w - 1;
          var n0 = e[ym + xm], n1 = e[ym + x], n2 = e[ym + xp];
          var n3 = e[y0 + xm],                  n5 = e[y0 + xp];
          var n6 = e[yp + xm], n7 = e[yp + x], n8 = e[yp + xp];
          var lo = n0 < n1 ? n0 : n1; if (n2 < lo) lo = n2; if (n3 < lo) lo = n3;
          if (n5 < lo) lo = n5; if (n6 < lo) lo = n6; if (n7 < lo) lo = n7; if (n8 < lo) lo = n8;
          var hi = n0 > n1 ? n0 : n1; if (n2 > hi) hi = n2; if (n3 > hi) hi = n3;
          if (n5 > hi) hi = n5; if (n6 > hi) hi = n6; if (n7 > hi) hi = n7; if (n8 > hi) hi = n8;
          if (c <= hi + 60 && c >= lo - 60) continue;
          v[0] = n0; v[1] = n1; v[2] = n2; v[3] = n3; v[4] = c;
          v[5] = n5; v[6] = n6; v[7] = n7; v[8] = n8;
          v.sort();
          out[y0 + x] = v[4];
        }
      }
      return out;
    }

    function decode(bitmap, forceCanvas) {
      var w = bitmap.width, h = bitmap.height;
      return read(bitmap, forceCanvas).then(function (px) {
        ensureScratch(w, h);
        var len = w * h;
        for (var i = 0, j = 0; i < len; i++, j += 4) {
          sElev[i] = px[j] * 256 + px[j + 1] + px[j + 2] / 256 - 32768;
        }
        return { w: w, h: h, elev: despike(sElev, sOut, w, h) };
      });
    }

    /// Exact O(1)-per-pixel separable min (or max) filter over a (2r+1)² square
    /// via a monotonic deque — bit-identical to the naive loop, independent of r.
    function filter(src, dst, w, h, r, isMax) {
      var tmp = sTmp, dq = sDq;
      var x, y, k, head, tail, add, rem, v;
      var preW = r < w ? r : w;
      if (isMax) {
        for (y = 0; y < h; y++) {
          var row = y * w;
          head = 0; tail = 0;
          for (k = 0; k < preW; k++) {
            v = src[row + k];
            while (tail > head && src[row + dq[tail - 1]] <= v) tail--;
            dq[tail++] = k;
          }
          for (x = 0; x < w; x++) {
            add = x + r;
            if (add < w) {
              v = src[row + add];
              while (tail > head && src[row + dq[tail - 1]] <= v) tail--;
              dq[tail++] = add;
            }
            rem = x - r;
            if (dq[head] < rem) head++;
            tmp[row + x] = src[row + dq[head]];
          }
        }
        var preH = r < h ? r : h;
        for (x = 0; x < w; x++) {
          head = 0; tail = 0;
          for (k = 0; k < preH; k++) {
            v = tmp[k * w + x];
            while (tail > head && tmp[dq[tail - 1] * w + x] <= v) tail--;
            dq[tail++] = k;
          }
          for (y = 0; y < h; y++) {
            add = y + r;
            if (add < h) {
              v = tmp[add * w + x];
              while (tail > head && tmp[dq[tail - 1] * w + x] <= v) tail--;
              dq[tail++] = add;
            }
            rem = y - r;
            if (dq[head] < rem) head++;
            dst[y * w + x] = tmp[dq[head] * w + x];
          }
        }
      } else {
        for (y = 0; y < h; y++) {
          var row0 = y * w;
          head = 0; tail = 0;
          for (k = 0; k < preW; k++) {
            v = src[row0 + k];
            while (tail > head && src[row0 + dq[tail - 1]] >= v) tail--;
            dq[tail++] = k;
          }
          for (x = 0; x < w; x++) {
            add = x + r;
            if (add < w) {
              v = src[row0 + add];
              while (tail > head && src[row0 + dq[tail - 1]] >= v) tail--;
              dq[tail++] = add;
            }
            rem = x - r;
            if (dq[head] < rem) head++;
            tmp[row0 + x] = src[row0 + dq[head]];
          }
        }
        var preH0 = r < h ? r : h;
        for (x = 0; x < w; x++) {
          head = 0; tail = 0;
          for (k = 0; k < preH0; k++) {
            v = tmp[k * w + x];
            while (tail > head && tmp[dq[tail - 1] * w + x] >= v) tail--;
            dq[tail++] = k;
          }
          for (y = 0; y < h; y++) {
            add = y + r;
            if (add < h) {
              v = tmp[add * w + x];
              while (tail > head && tmp[dq[tail - 1] * w + x] >= v) tail--;
              dq[tail++] = add;
            }
            rem = y - r;
            if (dq[head] < rem) head++;
            dst[y * w + x] = tmp[dq[head] * w + x];
          }
        }
      }
      return dst;
    }

    var aborts = new Map();

    self.onmessage = function (e) {
      var msg = e.data;
      if (msg.type === 'abort') {
        var ac = aborts.get(msg.id);
        if (ac) {
          aborts.delete(msg.id);
          try { ac.abort(); } catch (err) { /* already aborted */ }
        }
        return;
      }
      var ctrl = typeof AbortController !== 'undefined' ? new AbortController() : null;
      if (ctrl) aborts.set(msg.id, ctrl);
      function aborted() { return ctrl && ctrl.signal.aborted; }
      fetch(msg.url, { signal: ctrl ? ctrl.signal : undefined, priority: msg.lowPriority || !msg.encode ? 'low' : 'auto' }).then(function (res) {
        if (!res.ok) throw new Error('HTTP ' + res.status);
        return res.blob();
      }).then(function (blob) {
        if (aborted()) throw new DOMException('aborted', 'AbortError');
        return createImageBitmap(blob, { colorSpaceConversion: 'none', premultiplyAlpha: 'none' });
      }).then(function (bitmap) {
        if (aborted()) { bitmap.close(); throw new DOMException('aborted', 'AbortError'); }
        return decode(bitmap, msg.forceCanvas).then(function (d) {
          bitmap.close();
          return d;
        }, function (err) { bitmap.close(); throw err; });
      }).then(function (d) {
        if (aborted()) throw new DOMException('aborted', 'AbortError');
        var elev = d.elev;
        var len = d.w * d.h;
        if (msg.radius > 0) {
          // d.elev is sOut; erode into sElev, then dilate back into sOut.
          filter(elev, sElev, d.w, d.h, msg.radius, false);
          elev = filter(sElev, sOut, d.w, d.h, msg.radius, true);
        }
        var heights = new Int16Array(len);
        for (var i = 0; i < len; i++) {
          heights[i] = Math.max(-32768, Math.min(32767, Math.round(elev[i])));
        }
        if (!msg.encode) {
          aborts.delete(msg.id);
          self.postMessage({ id: msg.id, w: d.w, h: d.h, heights: heights }, [heights.buffer]);
          return;
        }
        // Straight into an ImageBitmap: no canvas read, nothing to distort.
        var px = new Uint8ClampedArray(len * 4);
        for (var j = 0, p = 0; j < len; j++, p += 4) {
          var v = elev[j] + 32768;
          if (v < 0) v = 0; else if (v > 65535.996) v = 65535.996;
          var whole = v | 0;
          px[p] = whole >> 8;
          px[p + 1] = whole & 255;
          px[p + 2] = ((v - whole) * 256) | 0;
          px[p + 3] = 255;
        }
        return createImageBitmap(new ImageData(px, d.w, d.h), { premultiplyAlpha: 'none', colorSpaceConversion: 'none' })
          .then(function (image) {
            aborts.delete(msg.id);
            if (aborted()) { image.close(); return; }
            self.postMessage({ id: msg.id, w: d.w, h: d.h, heights: heights, image: image },
              [heights.buffer, image]);
          });
      }).catch(function (err) {
        aborts.delete(msg.id);
        if (err && err.name === 'AbortError') return;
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
      var count = Math.max(2, Math.min(4, Math.floor((navigator.hardwareConcurrency || 4) / 2)));
      workers = [];
      for (var i = 0; i < count; i++) {
        var w = new Worker(url);
        w.onmessage = function (e) {
          var job = pending.get(e.data.id);
          if (!job) {
            if (e.data.image && e.data.image.close) e.data.image.close();
            return;
          }
          pending.delete(e.data.id);
          if (job.cleanup) job.cleanup();
          if (e.data.error) job.reject(new Error(e.data.error)); else job.resolve(e.data);
        };
        workers.push(w);
      }
    } catch (err) {
      workers = false;
    }
    return workers ? workers[(rr++) % workers.length] : false;
  }

  function run(url, radius, encode, forceCanvas, abortController, lowPriority) {
    if (abortController && abortController.signal && abortController.signal.aborted) {
      return Promise.reject(new DOMException('aborted', 'AbortError'));
    }
    var w = getWorker();
    if (!w) return Promise.reject(new Error('no worker'));
    return new Promise(function (resolve, reject) {
      var id = nextId++;
      var signal = abortController && abortController.signal;
      var cleanup = null;
      if (signal) {
        var onAbort = function () {
          if (!pending.has(id)) return;
          pending.delete(id);
          w.postMessage({ type: 'abort', id: id });
          reject(new DOMException('aborted', 'AbortError'));
        };
        signal.addEventListener('abort', onAbort, { once: true });
        cleanup = function () { signal.removeEventListener('abort', onAbort); };
      }
      pending.set(id, { resolve: resolve, reject: reject, cleanup: cleanup });
      w.postMessage({ id: id, url: url, radius: radius, encode: encode, forceCanvas: !!forceCanvas, lowPriority: !!lowPriority });
    });
  }

  // ------------------------------------------------------------- tiles
  var template = null; // https://…/{z}/{x}/{y}.webp
  var tiles = new Map(); // 'z/x/y' → {w, h, heights} (filtered metres)
  var loading = new Map(); // 'z/x/y' → Promise
  var activeProtocol = new Set(); // 'z/x/y' currently fetched by MapLibre
  var readyBitmaps = new Map(); // 'z/x/y' → pre-filtered ImageBitmap (0 ms handoff)
  var warming = new Map(); // 'z/x/y' → Promise<ImageBitmap | null>
  var MAX_READY_BITMAPS = 32;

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

  function storeBitmap(key, bitmap) {
    if (!bitmap) return;
    var prev = readyBitmaps.get(key);
    if (prev && prev !== bitmap && prev.close) prev.close();
    readyBitmaps.delete(key);
    readyBitmaps.set(key, bitmap);
    while (readyBitmaps.size > MAX_READY_BITMAPS) {
      var oldestKey = readyBitmaps.keys().next().value;
      var oldest = readyBitmaps.get(oldestKey);
      readyBitmaps.delete(oldestKey);
      if (oldest && oldest.close) oldest.close();
    }
  }

  function takeBitmap(key) {
    var bmp = readyBitmaps.get(key);
    if (!bmp) return null;
    readyBitmaps.delete(key);
    return bmp;
  }

  function fill(z, x, y) {
    return template.replace('{z}', z).replace('{x}', x).replace('{y}', y);
  }

  /// Loads one tile into the height cache (no PNG): for the camera guard.
  function want(z, x, y) {
    var key = z + '/' + x + '/' + y;
    if (tiles.has(key) || loading.has(key) || activeProtocol.has(key) || warming.has(key) || !template) return;
    var p = run(fill(z, x, y), radiusFor(z, y), false, false, null, true).then(function (data) {
      remember(key, data);
    }).catch(function () {}).then(function () { loading.delete(key); });
    loading.set(key, p);
  }

  /// Pre-fetches and pre-filters one DEM tile in the worker pool at low
  /// priority so MapLibre receives the ready ImageBitmap in ~0 ms on arrival.
  function warm(z, x, y) {
    if (!template || !getWorker()) return Promise.resolve();
    var key = z + '/' + x + '/' + y;
    if (readyBitmaps.has(key) || activeProtocol.has(key)) return Promise.resolve();
    var inFlight = warming.get(key);
    if (inFlight) return inFlight;
    if (warming.size >= 2) return Promise.resolve();
    var p = run(fill(z, x, y), radiusFor(z, y), true, false, null, true).then(function (data) {
      remember(key, data);
      if (data.image) storeBitmap(key, data.image);
    }).catch(function () {}).then(function () {
      warming.delete(key);
    });
    warming.set(key, p);
    return p;
  }

  /// MapLibre protocol: aurora-dem://host/{z}/{x}/{y}.webp
  function protocol(params, abortController) {
    var url = 'https://' + params.url.slice(PREFIX.length);
    var m = /\/(\d+)\/(\d+)\/(\d+)\.[a-z]+(\?|$)/.exec(url);
    var z = m ? +m[1] : 0, x = m ? +m[2] : 0, y = m ? +m[3] : 0;
    var key = m ? z + '/' + x + '/' + y : null;
    if (key) {
      var ready = takeBitmap(key);
      if (ready) return Promise.resolve({ data: ready });
      var inFlight = warming.get(key);
      if (inFlight) {
        return inFlight.then(function () {
          if (abortController && abortController.signal && abortController.signal.aborted) {
            throw new DOMException('aborted', 'AbortError');
          }
          var hit = takeBitmap(key);
          if (hit) return { data: hit };
          return protocol(params, abortController);
        });
      }
      activeProtocol.add(key);
    }
    return run(url, m ? radiusFor(z, y) : 0, true, false, abortController, false).then(function (data) {
      if (key) {
        activeProtocol.delete(key);
        remember(key, data);
      }
      return { data: data.image };
    }, function (err) {
      if (key) activeProtocol.delete(key);
      if (err && err.name === 'AbortError') throw err;
      // No worker, or no way to read pixels exactly: the original tile
      // (MapLibre reads it safely itself) still gives terrain.
      return fetch(url, { signal: abortController && abortController.signal }).then(function (res) {
        if (!res.ok) throw new Error('HTTP ' + res.status);
        return res.arrayBuffer();
      }).then(function (buffer) { return { data: buffer }; });
    });
  }

  /// Filtered ground height (metres, no exaggeration) or NaN if unknown.
  /// Starts loading the tile at [z] when it is missing unless [noFetch] is set.
  function sample(lng, lat, z, noFetch) {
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
      if (zz === z && !t && !noFetch) want(zz, x, y);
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
    warm: warm,
    /// Debug: decode one tile ({w, h, heights}), optionally via a canvas.
    _run: function (url, forceCanvas) { return run(url, 0, false, forceCanvas); },
  };
})();
