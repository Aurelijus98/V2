// Aurora Globe: one colour for the satellite photo at every zoom.
//
// Esri World Imagery is two products: up to zoom 11 one global mosaic
// (TerraColor: yellower, less blue, its own season), from zoom 12 local
// photos (Vivid). A tilted map shows both at once, near tiles at 12+ and far
// ones at 11 and below, with a hard line between them: green before it,
// brown behind it.
//
// Here the zoom 9-11 tiles are brought to the Vivid colours of their region.
// The world is cut into zoom-8 cells (~150 km); for each cell the mosaic is
// compared with nine Vivid zoom-12 samples spread over it, giving a gain and
// an offset per channel (mean and contrast matched, pairs a cloud or a coast
// moved left out). A tile's pixels are then corrected with those of the four
// nearest cells, blended smoothly, so no cell or tile edge shows. Zoom 9 gets
// half of the correction, zoom 8 and below none: the far steps stay small.
//
// Measured cells persist in localStorage so revisited regions calibrate in
// 0 ms with 0 extra HTTP requests; background cell samples fetch at low
// priority so visible tiles never wait, and stale tile corrections abort on
// rapid zoom.
(function () {
  'use strict';

  var PREFIX = 'aurora-sat://';
  var STORAGE_KEY = 'aurora_sat_cells_v1';
  var CELL_Z = 8;
  var SAMPLE_Z = 12;
  var SAMPLES = 3; // per side: 9 samples a cell
  var CELL_JOBS = 2; // background cells measured at once (low priority)
  var MAX_CELLS = 400;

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

    function read(bitmap) {
      function canvas() {
        if (canvasDistorted()) return Promise.reject(new Error('distorted canvas'));
        var ctx = new OffscreenCanvas(bitmap.width, bitmap.height).getContext('2d', { willReadFrequently: true });
        ctx.drawImage(bitmap, 0, 0);
        return Promise.resolve(ctx.getImageData(0, 0, bitmap.width, bitmap.height).data);
      }
      if (typeof VideoFrame === 'undefined') return canvas();
      return readVideoFrame(bitmap).catch(canvas);
    }

    /// {w, h, px: RGBA bytes} of the tile at [url].
    function pixels(url, signal, lowPriority) {
      var init = { credentials: 'same-origin' };
      if (signal) init.signal = signal;
      if (lowPriority) init.priority = 'low';
      return fetch(url, init).then(function (res) {
        if (!res.ok) throw new Error('HTTP ' + res.status);
        return res.blob();
      }).then(function (blob) {
        if (signal && signal.aborted) throw new DOMException('aborted', 'AbortError');
        return createImageBitmap(blob);
      }).then(function (bitmap) {
        if (signal && signal.aborted) { bitmap.close(); throw new DOMException('aborted', 'AbortError'); }
        return read(bitmap).then(function (px) {
          var out = { w: bitmap.width, h: bitmap.height, px: px };
          bitmap.close();
          return out;
        }, function (err) { bitmap.close(); throw err; });
      });
    }

    /// Gain and offset per channel taking the mosaic to the photos of one
    /// cell: {ok, g: [r, g, b], o: [r, g, b]}.
    function measureCell(msg) {
      var jobs = [pixels(msg.lo, null, true)].concat(msg.hi.map(function (s) {
        return pixels(s.url, null, true).catch(function () { return null; });
      }));
      return Promise.all(jobs).then(function (all) {
        var lo = all[0], blk = msg.block;
        var L = [], H = [];
        for (var s = 0; s < msg.hi.length; s++) {
          var hi = all[s + 1];
          if (!hi || hi.w % blk || hi.h !== hi.w) continue;
          var f = hi.w / blk, area = f * f;
          var ox = msg.hi[s].sx * blk, oy = msg.hi[s].sy * blk;
          for (var by = 0; by < blk; by++) {
            for (var bx = 0; bx < blk; bx++) {
              var r = 0, g = 0, b = 0;
              for (var yy = by * f; yy < (by + 1) * f; yy++) {
                for (var xx = bx * f, i = (yy * hi.w + xx) * 4; xx < (bx + 1) * f; xx++, i += 4) {
                  r += hi.px[i]; g += hi.px[i + 1]; b += hi.px[i + 2];
                }
              }
              var j = ((oy + by) * lo.w + ox + bx) * 4;
              H.push(r / area, g / area, b / area);
              L.push(lo.px[j], lo.px[j + 1], lo.px[j + 2]);
            }
          }
        }
        var n = L.length / 3;
        if (n < msg.minPairs) return { ok: false };
        var d = new Float32Array(n);
        for (var k = 0; k < n; k++) {
          d[k] = (H[3 * k] + H[3 * k + 1] + H[3 * k + 2] - L[3 * k] - L[3 * k + 1] - L[3 * k + 2]) / 3;
        }
        var sorted = Float32Array.from(d).sort();
        var median = sorted[n >> 1];
        var cnt = 0, sl = [0, 0, 0], sh = [0, 0, 0], ql = [0, 0, 0], qh = [0, 0, 0];
        for (k = 0; k < n; k++) {
          if (Math.abs(d[k] - median) >= 60) continue;
          cnt++;
          for (var c = 0; c < 3; c++) {
            var a = L[3 * k + c], e = H[3 * k + c];
            sl[c] += a; sh[c] += e; ql[c] += a * a; qh[c] += e * e;
          }
        }
        if (cnt < msg.minPairs) return { ok: false };
        var gain = [1, 1, 1], off = [0, 0, 0];
        for (c = 0; c < 3; c++) {
          var ml = sl[c] / cnt, mh = sh[c] / cnt;
          var vl = Math.max(0, ql[c] / cnt - ml * ml), vh = Math.max(0, qh[c] / cnt - mh * mh);
          gain[c] = Math.max(0.75, Math.min(1.33, Math.sqrt(vh) / Math.max(1, Math.sqrt(vl))));
          off[c] = mh - gain[c] * ml;
        }
        return { ok: true, g: gain, o: off };
      });
    }

    /// The tile with each pixel corrected by the four nearest cells (scalar-hoisted).
    function correctTile(msg, signal) {
      return pixels(msg.url, signal, !!msg.lowPriority).then(function (t) {
        if (signal && signal.aborted) throw new DOMException('aborted', 'AbortError');
        var f = msg.field, s = msg.strength, cells = f.cells;
        var w = t.w, h = t.h, px = t.px;
        var c0 = cells[0], c1 = cells[1], c2 = cells[2], c3 = cells[3];
        var ok0 = c0 && c0.ok ? 1 : 0, ok1 = c1 && c1.ok ? 1 : 0;
        var ok2 = c2 && c2.ok ? 1 : 0, ok3 = c3 && c3.ok ? 1 : 0;
        if (ok0 + ok1 + ok2 + ok3 > 0) {
          var g0r = ok0 ? c0.g[0] : 1, g0g = ok0 ? c0.g[1] : 1, g0b = ok0 ? c0.g[2] : 1;
          var g1r = ok1 ? c1.g[0] : 1, g1g = ok1 ? c1.g[1] : 1, g1b = ok1 ? c1.g[2] : 1;
          var g2r = ok2 ? c2.g[0] : 1, g2g = ok2 ? c2.g[1] : 1, g2b = ok2 ? c2.g[2] : 1;
          var g3r = ok3 ? c3.g[0] : 1, g3g = ok3 ? c3.g[1] : 1, g3b = ok3 ? c3.g[2] : 1;
          var o0r = ok0 ? c0.o[0] : 0, o0g = ok0 ? c0.o[1] : 0, o0b = ok0 ? c0.o[2] : 0;
          var o1r = ok1 ? c1.o[0] : 0, o1g = ok1 ? c1.o[1] : 0, o1b = ok1 ? c1.o[2] : 0;
          var o2r = ok2 ? c2.o[0] : 0, o2g = ok2 ? c2.o[1] : 0, o2b = ok2 ? c2.o[2] : 0;
          var o3r = ok3 ? c3.o[0] : 0, o3g = ok3 ? c3.o[1] : 0, o3b = ok3 ? c3.o[2] : 0;
          var invN = 1 / f.n, invW = 1 / w, invH = 1 / h;
          var fx0 = f.x, fy0 = f.y, a0 = f.a0, b0 = f.b0;
          var oneMinusS = 1 - s;
          for (var y = 0; y < h; y++) {
            var fv = (fy0 + (y + 0.5) * invH) * invN - 0.5 - b0;
            if (fv < 0) fv = 0; else if (fv > 1) fv = 1;
            var ifv = 1 - fv;
            var row = y * w * 4;
            for (var x = 0; x < w; x++) {
              var fu = (fx0 + (x + 0.5) * invW) * invN - 0.5 - a0;
              if (fu < 0) fu = 0; else if (fu > 1) fu = 1;
              var ifu = 1 - fu;
              var w0 = ifu * ifv * ok0, w1 = fu * ifv * ok1;
              var w2 = ifu * fv * ok2, w3 = fu * fv * ok3;
              var sum = w0 + w1 + w2 + w3;
              if (sum <= 0) continue;
              var invSum = 1 / sum;
              w0 *= invSum; w1 *= invSum; w2 *= invSum; w3 *= invSum;
              var i = row + x * 4;
              var gr = w0 * g0r + w1 * g1r + w2 * g2r + w3 * g3r;
              var gg = w0 * g0g + w1 * g1g + w2 * g2g + w3 * g3g;
              var gb = w0 * g0b + w1 * g1b + w2 * g2b + w3 * g3b;
              var or = w0 * o0r + w1 * o1r + w2 * o2r + w3 * o3r;
              var og = w0 * o0g + w1 * o1g + w2 * o2g + w3 * o3g;
              var ob = w0 * o0b + w1 * o1b + w2 * o2b + w3 * o3b;
              px[i] = (oneMinusS + s * gr) * px[i] + s * or;
              px[i + 1] = (oneMinusS + s * gg) * px[i + 1] + s * og;
              px[i + 2] = (oneMinusS + s * gb) * px[i + 2] + s * ob;
            }
          }
        }
        return createImageBitmap(new ImageData(px, w, h));
      });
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
      var ctrl = msg.type === 'tile' && typeof AbortController !== 'undefined' ? new AbortController() : null;
      if (ctrl) aborts.set(msg.id, ctrl);
      var job = msg.type === 'cell' ? measureCell(msg) : correctTile(msg, ctrl ? ctrl.signal : null);
      job.then(function (result) {
        if (ctrl) aborts.delete(msg.id);
        if (ctrl && ctrl.signal.aborted) {
          if (result && result.close) result.close();
          return;
        }
        if (msg.type === 'cell') self.postMessage({ id: msg.id, result: result });
        else self.postMessage({ id: msg.id, image: result }, [result]);
      }).catch(function (err) {
        if (ctrl) aborts.delete(msg.id);
        if (err && err.name === 'AbortError') return;
        self.postMessage({ id: msg.id, error: String(err && err.message || err) });
      });
    };
  } + ')();';

  var workers = null;
  var tileRR = 0;
  var nextId = 1;
  var pending = new Map();

  function ensureWorkers() {
    if (workers !== null) return workers;
    try {
      if (typeof OffscreenCanvas === 'undefined' || typeof createImageBitmap === 'undefined') {
        throw new Error('no OffscreenCanvas');
      }
      var src = URL.createObjectURL(new Blob([WORKER_SRC], { type: 'text/javascript' }));
      var count = Math.max(2, Math.min(3, Math.floor((navigator.hardwareConcurrency || 4) / 2)));
      workers = [];
      for (var i = 0; i < count; i++) {
        var w = new Worker(src);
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
    return workers;
  }

  function getWorker(preferTile) {
    var pool = ensureWorkers();
    if (!pool) return false;
    // Dedicate the last worker to low-priority cell calibrations and spread
    // visible tile corrections across all remaining workers.
    if (pool.length >= 2) {
      if (preferTile) {
        var tileCount = pool.length - 1;
        return pool[(tileRR++) % tileCount];
      }
      return pool[pool.length - 1];
    }
    return pool[0];
  }

  function run(msg, abortController) {
    if (abortController && abortController.signal && abortController.signal.aborted) {
      return Promise.reject(new DOMException('aborted', 'AbortError'));
    }
    var w = getWorker(msg.type === 'tile');
    if (!w) return Promise.reject(new Error('no worker'));
    return new Promise(function (resolve, reject) {
      var id = nextId++;
      msg.id = id;
      var signal = abortController && abortController.signal;
      var cleanup = null;
      if (signal && msg.type === 'tile') {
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
      w.postMessage(msg);
    });
  }

  // ------------------------------------------------------------- cells
  var template = null; // https://…/tile/{z}/{y}/{x}…
  var cells = new Map(); // 'a/b' → Promise<{ok, g, o}>
  var saved = Object.create(null); // persisted compact map: 'a/b' → [g0,g1,g2,o0,o1,o2]
  var saveTimer = null;
  var queue = [];
  var active = 0;

  function loadPersisted() {
    try {
      var raw = globalThis.localStorage && localStorage.getItem(STORAGE_KEY);
      if (!raw) return;
      var parsed = JSON.parse(raw);
      if (!parsed || typeof parsed !== 'object') return;
      var keys = Object.keys(parsed);
      for (var i = 0; i < keys.length && i < MAX_CELLS; i++) {
        var k = keys[i], v = parsed[k];
        if (!Array.isArray(v) || v.length !== 6) continue;
        saved[k] = v;
        cells.set(k, Promise.resolve({ ok: true, g: [v[0], v[1], v[2]], o: [v[3], v[4], v[5]] }));
      }
    } catch (e) { /* private mode or unavailable */ }
  }

  function scheduleSave() {
    if (saveTimer) return;
    saveTimer = setTimeout(function () {
      saveTimer = null;
      try {
        if (!globalThis.localStorage) return;
        var keys = Object.keys(saved);
        if (keys.length > MAX_CELLS) {
          for (var i = 0; i < keys.length - MAX_CELLS; i++) delete saved[keys[i]];
        }
        localStorage.setItem(STORAGE_KEY, JSON.stringify(saved));
      } catch (e) { /* quota exceeded or private mode */ }
    }, 1500);
  }

  function r3(v) { return Math.round(v * 1000) / 1000; }

  function fill(z, x, y) {
    return template.replace('{z}', z).replace('{x}', x).replace('{y}', y);
  }

  function pump() {
    while (active < CELL_JOBS && queue.length) {
      var job = queue.shift();
      active++;
      run(job.msg).then(function (r) { return r.result; }, function () { return { ok: false }; })
        .then(function (job, result) {
          active--;
          if (result && result.ok && job.key) {
            saved[job.key] = [
              r3(result.g[0]), r3(result.g[1]), r3(result.g[2]),
              r3(result.o[0]), r3(result.o[1]), r3(result.o[2]),
            ];
            scheduleSave();
          }
          job.resolve(result);
          pump();
        }.bind(null, job));
    }
  }

  /// Colour correction of zoom-8 cell (a, b), measured once (or loaded from cache).
  function cell(a, b) {
    var n = 1 << CELL_Z;
    a = ((a % n) + n) % n;
    b = Math.max(0, Math.min(n - 1, b));
    var key = a + '/' + b;
    var known = cells.get(key);
    if (known) return known;
    var k = 1 << (SAMPLE_Z - CELL_Z);
    var hi = [];
    for (var i = 0; i < SAMPLES; i++) {
      for (var j = 0; j < SAMPLES; j++) {
        var sx = Math.floor((i + 0.5) * k / SAMPLES), sy = Math.floor((j + 0.5) * k / SAMPLES);
        hi.push({ url: fill(SAMPLE_Z, a * k + sx, b * k + sy), sx: sx, sy: sy });
      }
    }
    var block = 256 / k;
    var p = new Promise(function (resolve) {
      queue.push({
        key: key,
        resolve: resolve,
        msg: { type: 'cell', lo: fill(CELL_Z, a, b), hi: hi, block: block, minPairs: SAMPLES * SAMPLES * block * block / 4 },
      });
      pump();
    });
    cells.set(key, p);
    if (cells.size > MAX_CELLS) cells.delete(cells.keys().next().value);
    return p;
  }

  /// How much of the correction a tile at zoom [z] gets.
  function strength(z) {
    if (z >= SAMPLE_Z || z <= CELL_Z) return 0;
    return z === CELL_Z + 1 ? 0.5 : 1;
  }

  /// The four cells around tile (z, x, y) and where the tile lies between
  /// their centres. Every tile above zoom 8 lies in one quarter of a cell,
  /// so the same four serve all its pixels.
  function field(z, x, y) {
    var n = 1 << (z - CELL_Z);
    var a0 = Math.floor((x + 0.5) / n - 0.5), b0 = Math.floor((y + 0.5) / n - 0.5);
    return Promise.all([cell(a0, b0), cell(a0 + 1, b0), cell(a0, b0 + 1), cell(a0 + 1, b0 + 1)])
      .then(function (cs) { return { n: n, x: x, y: y, a0: a0, b0: b0, cells: cs }; });
  }

  function plain(url, abortController) {
    return fetch(url, { credentials: 'same-origin', signal: abortController && abortController.signal })
      .then(function (res) {
        if (!res.ok) throw new Error('HTTP ' + res.status);
        return res.arrayBuffer();
      }).then(function (data) { return { data: data }; });
  }

  var readyTiles = new Map(); // 'z/x/y' → pre-corrected ImageBitmap
  var warmingTiles = new Map(); // 'z/x/y' → Promise
  var MAX_READY_TILES = 32;

  function storeReadyTile(key, bitmap) {
    if (!bitmap) return;
    var prev = readyTiles.get(key);
    if (prev && prev !== bitmap && prev.close) prev.close();
    readyTiles.delete(key);
    readyTiles.set(key, bitmap);
    while (readyTiles.size > MAX_READY_TILES) {
      var oldestKey = readyTiles.keys().next().value;
      var oldest = readyTiles.get(oldestKey);
      readyTiles.delete(oldestKey);
      if (oldest && oldest.close) oldest.close();
    }
  }

  function takeReadyTile(key) {
    var bmp = readyTiles.get(key);
    if (!bmp) return null;
    readyTiles.delete(key);
    return bmp;
  }

  /// Pre-calibrates and pre-corrects a z9–11 tile at low priority so MapLibre
  /// receives the colour-matched ImageBitmap in ~0 ms when zooming in/out.
  function warmTile(z, x, y) {
    var s = strength(z);
    if (!template || s <= 0 || !getWorker(false)) return Promise.resolve();
    var key = z + '/' + x + '/' + y;
    if (readyTiles.has(key)) return Promise.resolve();
    var inFlight = warmingTiles.get(key);
    if (inFlight) return inFlight;
    if (warmingTiles.size >= 2) return Promise.resolve();
    var url = fill(z, x, y);
    var p = field(z, x, y).then(function (f) {
      return run({ type: 'tile', url: url, field: f, strength: s, lowPriority: true });
    }).then(function (r) {
      if (r && r.image) storeReadyTile(key, r.image);
    }).catch(function () {}).then(function () {
      warmingTiles.delete(key);
    });
    warmingTiles.set(key, p);
    return p;
  }

  function protocol(params, abortController) {
    var url = 'https://' + params.url.slice(PREFIX.length);
    var m = /\/tile\/(\d+)\/(\d+)\/(\d+)/.exec(url);
    var z = m ? +m[1] : -1;
    var s = m ? strength(z) : 0;
    if (s <= 0 || !getWorker(true)) return plain(url, abortController);
    var y = +m[2], x = +m[3];
    var key = z + '/' + x + '/' + y;
    var ready = takeReadyTile(key);
    if (ready) return Promise.resolve({ data: ready });
    var inFlight = warmingTiles.get(key);
    if (inFlight) {
      return inFlight.then(function () {
        if (abortController && abortController.signal && abortController.signal.aborted) {
          throw new DOMException('aborted', 'AbortError');
        }
        var hit = takeReadyTile(key);
        if (hit) return { data: hit };
        return protocol(params, abortController);
      });
    }
    return field(z, x, y).then(function (f) {
      if (abortController && abortController.signal.aborted) throw new DOMException('aborted', 'AbortError');
      return run({ type: 'tile', url: url, field: f, strength: s }, abortController);
    }).then(function (r) {
      return { data: r.image };
    }, function (err) {
      var msg = String(err && err.message || err);
      // A missing or aborted tile stays missing/aborted; anything else gets the plain tile.
      if (err && err.name === 'AbortError') throw err;
      if (msg.indexOf('HTTP ') === 0) throw err;
      return plain(url, abortController);
    });
  }

  /// Starts measuring the cells around a place (ahead of a flight or zoom-in).
  function warm(lng, lat) {
    if (!template || !getWorker(false)) return;
    var n = 1 << CELL_Z;
    var sn = Math.sin(Math.max(-85, Math.min(85, lat)) * Math.PI / 180);
    var u = (lng + 180) / 360 * n - 0.5;
    var v = (0.5 - Math.log((1 + sn) / (1 - sn)) / (4 * Math.PI)) * n - 0.5;
    var a = Math.floor(u), b = Math.floor(v);
    for (var db = 0; db <= 1; db++) for (var da = 0; da <= 1; da++) cell(a + da, b + db);
  }

  /// Pre-warms the z8 calibration cells around the map's centre as soon as the
  /// user enters regional zoom (z4.0–11.5), so z9–11 tiles are instant.
  function warmView(map) {
    if (!map || !template) return;
    var z = map.getZoom();
    if (z < 4.0 || z > 11.5) return;
    var c = map.getCenter();
    warm(c.lng, c.lat);
  }

  globalThis.AuroraImagery = {
    /// Registers the protocol for an Esri-style template ({z}/{y}/{x}).
    install: function (tilesTemplate) {
      if (template) return;
      template = tilesTemplate;
      loadPersisted();
      maplibregl.addProtocol('aurora-sat', protocol);
    },
    /// The style's tile URL for a https template.
    url: function (tilesTemplate) { return tilesTemplate.replace(/^https:\/\//, PREFIX); },
    warm: warm,
    warmView: warmView,
    warmTile: warmTile,
    /// Debug: the measured correction of a cell.
    _cell: function (a, b) { return cell(a, b); },
  };
})();
