// Aurora Globe: a living water surface over the satellite photo (web).
//
// A MapLibre custom layer (WebGL2) drawn over the OpenStreetMap water
// polygons (OpenFreeMap `water`) from map zoom 11, faded in over one zoom
// level. It never paints the water a flat blue: the photo underneath (its
// shallows, reefs, turquoise lagoons, river silt) stays visible, and the
// layer only adds what a photo cannot have:
//  * moving ripples: a tileable normal map, built once on the CPU, sampled
//    at two scales drifting in different directions;
//  * the sun on the water: a sharp glitter and a broad sheen from the app's
//    live sun (the same one that casts the shadows), so the glints move as
//    the camera moves, and the sky reflected more at grazing angles
//    (Fresnel), as real water does;
//  * surf: a thin band along sea and lake shores (not rivers) where foam
//    lines run in towards the beach or cliff and break up with noise.
// Waves flatten with distance (no shimmering far away) and the whole layer
// costs two texture reads and a little arithmetic per water pixel. Phones
// animate it at 30 (or 20) frames a second instead of 60.
//
// Lakes sit at their surface height (the lowest ground on their shore),
// the sea at 0 m; the ground and buildings in front hide them as they
// should (depth test against MapLibre's terrain).
(function () {
  'use strict';

  var START = 11.5; // map zoom where the surface starts…
  var FULL = 12.5; // …and where it is complete
  var REACH = 9000; // metres from the view centre with a surface (calm beyond)
  var BUDGET = 24; // ms per rebuild at most (nearest water first)
  var TEX = 256;
  var LIFT = 0.8; // metres above the ground model

  function smoothstep(a, b, x) {
    var t = Math.min(1, Math.max(0, (x - a) / (b - a)));
    return t * t * (3 - 2 * t);
  }

  function mul(a, b) {
    var o = new Float64Array(16);
    for (var c = 0; c < 4; c++) {
      for (var r = 0; r < 4; r++) {
        var s = 0;
        for (var k = 0; k < 4; k++) s += a[k * 4 + r] * b[c * 4 + k];
        o[c * 4 + r] = s;
      }
    }
    return o;
  }

  function hash(i, j) {
    var h = Math.imul(i | 0, 0x27d4eb2d) ^ Math.imul(j | 0, 0x165667b1);
    h = Math.imul(h ^ (h >>> 15), 0x85ebca6b);
    h ^= h >>> 13;
    return (h >>> 0) / 4294967296;
  }

  // ----------------------------------------------------------- normal map
  /// Tileable ripple normals (RGB): a wind sea of many small waves (most
  /// running with the wind, some across it, shorter ones weaker), each with
  /// a whole number of crests across the tile, so its edges meet.
  function rippleTexture() {
    var N = TEX;
    var waves = [];
    var wind = 0.6;
    for (var w = 0; w < 96; w++) {
      var k = 3 + Math.pow(hash(w, 1), 1.8) * 34;
      var spread = (hash(w, 2) - 0.5) * (hash(w, 5) < 0.8 ? 1.4 : 3.6);
      var ang = wind + spread;
      var fx = Math.round(Math.cos(ang) * k), fy = Math.round(Math.sin(ang) * k);
      if (!fx && !fy) continue;
      var kk = Math.hypot(fx, fy);
      waves.push([fx, fy, hash(w, 3) * Math.PI * 2, (0.6 + 0.8 * hash(w, 4)) / Math.pow(kk, 1.35)]);
    }
    var cx = new Float32Array(N), sx = new Float32Array(N);
    var h = new Float32Array(N * N);
    for (var i = 0; i < waves.length; i++) {
      var p = waves[i];
      // sin(a + b) from per-row and per-column tables: fast.
      for (var x = 0; x < N; x++) {
        var a = p[0] * x / N * Math.PI * 2 + p[2];
        cx[x] = Math.cos(a); sx[x] = Math.sin(a);
      }
      for (var y = 0; y < N; y++) {
        var b = p[1] * y / N * Math.PI * 2, cb = Math.cos(b), sb = Math.sin(b);
        var row = y * N;
        for (x = 0; x < N; x++) {
          var c = sx[x] * cb + cx[x] * sb;
          // Sharper crests, flatter troughs.
          h[row + x] += p[3] * (c + 0.3 * c * c);
        }
      }
    }
    var px = new Uint8Array(N * N * 4);
    var strength = 7;
    for (y = 0; y < N; y++) {
      for (x = 0; x < N; x++) {
        var dx = h[y * N + ((x + 1) % N)] - h[y * N + ((x + N - 1) % N)];
        var dy = h[((y + 1) % N) * N + x] - h[((y + N - 1) % N) * N + x];
        var nx = -dx * strength, ny = -dy * strength, nz = 1;
        var l = Math.hypot(nx, ny, nz);
        var o = (y * N + x) * 4;
        px[o] = Math.round((nx / l * 0.5 + 0.5) * 255);
        px[o + 1] = Math.round((ny / l * 0.5 + 0.5) * 255);
        px[o + 2] = Math.round((nz / l * 0.5 + 0.5) * 255);
        px[o + 3] = 255;
      }
    }
    return px;
  }

  // -------------------------------------------------------------- shaders
  var VS = [
    '#version 300 es',
    'layout(location = 0) in vec3 a_pos;',
    'layout(location = 1) in vec2 a_shore;', // (0 at the shore → 1 open water, foam strength)
    'uniform mat4 u_matrix;',
    'uniform vec2 u_wrap;',
    'out vec2 v_xy;',
    'out vec3 v_pos;',
    'out vec2 v_shore;',
    'void main() {',
    '  v_xy = a_pos.xy + u_wrap;',
    '  v_pos = a_pos;',
    '  v_shore = a_shore;',
    '  gl_Position = u_matrix * vec4(a_pos, 1.0);',
    '}',
  ].join('\n');

  var FS = [
    '#version 300 es',
    'precision highp float;',
    'in vec2 v_xy;',
    'in vec3 v_pos;',
    'in vec2 v_shore;',
    'uniform sampler2D u_ripples;',
    'uniform float u_time;',
    'uniform float u_opacity;',
    'uniform float u_day;',
    'uniform vec3 u_eye;',
    'uniform vec3 u_sun;',
    'uniform vec3 u_sun_color;',
    'uniform vec3 u_sky;',
    'uniform float u_debug;',
    'out vec4 frag;',
    'float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }',
    'float noise(vec2 p) {',
    '  vec2 i = floor(p), f = fract(p);',
    '  f = f * f * (3.0 - 2.0 * f);',
    '  return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);',
    '}',
    'vec3 ripple(vec2 uv) { return texture(u_ripples, uv).xyz * 2.0 - 1.0; }',
    'void main() {',
    '  vec2 p = v_xy;',
    '  vec3 toEye = u_eye - v_pos;',
    '  float dist = length(toEye);',
    '  vec3 V = toEye / dist;',
    // Two ripple scales drifting apart; calmer far away (no shimmer).
    '  vec3 a = ripple(p / 173.0 + u_time * vec2(0.009, 0.005));',
    '  vec3 b = ripple(mat2(0.8, -0.6, 0.6, 0.8) * p / 61.3 - u_time * vec2(0.014, -0.010));',
    // Gusts: patches of rougher and calmer water, so no repeat shows.
    '  float gust = 0.55 + 0.9 * noise(p * 0.0021 + u_time * 0.004);',
    '  float calm = smoothstep(400.0, 9000.0, dist);',
    '  vec2 slope = (a.xy * 0.55 + b.xy * 0.45) * gust * mix(1.0, 0.3, calm);',
    '  vec3 n = normalize(vec3(slope, 1.0));',
    '  float cosV = max(dot(n, V), 0.0);',
    '  float fresnel = 0.02 + 0.98 * pow(1.0 - cosV, 5.0);',
    '  vec3 H = normalize(V + u_sun);',
    '  float nh = max(dot(n, H), 0.0);',
    '  float sunUp = smoothstep(-0.03, 0.06, u_sun.z);',
    '  float glitter = pow(nh, 260.0) * 2.6 + pow(nh, 36.0) * 0.10;',
    '  vec3 color = u_sky * fresnel * 0.6 + u_sun_color * glitter * sunUp;',
    '  float alpha = fresnel * 0.45 + 0.05;',
    // Surf along sea and lake shores.
    '  if (v_shore.x < 0.999 && v_shore.y > 0.0) {',
    '    float s = v_shore.x;',
    '    float swell = noise(p * 0.025 + u_time * 0.05) * 6.2831;',
    '    float lines = smoothstep(0.62, 0.95, 0.5 + 0.5 * sin(s * 13.0 + u_time * 1.4 + swell));',
    '    float breaker = 1.0 - smoothstep(0.0, 0.22, s);',
    '    float broken = smoothstep(0.35, 0.8, noise(p * 0.16 + vec2(u_time * 0.35, 0.0)) + 0.35 * (1.0 - s));',
    '    float foam = clamp((lines * (1.0 - s) * 0.85 + breaker * 0.75) * broken, 0.0, 1.0) * v_shore.y;',
    '    vec3 white = vec3(0.94, 0.97, 1.0) * mix(0.18, 1.0, u_day);',
    '    color = color * (1.0 - foam) + white * foam * 0.9;',
    '    alpha = mix(alpha, 0.9, foam * 0.9);',
    '  }',
    '  frag = vec4(color, alpha) * u_opacity;',
    '  if (u_debug > 0.5) frag = vec4(fresnel, glitter, cosV, 1.0);',
    '}',
  ].join('\n');

  function compile(gl) {
    function shader(type, src) {
      var s = gl.createShader(type);
      gl.shaderSource(s, src);
      gl.compileShader(s);
      if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s));
      return s;
    }
    var p = gl.createProgram();
    gl.attachShader(p, shader(gl.VERTEX_SHADER, VS));
    gl.attachShader(p, shader(gl.FRAGMENT_SHADER, FS));
    gl.linkProgram(p);
    if (!gl.getProgramParameter(p, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(p));
    var u = {};
    ['u_matrix', 'u_wrap', 'u_ripples', 'u_time', 'u_opacity', 'u_day', 'u_eye', 'u_sun',
      'u_sun_color', 'u_sky', 'u_debug'].forEach(function (n) { u[n] = gl.getUniformLocation(p, n); });
    return { program: p, u: u };
  }

  // ------------------------------------------------------------ geometry
  /// Sutherland–Hodgman clip of a ring (flat [x, y, …]) to [0, E]².
  function clip(ring, E) {
    function pass(pts, inside, cross) {
      var out = [];
      var n = pts.length / 2;
      if (!n) return out;
      for (var i = 0; i < n; i++) {
        var ax = pts[((i + n - 1) % n) * 2], ay = pts[((i + n - 1) % n) * 2 + 1];
        var bx = pts[i * 2], by = pts[i * 2 + 1];
        var ain = inside(ax, ay), bin = inside(bx, by);
        if (bin) {
          if (!ain) { var c = cross(ax, ay, bx, by); out.push(c[0], c[1]); }
          out.push(bx, by);
        } else if (ain) {
          var d = cross(ax, ay, bx, by);
          out.push(d[0], d[1]);
        }
      }
      return out;
    }
    function atX(x) {
      return function (ax, ay, bx, by) { return [x, ay + (by - ay) * (x - ax) / (bx - ax)]; };
    }
    function atY(y) {
      return function (ax, ay, bx, by) { return [ax + (bx - ax) * (y - ay) / (by - ay), y]; };
    }
    var r = pass(ring, function (x) { return x >= 0; }, atX(0));
    r = pass(r, function (x) { return x <= E; }, atX(E));
    r = pass(r, function (x, y) { return y >= 0; }, atY(0));
    r = pass(r, function (x, y) { return y <= E; }, atY(E));
    return r;
  }

  function area(r) {
    var s = 0, n = r.length / 2;
    for (var i = 0, j = n - 1; i < n; j = i++) s += r[j * 2] * r[i * 2 + 1] - r[i * 2] * r[j * 2 + 1];
    return s / 2;
  }

  // --------------------------------------------------------------- layer
  function Water(options) {
    this.id = options.id;
    this.type = 'custom';
    this.renderingMode = '3d';
    this.source = options.source || 'osm';
    this.fps = options.fps || 60;
    this.sun = { azimuth: 180, elevation: 45 };
    this.mesh = null;
    this.t0 = performance.now();
  }

  Water.prototype.onAdd = function (map, gl) {
    this.map = map;
    this.gl = gl;
    this.prog = compile(gl);
    this.texture = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, this.texture);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, TEX, TEX, 0, gl.RGBA, gl.UNSIGNED_BYTE, rippleTexture());
    gl.generateMipmap(gl.TEXTURE_2D);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.REPEAT);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.REPEAT);
    gl.bindTexture(gl.TEXTURE_2D, null);
    var self = this;
    this._canvasH = (map.getCanvas && map.getCanvas().clientHeight) || 800;
    this._onResize = function () {
      self._canvasH = (map.getCanvas && map.getCanvas().clientHeight) || self._canvasH;
    };
    this._soon = function () {
      self._schedule();
      if (self.mesh) self._animate();
    };
    this._onData = function (e) {
      if (e && (e.sourceId === self.source || e.sourceId === 'terrain') && e.tile) self._schedule();
    };
    map.on('resize', this._onResize);
    map.on('moveend', this._soon);
    map.on('sourcedata', this._onData);
    this._schedule();
  };

  Water.prototype.onRemove = function (map, gl) {
    map.off('resize', this._onResize);
    map.off('moveend', this._soon);
    map.off('sourcedata', this._onData);
    clearTimeout(this._timer);
    clearTimeout(this._frameTimer);
    this._drop();
    gl.deleteTexture(this.texture);
    gl.deleteProgram(this.prog.program);
    this.gl = null;
  };

  Water.prototype._drop = function () {
    var m = this.mesh, gl = this.gl;
    if (m && gl) {
      gl.deleteBuffer(m.buffer);
      gl.deleteVertexArray(m.vao);
    }
    this.mesh = null;
  };

  /// Rebuilds at most every 0.9 s and never mid-gesture or mid-flight
  /// (the mesh is in world metres, so the last one stays right meanwhile);
  /// moveend asks again.
  Water.prototype._schedule = function () {
    if (this._timer) return;
    var self = this;
    var wait = Math.max(0, 900 - (Date.now() - (this._built || 0)));
    this._timer = setTimeout(function () {
      self._timer = null;
      var map = self.map;
      if (map && map.isMoving && map.isMoving()) return;
      self._rebuild();
    }, wait);
  };

  Water.prototype.setSun = function (azimuth, elevation) {
    this.sun = { azimuth: azimuth, elevation: elevation };
  };

  /// The water of every tile on screen as one mesh (metres around the view
  /// centre, x east, y south, z up): surface triangles, and before them the
  /// surf band along each real shore (a tile's cut edges have none).
  Water.prototype._rebuild = function () {
    this._built = Date.now();
    var map = this.map, gl = this.gl;
    if (!map || !gl) return;
    if (map.getZoom() < START - 0.4) { this._drop(); return; }
    var triangulate = globalThis.earcut && (globalThis.earcut.default || globalThis.earcut);
    if (typeof triangulate !== 'function') return;
    var features;
    try {
      features = map.querySourceFeatures(this.source, { sourceLayer: 'water' });
    } catch (e) { return; }

    var center = map.getCenter();
    var origin = maplibregl.MercatorCoordinate.fromLngLat(center, 0);
    var scale = origin.meterInMercatorCoordinateUnits();
    var ox = origin.x, oy = origin.y;
    var metersPerPixel = 40075016.686 * Math.cos(center.lat * Math.PI / 180) / (512 * Math.pow(2, map.getZoom()));
    var band = Math.max(6, Math.min(60, metersPerPixel * 7));
    var terrain = map.terrain;
    var zoom = map.getZoom();
    var LngLat = maplibregl.LngLat;

    // The drawn ground's height (NaN where its tile is not in yet: that
    // water waits for it rather than guess and float above the ground).
    var hasTerrain = !!(terrain && terrain.exaggeration > 0);
    function ground(x, y) {
      if (!hasTerrain) return 0;
      var mx = ox + x * scale, my = oy + y * scale;
      var lng = mx * 360 - 180;
      var lat = Math.atan(Math.sinh(Math.PI * (1 - 2 * my))) * 180 / Math.PI;
      var e = terrain.getElevationForLngLatZoom(new LngLat(lng, lat), zoom);
      return e === 0 || !isFinite(e) ? NaN : e;
    }

    // Tiles with a finer tile of theirs on screen: their surf is left to
    // the finer one (both would draw it, a little apart).
    var keys = new Set();
    features.forEach(function (f) { if (f._vectorTileFeature) keys.add(f._z + '/' + f._x + '/' + f._y); });
    function covered(z, x, y) {
      for (var dz = 1; dz <= 4; dz++) {
        var n = 1 << dz;
        for (var cy = y * n; cy < y * n + n; cy++) {
          for (var cx = x * n; cx < x * n + n; cx++) {
            if (keys.has((z + dz) + '/' + cx + '/' + cy)) return true;
          }
        }
      }
      return false;
    }
    var coveredCache = new Map();

    // Nearest tiles first, and stop at the time budget: in water-rich
    // country (the Netherlands: thousands of ditches) a full build would
    // hold the page for 100 ms and more.
    var t0 = performance.now();
    var near = [];
    for (var fd = 0; fd < features.length; fd++) {
      var ff = features[fd];
      if (!ff._vectorTileFeature) continue;
      var tn0 = Math.pow(2, ff._z);
      var cx0 = Math.max(ff._x / tn0, Math.min((ff._x + 1) / tn0, ox));
      var cy0 = Math.max(ff._y / tn0, Math.min((ff._y + 1) / tn0, oy));
      var dist = Math.hypot(cx0 - ox, cy0 - oy) / scale;
      if (dist <= REACH) near.push([dist, ff]);
    }
    near.sort(function (a, b) { return a[0] - b[0]; });
    features = near.map(function (p) { return p[1]; });

    var surf = [];
    var fill = [];
    var seen = new Set();
    for (var fi = 0; fi < features.length; fi++) {
      if ((fi & 15) === 0 && performance.now() - t0 > BUDGET) break;
      var f = features[fi], vt = f._vectorTileFeature;
      if (!vt || vt.type !== 3) continue;
      var props = f.properties || {};
      var cls = props.class;
      // Pools, culverts and dry ditches show no water from above.
      if (cls === 'swimming_pool' || props.brunnel === 'tunnel' || +props.intermittent === 1) continue;
      var tz = f._z, tx = f._x, ty = f._y;
      var rings = vt.loadGeometry();
      if (!rings.length || !rings[0].length) continue;
      var E = vt.extent || 4096;
      var key = tz + '/' + tx + '/' + ty + '/' + rings.length + '/' + rings[0].length + '/' + rings[0][0].x + ',' + rings[0][0].y;
      if (seen.has(key)) continue;
      seen.add(key);
      var tileKey = tz + '/' + tx + '/' + ty;
      if (!coveredCache.has(tileKey)) coveredCache.set(tileKey, covered(tz, tx, ty));
      var foam = coveredCache.get(tileKey) ? 0 : cls === 'ocean' ? 1 : cls === 'lake' ? 0.5 : 0;
      var n = Math.pow(2, tz);
      var kx = 1 / (E * n * scale), bx = (tx / n - ox) / scale;
      var by = (ty / n - oy) / scale;

      // Clip, convert to metres, group into polygons (exterior + holes).
      var polys = [], current = null, firstSign = 0;
      for (var ri = 0; ri < rings.length; ri++) {
        var flat = [];
        for (var pi = 0; pi < rings[ri].length; pi++) flat.push(rings[ri][pi].x, rings[ri][pi].y);
        var a = area(flat);
        if (!a) continue;
        if (!firstSign) firstSign = Math.sign(a);
        var exterior = Math.sign(a) === firstSign;
        var c = clip(flat, E);
        if (c.length < 6) continue;
        var m = [], onEdge = [];
        for (var q = 0; q < c.length; q += 2) {
          m.push(c[q] * kx + bx, c[q + 1] * kx + by);
          onEdge.push(c[q] <= 0.5 ? 1 : c[q] >= E - 0.5 ? 2 : 0, c[q + 1] <= 0.5 ? 1 : c[q + 1] >= E - 0.5 ? 2 : 0);
        }
        // Clockwise on screen (y down, area > 0): its inside is on the
        // right. Water is inside an outer ring and outside a hole.
        var right = exterior ? area(c) > 0 : area(c) < 0;
        if (exterior || !current) { current = { rings: [], meta: [] }; polys.push(current); }
        current.rings.push(m);
        current.meta.push({ edge: onEdge, right: right });
      }

      for (var gi = 0; gi < polys.length; gi++) {
        var poly = polys[gi];
        var coords = [], holes = [];
        for (var k = 0; k < poly.rings.length; k++) {
          if (k) holes.push(coords.length / 2);
          for (var v = 0; v < poly.rings[k].length; v++) coords.push(poly.rings[k][v]);
        }
        // Surface height: 0 m for the sea; lakes, ponds, ditches and
        // rivers lie on the drawn ground at each shore point.
        var level = 0;
        var heights = null;
        if (cls !== 'ocean' && hasTerrain) {
          heights = new Float32Array(coords.length / 2);
          var known = true;
          for (var hv = 0; hv < heights.length && known; hv++) {
            heights[hv] = ground(coords[hv * 2], coords[hv * 2 + 1]);
            known = isFinite(heights[hv]);
          }
          if (!known) continue;
        }
        var tri = triangulate(coords, holes, 2);
        for (var t = 0; t < tri.length; t++) {
          var iv = tri[t];
          fill.push(coords[iv * 2], coords[iv * 2 + 1], (heights ? heights[iv] : level) + LIFT, 1, 0);
        }
        if (!foam) continue;
        // Surf band along each real shore edge, into the water.
        var base = 0;
        for (var rk = 0; rk < poly.rings.length; rk++) {
          var ring = poly.rings[rk], meta = poly.meta[rk];
          var ringBase = base;
          base += ring.length / 2;
          var cnt = ring.length / 2;
          for (var e = 0; e < cnt; e++) {
            var e2 = (e + 1) % cnt;
            var ex = meta.edge;
            if ((ex[e * 2] && ex[e * 2] === ex[e2 * 2]) || (ex[e * 2 + 1] && ex[e * 2 + 1] === ex[e2 * 2 + 1])) continue;
            var x0 = ring[e * 2], y0 = ring[e * 2 + 1], x1 = ring[e2 * 2], y1 = ring[e2 * 2 + 1];
            var dx = x1 - x0, dy = y1 - y0, len = Math.hypot(dx, dy);
            if (len < 0.5) continue;
            var nx = -dy / len * band, ny = dx / len * band;
            if (!meta.right) { nx = -nx; ny = -ny; }
            var z0 = (heights ? heights[ringBase + e] : level) + LIFT;
            var z1 = (heights ? heights[ringBase + e2] : level) + LIFT;
            surf.push(
              x0, y0, z0, 0, foam, x1, y1, z1, 0, foam, x1 + nx, y1 + ny, z1, 1, foam,
              x0, y0, z0, 0, foam, x1 + nx, y1 + ny, z1, 1, foam, x0 + nx, y0 + ny, z0, 1, foam);
          }
        }
      }
    }

    this._drop();
    var total = surf.length + fill.length;
    if (!total) return;
    var data = new Float32Array(total);
    data.set(surf, 0);
    data.set(fill, surf.length);
    var vao = gl.createVertexArray();
    var buffer = gl.createBuffer();
    gl.bindVertexArray(vao);
    gl.bindBuffer(gl.ARRAY_BUFFER, buffer);
    gl.bufferData(gl.ARRAY_BUFFER, data, gl.STATIC_DRAW);
    gl.enableVertexAttribArray(0);
    gl.vertexAttribPointer(0, 3, gl.FLOAT, false, 20, 0);
    gl.enableVertexAttribArray(1);
    gl.vertexAttribPointer(1, 2, gl.FLOAT, false, 20, 12);
    gl.bindVertexArray(null);
    gl.bindBuffer(gl.ARRAY_BUFFER, null);
    // Ripples stay fixed to the world: a world offset, kept small.
    var wx = ((ox / scale) % 4096 + 4096) % 4096, wy = ((oy / scale) % 4096 + 4096) % 4096;
    this.mesh = {
      vao: vao, buffer: buffer, surf: surf.length / 5, count: total / 5,
      origin: [ox, oy], scale: scale, wrap: [wx, wy],
    };
    map.triggerRepaint();
  };

  /// Sun and sky colours for the sun's height (degrees).
  function light(elevation) {
    var day = smoothstep(-6, 6, elevation);
    var warm = 1 - smoothstep(2, 22, elevation);
    var sun = [1, 0.95 - 0.35 * warm, 0.86 - 0.55 * warm].map(function (c) { return c * smoothstep(-1, 3, elevation); });
    var daySky = [0.55 + 0.25 * warm, 0.68 + 0.02 * warm, 0.86 - 0.3 * warm];
    var night = [0.04, 0.06, 0.11];
    return { day: day, sun: sun, sky: daySky.map(function (c, i) { return night[i] + (c - night[i]) * day; }) };
  }

  /// The camera in the mesh's metres: it stands back from the centre of
  /// the view, against the view direction, as far as the field of view
  /// puts the canvas (MapLibre v6 has no public camera position).
  function eyeAt(map, m, canvasH) {
    var c = map.getCenter();
    var h = canvasH || 800;
    var fov = (map.getVerticalFieldOfView ? map.getVerticalFieldOfView() : 36.87) * Math.PI / 180;
    var toCenter = 0.5 * h / Math.tan(fov / 2);
    var ppm = 512 * Math.pow(2, map.getZoom()) / (40075016.686 * Math.cos(c.lat * Math.PI / 180));
    var depth = toCenter / ppm;
    var pitch = map.getPitch() * Math.PI / 180;
    var az = (map.getBearing() + 180) * Math.PI / 180;
    var elevation = 0;
    try { elevation = map.getCenterElevation() || 0; } catch (e) { /* sea level */ }
    var mc = maplibregl.MercatorCoordinate.fromLngLat(c, 0);
    var back = Math.sin(pitch) * depth;
    return [
      (mc.x - m.origin[0]) / m.scale + Math.sin(az) * back,
      (mc.y - m.origin[1]) / m.scale - Math.cos(az) * back,
      elevation + Math.cos(pitch) * depth,
    ];
  }

  Water.prototype.render = function (gl, args) {
    if (this.failed) return;
    var map = this.map;
    var pd = args && args.defaultProjectionData;
    if (pd && pd.projectionTransition > 0.001) return;
    var mvp = pd ? pd.mainMatrix : args;
    var m = this.mesh;
    var opacity = smoothstep(START, FULL, map.getZoom());
    if (!mvp || !m || opacity < 0.002) return;
    var s = m.scale;
    var matrix = mul(mvp, new Float64Array([
      s, 0, 0, 0, 0, s, 0, 0, 0, 0, s, 0, m.origin[0], m.origin[1], 0, 1,
    ]));
    var eye = eyeAt(map, m, this._canvasH);
    var az = this.sun.azimuth * Math.PI / 180, el = this.sun.elevation * Math.PI / 180;
    var L = light(this.sun.elevation);
    var p = this.prog;
    gl.useProgram(p.program);
    gl.uniformMatrix4fv(p.u.u_matrix, false, new Float32Array(matrix));
    gl.uniform2f(p.u.u_wrap, m.wrap[0], m.wrap[1]);
    gl.uniform1f(p.u.u_time, ((performance.now() - this.t0) / 1000) % 3600);
    gl.uniform1f(p.u.u_opacity, opacity);
    gl.uniform1f(p.u.u_day, L.day);
    gl.uniform3f(p.u.u_eye, eye[0], eye[1], eye[2]);
    gl.uniform3f(p.u.u_sun, Math.sin(az) * Math.cos(el), -Math.cos(az) * Math.cos(el), Math.sin(el));
    gl.uniform3f(p.u.u_sun_color, L.sun[0], L.sun[1], L.sun[2]);
    gl.uniform3f(p.u.u_sky, L.sky[0], L.sky[1], L.sky[2]);
    gl.uniform1f(p.u.u_debug, this.debug || 0);
    this._eye = eye;
    gl.activeTexture(gl.TEXTURE0);
    gl.bindTexture(gl.TEXTURE_2D, this.texture);
    gl.uniform1i(p.u.u_ripples, 0);

    // Over the photo, behind whatever stands in front; each pixel once
    // (tiles of two zoom levels overlap while loading).
    gl.enable(gl.DEPTH_TEST);
    gl.depthFunc(gl.LEQUAL);
    gl.depthMask(false);
    gl.enable(gl.POLYGON_OFFSET_FILL);
    gl.polygonOffset(-1.0, -4.0);
    gl.disable(gl.CULL_FACE);
    gl.enable(gl.BLEND);
    gl.blendEquation(gl.FUNC_ADD);
    gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
    gl.enable(gl.STENCIL_TEST);
    gl.stencilMask(0xff);
    gl.clearStencil(0);
    gl.clear(gl.STENCIL_BUFFER_BIT);
    gl.stencilFunc(gl.EQUAL, 0, 0xff);
    gl.stencilOp(gl.KEEP, gl.KEEP, gl.INCR);
    gl.bindVertexArray(m.vao);
    gl.drawArrays(gl.TRIANGLES, 0, m.count);
    gl.bindVertexArray(null);
    gl.clear(gl.STENCIL_BUFFER_BIT);
    gl.disable(gl.STENCIL_TEST);
    gl.disable(gl.POLYGON_OFFSET_FILL);
    gl.bindTexture(gl.TEXTURE_2D, null);
    if (map.painter) map.painter.currentStencilSource = undefined;
    this._animate();
  };

  /// Next frame of the waves: every frame on desktops, fewer on phones.
  Water.prototype._animate = function () {
    var map = this.map;
    if (document.hidden) return;
    // While the camera is moving MapLibre already renders every frame; avoid
    // stacking extra timer-driven repaints on top of active zoom/pan frames.
    if (map.isMoving && map.isMoving()) return;
    if (this.fps >= 60) { map.triggerRepaint(); return; }
    if (this._frameTimer) return;
    var self = this;
    this._frameTimer = setTimeout(function () {
      self._frameTimer = null;
      map.triggerRepaint();
    }, 1000 / this.fps);
  };

  // A water bug must never take the map down: switch the layer off.
  ['render', '_rebuild'].forEach(function (name) {
    var fn = Water.prototype[name];
    Water.prototype[name] = function () {
      if (this.failed) return;
      try {
        return fn.apply(this, arguments);
      } catch (e) {
        this.failed = true;
        if (globalThis.console) console.warn('Aurora water off:', e && e.message);
      }
    };
  });

  globalThis.AuroraWater = {
    /// options: {id, source ('osm'), fps}.
    create: function (options) { return new Water(options || {}); },
  };
})();
