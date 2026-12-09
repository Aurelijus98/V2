// Aurora Globe: a monospace font for map labels (web).
//
// The free glyph server (OpenFreeMap) has only Noto Sans. Labels set in
// the font stack "Aurora Mono" are drawn here instead: the device's own
// monospace font (SF Mono, Menlo, Consolas, Roboto Mono, DejaVu Sans
// Mono…) is rendered to a canvas and turned into the signed-distance glyphs
// MapLibre expects (the TinySDF method), packed as a glyph PBF. Every other
// font stack goes to the glyph server as before. Where canvas reads are
// distorted (anti-fingerprinting), Noto Sans stands in.
(function () {
  'use strict';

  var PREFIX = 'aurora-glyphs://';
  var MONO = 'Aurora Mono';
  var FALLBACK = 'Noto Sans Regular';
  var FAMILY = 'ui-monospace, "SF Mono", SFMono-Regular, Menlo, Consolas, "Roboto Mono", ' +
    '"DejaVu Sans Mono", "Liberation Mono", monospace';
  var SIZE = 24, BUFFER = 3, RADIUS = 8, CUTOFF = 0.25;
  var INF = 1e20;

  // ---------------------------------------------------- signed distance
  function edt1d(grid, offset, stride, length, f, v, z) {
    v[0] = 0; z[0] = -INF; z[1] = INF; f[0] = grid[offset];
    for (var q = 1, k = 0, s = 0; q < length; q++) {
      f[q] = grid[offset + q * stride];
      var q2 = q * q;
      do {
        var r = v[k];
        s = (f[q] - f[r] + q2 - r * r) / (q - r) / 2;
      } while (s <= z[k] && --k > -1);
      k++; v[k] = q; z[k] = s; z[k + 1] = INF;
    }
    for (var p = 0, kk = 0; p < length; p++) {
      while (z[kk + 1] < p) kk++;
      var rr = v[kk], d = p - rr;
      grid[offset + p * stride] = f[rr] + d * d;
    }
  }

  function edt(data, x0, y0, width, height, gridSize, f, v, z) {
    for (var x = x0; x < x0 + width; x++) edt1d(data, y0 * gridSize + x, gridSize, height, f, v, z);
    for (var y = y0; y < y0 + height; y++) edt1d(data, y * gridSize + x0, 1, width, f, v, z);
  }

  var sdf = null;
  function renderer() {
    if (sdf) return sdf;
    var size = SIZE + BUFFER * 4;
    var canvas = typeof OffscreenCanvas !== 'undefined'
      ? new OffscreenCanvas(size, size)
      : Object.assign(document.createElement('canvas'), { width: size, height: size });
    var ctx = canvas.getContext('2d', { willReadFrequently: true });
    ctx.font = SIZE + 'px ' + FAMILY;
    ctx.textBaseline = 'alphabetic';
    ctx.textAlign = 'left';
    ctx.fillStyle = 'black';
    sdf = {
      ctx: ctx, size: size,
      outer: new Float64Array(size * size), inner: new Float64Array(size * size),
      f: new Float64Array(size), z: new Float64Array(size + 1), v: new Uint16Array(size),
    };
    return sdf;
  }

  function glyph(code) {
    var r = renderer(), ctx = r.ctx, ch = String.fromCharCode(code);
    var m = ctx.measureText(ch);
    var top = Math.ceil(m.actualBoundingBoxAscent);
    var gw = Math.max(0, Math.min(SIZE - BUFFER, Math.ceil(m.actualBoundingBoxRight - m.actualBoundingBoxLeft)));
    var gh = Math.max(0, Math.min(SIZE - BUFFER, top + Math.ceil(m.actualBoundingBoxDescent)));
    var w = gw + 2 * BUFFER, h = gh + 2 * BUFFER;
    var data = new Uint8Array(Math.max(0, w * h));
    var out = { id: code, bitmap: data, width: gw, height: gh, left: 0, top: top - 27, advance: Math.round(m.width) };
    if (!gw || !gh) { out.bitmap = new Uint8Array(0); return out; }
    ctx.clearRect(BUFFER, BUFFER, gw, gh);
    ctx.fillText(ch, BUFFER, BUFFER + top);
    var img = ctx.getImageData(BUFFER, BUFFER, gw, gh).data;
    var len = w * h;
    r.outer.fill(INF, 0, len);
    r.inner.fill(0, 0, len);
    for (var y = 0; y < gh; y++) {
      for (var x = 0; x < gw; x++) {
        var a = img[4 * (y * gw + x) + 3] / 255;
        if (a === 0) continue;
        var j = (y + BUFFER) * w + x + BUFFER;
        if (a === 1) { r.outer[j] = 0; r.inner[j] = INF; } else {
          var d = 0.5 - a;
          r.outer[j] = d > 0 ? d * d : 0;
          r.inner[j] = d < 0 ? d * d : 0;
        }
      }
    }
    edt(r.outer, 0, 0, w, h, w, r.f, r.v, r.z);
    edt(r.inner, BUFFER, BUFFER, gw, gh, w, r.f, r.v, r.z);
    for (var i = 0; i < len; i++) {
      var dist = Math.sqrt(r.outer[i]) - Math.sqrt(r.inner[i]);
      data[i] = Math.max(0, Math.min(255, Math.round(255 - 255 * (dist / RADIUS + CUTOFF))));
    }
    return out;
  }

  // -------------------------------------------------------------- PBF
  function Writer() { this.b = []; }
  Writer.prototype.varint = function (n) {
    n = n >>> 0;
    while (n > 127) { this.b.push((n & 127) | 128); n >>>= 7; }
    this.b.push(n);
  };
  Writer.prototype.tag = function (field, type) { this.varint((field << 3) | type); };
  Writer.prototype.uint = function (field, n) { this.tag(field, 0); this.varint(n); };
  Writer.prototype.sint = function (field, n) { this.tag(field, 0); this.varint((n << 1) ^ (n >> 31)); };
  Writer.prototype.bytes = function (field, arr) {
    this.tag(field, 2);
    this.varint(arr.length);
    for (var i = 0; i < arr.length; i++) this.b.push(arr[i]);
  };
  Writer.prototype.string = function (field, s) { this.bytes(field, new TextEncoder().encode(s)); };

  function pbf(name, start, end) {
    var stack = new Writer();
    stack.string(1, name);
    stack.string(2, start + '-' + end);
    for (var code = Math.max(start, 32); code <= end && code < 256; code++) {
      if (code >= 127 && code < 160) continue;
      var g = glyph(code);
      var w = new Writer();
      w.uint(1, g.id);
      if (g.bitmap.length) w.bytes(2, g.bitmap);
      w.uint(3, g.width);
      w.uint(4, g.height);
      w.sint(5, g.left);
      w.sint(6, g.top);
      w.uint(7, g.advance);
      stack.bytes(3, w.b);
    }
    var root = new Writer();
    root.bytes(1, stack.b);
    return new Uint8Array(root.b).buffer;
  }

  var exact = null;
  function canvasExact() {
    if (exact !== null) return exact;
    exact = false;
    try {
      var c = typeof OffscreenCanvas !== 'undefined' ? new OffscreenCanvas(5, 5)
        : Object.assign(document.createElement('canvas'), { width: 5, height: 5 });
      var ctx = c.getContext('2d', { willReadFrequently: true });
      for (var t = 0; t < 25; t++) {
        var n = t * 4;
        ctx.fillStyle = 'rgb(' + n + ',' + (n + 1) + ',' + (n + 2) + ')';
        ctx.fillRect(t % 5, Math.floor(t / 5), 1, 1);
      }
      var d = ctx.getImageData(0, 0, 5, 5).data;
      exact = true;
      for (var i = 0; i < 100; i++) if (i % 4 !== 3 && d[i] !== i) { exact = false; break; }
    } catch (e) { exact = false; }
    return exact;
  }

  var made = new Map();

  function fetchPbf(url, abortController) {
    return fetch(url, { signal: abortController && abortController.signal }).then(function (res) {
      if (!res.ok) throw new Error('HTTP ' + res.status);
      return res.arrayBuffer();
    }).then(function (data) { return { data: data }; });
  }

  function protocol(params, abortController) {
    var url = 'https://' + params.url.slice(PREFIX.length);
    var m = /\/([^/]+)\/(\d+)-(\d+)\.pbf/.exec(url);
    var stack = m ? decodeURIComponent(m[1]) : '';
    if (!m || stack.split(',')[0].trim() !== MONO) return fetchPbf(url, abortController);
    var start = +m[2], end = +m[3];
    if (!canvasExact()) {
      return fetchPbf(url.replace(m[1], encodeURIComponent(FALLBACK)), abortController);
    }
    var key = start + '-' + end;
    if (!made.has(key)) {
      try { made.set(key, pbf(MONO, start, end)); } catch (e) {
        return fetchPbf(url.replace(m[1], encodeURIComponent(FALLBACK)), abortController);
      }
    }
    return Promise.resolve({ data: made.get(key).slice(0) });
  }

  globalThis.AuroraGlyphs = {
    font: MONO,
    install: function () {
      if (this.installed) return;
      this.installed = true;
      maplibregl.addProtocol('aurora-glyphs', protocol);
    },
    /// The style's glyph URL for a https template.
    url: function (template) { return template.replace(/^https:\/\//, PREFIX); },
  };
})();
