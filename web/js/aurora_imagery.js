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
// Checked on twelve regions (Tanzania, Lithuania, Sahara, Amazon, …): the
// colour difference at the line drops from 22 to 7 levels on average.
//
// The work runs in a worker. Where pixels cannot be read exactly (no
// VideoFrame and a distorted canvas, see aurora_terrain.js) tiles pass
// through untouched.
(function () {
  'use strict';

  var PREFIX = 'aurora-sat://';
  var CELL_Z = 8;
  var SAMPLE_Z = 12;
  var SAMPLES = 3; // per side: 9 samples a cell
  var CELL_JOBS = 3; // cells measured at once
  var MAX_CELLS = 600;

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
    function pixels(url) {
      return fetch(url, { credentials: 'same-origin' }).then(function (res) {
        if (!res.ok) throw new Error('HTTP ' + res.status);
        return res.blob();
      }).then(function (blob) {
        return createImageBitmap(blob);
      }).then(function (bitmap) {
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
      var jobs = [pixels(msg.lo)].concat(msg.hi.map(function (s) {
        return pixels(s.url).catch(function () { return null; });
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
        // Pairs far off the usual brightness step (a cloud, a coast that
        // moved, a new reservoir) are left out.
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

    /// The tile with each pixel corrected by the four nearest cells.
    function correctTile(msg) {
      return pixels(msg.url).then(function (t) {
        var f = msg.field, s = msg.strength, cells = f.cells;
        var w = t.w, h = t.h, px = t.px;
        var ok = [], G = [], O = [];
        for (var c = 0; c < 4; c++) {
          var cell = cells[c];
          ok.push(cell && cell.ok ? 1 : 0);
          G.push(cell && cell.ok ? cell.g : [1, 1, 1]);
          O.push(cell && cell.ok ? cell.o : [0, 0, 0]);
        }
        if (ok[0] + ok[1] + ok[2] + ok[3] > 0) {
          for (var y = 0; y < h; y++) {
            var fv = Math.max(0, Math.min(1, (f.y + (y + 0.5) / h) / f.n - 0.5 - f.b0));
            for (var x = 0; x < w; x++) {
              var fu = Math.max(0, Math.min(1, (f.x + (x + 0.5) / w) / f.n - 0.5 - f.a0));
              var w0 = (1 - fu) * (1 - fv) * ok[0], w1 = fu * (1 - fv) * ok[1];
              var w2 = (1 - fu) * fv * ok[2], w3 = fu * fv * ok[3];
              var sum = w0 + w1 + w2 + w3;
              if (sum <= 0) continue;
              w0 /= sum; w1 /= sum; w2 /= sum; w3 /= sum;
              var i = (y * w + x) * 4;
              for (c = 0; c < 3; c++) {
                var g = w0 * G[0][c] + w1 * G[1][c] + w2 * G[2][c] + w3 * G[3][c];
                var o = w0 * O[0][c] + w1 * O[1][c] + w2 * O[2][c] + w3 * O[3][c];
                px[i + c] = (1 + s * (g - 1)) * px[i + c] + s * o;
              }
            }
          }
        }
        return createImageBitmap(new ImageData(px, w, h));
      });
    }

    self.onmessage = function (e) {
      var msg = e.data;
      var job = msg.type === 'cell' ? measureCell(msg) : correctTile(msg);
      job.then(function (result) {
        if (msg.type === 'cell') self.postMessage({ id: msg.id, result: result });
        else self.postMessage({ id: msg.id, image: result }, [result]);
      }).catch(function (err) {
        self.postMessage({ id: msg.id, error: String(err && err.message || err) });
      });
    };
  } + ')();';

  var workers = null;
  var rr = 0;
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
          if (!job) return;
          pending.delete(e.data.id);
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
    // Keep worker[0] dedicated for visible tile corrections while background
    // cell calibrations use the remaining workers so visible tiles never wait.
    if (pool.length >= 2) {
      if (preferTile) return pool[0];
      return pool[1 + ((rr++) % (pool.length - 1))];
    }
    return pool[0];
  }

  function run(msg) {
    var w = getWorker(msg.type === 'tile');
    if (!w) return Promise.reject(new Error('no worker'));
    return new Promise(function (resolve, reject) {
      msg.id = nextId++;
      pending.set(msg.id, { resolve: resolve, reject: reject });
      w.postMessage(msg);
    });
  }

  // ------------------------------------------------------------- cells
  var template = null; // https://…/tile/{z}/{y}/{x}…
  var cells = new Map(); // 'a/b' → Promise<{ok, g, o}>
  var queue = [];
  var active = 0;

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
          job.resolve(result);
          pump();
        }.bind(null, job));
    }
  }

  /// Colour correction of zoom-8 cell (a, b), measured once.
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

  function protocol(params, abortController) {
    var url = 'https://' + params.url.slice(PREFIX.length);
    var m = /\/tile\/(\d+)\/(\d+)\/(\d+)/.exec(url);
    var z = m ? +m[1] : -1;
    var s = m ? strength(z) : 0;
    if (s <= 0 || !getWorker()) return plain(url, abortController);
    var y = +m[2], x = +m[3];
    return field(z, x, y).then(function (f) {
      if (abortController && abortController.signal.aborted) throw new DOMException('aborted', 'AbortError');
      return run({ type: 'tile', url: url, field: f, strength: s });
    }).then(function (r) {
      return { data: r.image };
    }, function (err) {
      var msg = String(err && err.message || err);
      // A missing tile stays missing; anything else gets the plain tile.
      if (err && err.name === 'AbortError') throw err;
      if (msg.indexOf('HTTP ') === 0) throw err;
      return plain(url, abortController);
    });
  }

  /// Starts measuring the cells around a place (ahead of a flight).
  function warm(lng, lat) {
    if (!template || !getWorker()) return;
    var n = 1 << CELL_Z;
    var sn = Math.sin(Math.max(-85, Math.min(85, lat)) * Math.PI / 180);
    var u = (lng + 180) / 360 * n - 0.5;
    var v = (0.5 - Math.log((1 + sn) / (1 - sn)) / (4 * Math.PI)) * n - 0.5;
    var a = Math.floor(u), b = Math.floor(v);
    for (var db = 0; db <= 1; db++) for (var da = 0; da <= 1; da++) cell(a + da, b + db);
  }

  globalThis.AuroraImagery = {
    /// Registers the protocol for an Esri-style template ({z}/{y}/{x}).
    install: function (tilesTemplate) {
      if (template) return;
      template = tilesTemplate;
      maplibregl.addProtocol('aurora-sat', protocol);
    },
    /// The style's tile URL for a https template.
    url: function (tilesTemplate) { return tilesTemplate.replace(/^https:\/\//, PREFIX); },
    warm: warm,
    /// Debug: the measured correction of a cell.
    _cell: function (a, b) { return cell(a, b); },
  };
})();
