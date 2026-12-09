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

  var stylized = true; // the ground is the vector map (see setStylized)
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

  function mulInto(o, a, b) {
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
    'uniform mat4 u_shadow_mat;',
    'uniform vec4 u_shadow_xy;',
    'uniform vec2 u_wrap;',
    'out vec2 v_xy;',
    'out vec3 v_pos;',
    'out vec2 v_shore;',
    'out vec4 v_shadow;',
    'out vec2 v_shadow_xy;',
    'void main() {',
    '  v_xy = a_pos.xy + u_wrap;',
    '  v_pos = a_pos;',
    '  v_shore = a_shore;',
    '  v_shadow = u_shadow_mat * vec4(a_pos, 1.0);',
    '  v_shadow_xy = a_pos.xy * u_shadow_xy.x + u_shadow_xy.yz;',
    '  gl_Position = u_matrix * vec4(a_pos, 1.0);',
    '}',
  ].join('\n');

  var FS = [
    '#version 300 es',
    'precision highp float;',
    'precision highp sampler2DShadow;',
    'in vec2 v_xy;',
    'in vec3 v_pos;',
    'in vec2 v_shore;',
    'in vec4 v_shadow;',
    'in vec2 v_shadow_xy;',
    'uniform sampler2D u_ripples;',
    'uniform sampler2DShadow u_shadow;',
    'uniform float u_shadow_strength;',
    'uniform float u_shadow_texel;',
    'uniform vec2 u_shadow_fade;',
    'uniform float u_time;',
    'uniform float u_opacity;',
    'uniform float u_dark_arch;',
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
    // Real-time shadow occlusion on water: direct sun glints vanish inside
    // building/mountain shadows while sky Fresnel reflection stays natural.
    '  float waterLit = 1.0;',
    '  if (u_shadow_strength > 0.001) {',
    '    vec3 sc = v_shadow.xyz / v_shadow.w * 0.5 + 0.5;',
    '    if (all(greaterThan(sc.xy, vec2(0.0))) && all(lessThan(sc.xy, vec2(1.0)))) {',
    '      vec2 suv = sc.xy + slope * (u_shadow_texel * 2.0);',
    '      float sr = u_shadow_texel * 1.6;',
    '      float s = (',
    '        texture(u_shadow, vec3(suv + vec2(-sr, -sr), sc.z)) +',
    '        texture(u_shadow, vec3(suv + vec2( sr, -sr), sc.z)) +',
    '        texture(u_shadow, vec3(suv + vec2(-sr,  sr), sc.z)) +',
    '        texture(u_shadow, vec3(suv + vec2( sr,  sr), sc.z))',
    '      ) * 0.25;',
    '      float sf = (1.0 - smoothstep(u_shadow_fade.x, u_shadow_fade.y, length(v_shadow_xy))) * smoothstep(0.0, 0.12, u_sun.z);',
    '      waterLit = mix(1.0, s, sf * u_shadow_strength);',
    '    }',
    '  }',
    '  float glitter = (pow(nh, 260.0) * 2.6 + pow(nh, 36.0) * 0.10) * waterLit;',
    // Over the vector ground the sheen follows the map's water: a bright
    // sky-blue reflection by day, deep moonlit blue at night.
    '  vec3 archSky = mix(vec3(0.07, 0.15, 0.28), vec3(0.62, 0.79, 0.95), u_day);',
    '  vec3 skyCol = mix(u_sky * 0.6, archSky * 0.72, u_dark_arch);',
    '  float glintGain = mix(1.0, 0.48, u_dark_arch);',
    '  vec3 color = skyCol * fresnel * mix(0.78, 1.0, waterLit) + u_sun_color * glitter * sunUp * glintGain;',
    '  float alpha = mix(fresnel * 0.45 + 0.05, fresnel * 0.34 + 0.03, u_dark_arch);',
    // Surf along sea and lake shores (softened into a subtle shoreline glint in dark architectural mode).
    '  if (v_shore.x < 0.999 && v_shore.y > 0.0) {',
    '    float s = v_shore.x;',
    '    float swell = noise(p * 0.025 + u_time * 0.05) * 6.2831;',
    '    float lines = smoothstep(0.62, 0.95, 0.5 + 0.5 * sin(s * 13.0 + u_time * 1.4 + swell));',
    '    float breaker = 1.0 - smoothstep(0.0, 0.22, s);',
    '    float broken = smoothstep(0.35, 0.8, noise(p * 0.16 + vec2(u_time * 0.35, 0.0)) + 0.35 * (1.0 - s));',
    '    float foam = clamp((lines * (1.0 - s) * 0.85 + breaker * 0.75) * broken, 0.0, 1.0) * v_shore.y * mix(1.0, mix(0.24, 0.6, u_day), u_dark_arch);',
    '    vec3 white = mix(vec3(0.94, 0.97, 1.0), vec3(0.32, 0.56, 0.82), u_dark_arch * (1.0 - u_day)) * mix(0.18, 1.0, u_day) * mix(0.68, 1.0, waterLit);',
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
    ['u_matrix', 'u_shadow_mat', 'u_shadow_xy', 'u_wrap', 'u_ripples', 'u_shadow',
      'u_shadow_strength', 'u_shadow_texel', 'u_shadow_fade', 'u_time', 'u_opacity',
      'u_dark_arch', 'u_day', 'u_eye', 'u_sun', 'u_sun_color', 'u_sky', 'u_debug'].forEach(function (n) {
      u[n] = gl.getUniformLocation(p, n);
    });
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
    this._moving = false;
    this._settleTimer = null;
    this._job = null;
    this._tilesChanged = true;
    this._modelMat = new Float64Array(16);
    this._mvpMat = new Float64Array(16);
    this._mvp32 = new Float32Array(16);
    this._toShadow = new Float64Array(16);
    this._shMat = new Float64Array(16);
    this._shMat32 = new Float32Array(16);
    this._shIdentity = new Float32Array([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]);
    this._shadowLayer = null;
  }

  Water.prototype._getShadows = function () {
    if (this._shadowLayer && this._shadowLayer.map === this.map) return this._shadowLayer;
    var map = this.map;
    if (!map || !map.getLayer) return null;
    var l = map.getLayer('aurora-shadows');
    this._shadowLayer = (l && l.implementation) || null;
    return this._shadowLayer;
  };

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
    // 1×1 depth-compare dummy texture so sampler2DShadow always has a valid
    // WebGL2 depth texture bound when building shadows are inactive.
    this.dummyShadow = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, this.dummyShadow);
    gl.texStorage2D(gl.TEXTURE_2D, 1, gl.DEPTH_COMPONENT24, 1, 1);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_COMPARE_MODE, gl.COMPARE_REF_TO_TEXTURE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_COMPARE_FUNC, gl.LEQUAL);
    gl.bindTexture(gl.TEXTURE_2D, null);
    var prevFbo = gl.getParameter(gl.FRAMEBUFFER_BINDING);
    var prevViewport = gl.getParameter(gl.VIEWPORT);
    var prevDepthMask = gl.getParameter(gl.DEPTH_WRITEMASK);
    var prevScissor = gl.isEnabled(gl.SCISSOR_TEST);
    var initFbo = gl.createFramebuffer();
    gl.bindFramebuffer(gl.FRAMEBUFFER, initFbo);
    gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.TEXTURE_2D, this.dummyShadow, 0);
    if (prevScissor) gl.disable(gl.SCISSOR_TEST);
    gl.viewport(0, 0, 1, 1);
    gl.depthMask(true);
    gl.clearDepth(1);
    gl.clear(gl.DEPTH_BUFFER_BIT);
    gl.depthMask(prevDepthMask);
    if (prevScissor) gl.enable(gl.SCISSOR_TEST);
    gl.bindFramebuffer(gl.FRAMEBUFFER, prevFbo);
    gl.viewport(prevViewport[0], prevViewport[1], prevViewport[2], prevViewport[3]);
    gl.deleteFramebuffer(initFbo);
    var self = this;
    this._canvasH = (map.getCanvas && map.getCanvas().clientHeight) || 800;
    this._onStyleLoad = function () { self._shadowLayer = null; };
    this._onResize = function () {
      self._canvasH = (map.getCanvas && map.getCanvas().clientHeight) || self._canvasH;
    };
    this._onMoveStart = function () {
      self._moving = true;
      if (self._settleTimer) { clearTimeout(self._settleTimer); self._settleTimer = null; }
      if (self._job) { self._job.cancelled = true; self._job = null; }
    };
    this._soon = function () {
      if (self._settleTimer) clearTimeout(self._settleTimer);
      self._settleTimer = setTimeout(function () {
        self._settleTimer = null;
        self._moving = false;
        self._schedule();
        if (self.mesh) self._animate();
      }, 320);
    };
    this._onData = function (e) {
      if (e && (e.sourceId === self.source || e.sourceId === 'terrain') && e.tile) {
        self._tilesChanged = true;
        if (!self._moving) self._schedule();
      }
    };
    map.on('style.load', this._onStyleLoad);
    map.on('resize', this._onResize);
    map.on('movestart', this._onMoveStart);
    map.on('move', this._onMoveStart);
    map.on('moveend', this._soon);
    map.on('sourcedata', this._onData);
    this._schedule();
  };

  Water.prototype.onRemove = function (map, gl) {
    map.off('style.load', this._onStyleLoad);
    map.off('resize', this._onResize);
    map.off('movestart', this._onMoveStart);
    map.off('move', this._onMoveStart);
    map.off('moveend', this._soon);
    map.off('sourcedata', this._onData);
    clearTimeout(this._settleTimer);
    clearTimeout(this._timer);
    clearTimeout(this._frameTimer);
    if (this._job) { this._job.cancelled = true; this._job = null; }
    this._drop();
    gl.deleteTexture(this.texture);
    if (this.dummyShadow) gl.deleteTexture(this.dummyShadow);
    gl.deleteProgram(this.prog.program);
    this._shadowLayer = null;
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
  /// settled moveend asks again.
  Water.prototype._schedule = function () {
    if (this._timer || this._moving) return;
    var self = this;
    var wait = Math.max(0, 900 - (Date.now() - (this._built || 0)));
    this._timer = setTimeout(function () {
      self._timer = null;
      var map = self.map;
      if (self._moving || (map && map.isMoving && map.isMoving())) return;
      self._rebuild();
    }, wait);
  };

  Water.prototype.setSun = function (azimuth, elevation) {
    this.sun = { azimuth: azimuth, elevation: elevation };
  };

  /// The water of every tile on screen as one mesh (metres around the view
  /// centre, x east, y south, z up), built in 4 ms async slices so it never
  /// freezes a frame, keeping the existing world-space mesh visible meanwhile.
  Water.prototype._rebuild = function () {
    var map = this.map, gl = this.gl;
    if (!map || !gl) return;
    var zoom = map.getZoom();
    if (zoom < START - 0.4) { this._drop(); this._built = Date.now(); return; }
    var meshWorker = globalThis.AuroraMeshWorker;
    var useWorker = !!(meshWorker && meshWorker.available && meshWorker.available());
    var triangulate = globalThis.earcut && (globalThis.earcut.default || globalThis.earcut);
    if (!useWorker && typeof triangulate !== 'function') return;

    var center = map.getCenter();
    var origin = maplibregl.MercatorCoordinate.fromLngLat(center, 0);
    var scale = origin.meterInMercatorCoordinateUnits();
    var ox = origin.x, oy = origin.y;

    // Skip rebuilding when zooming/nudging over the exact same cached water.
    if (this.mesh && !this._tilesChanged && this._builtOrigin) {
      var dist = Math.hypot((ox - this._builtOrigin[0]) / scale, (oy - this._builtOrigin[1]) / scale);
      if (dist < REACH * 0.15 && Math.abs(zoom - (this._builtZoom || 0)) < 1.2) return;
    }

    if (this._job) this._job.cancelled = true;
    this._built = Date.now();
    this._tilesChanged = false;
    var self = this;
    var job = { cancelled: false };
    this._job = job;

    var metersPerPixel = 40075016.686 * Math.cos(center.lat * Math.PI / 180) / (512 * Math.pow(2, zoom));
    var band = Math.max(6, Math.min(60, metersPerPixel * 7));
    var terrain = map.terrain;
    var LngLat = maplibregl.LngLat;
    var hasTerrain = !!(terrain && terrain.exaggeration > 0);
    function ground(x, y) {
      if (!hasTerrain) return 0;
      var mx = ox + x * scale, my = oy + y * scale;
      var lng = mx * 360 - 180;
      var lat = Math.atan(Math.sinh(Math.PI * (1 - 2 * my))) * 180 / Math.PI;
      var e = terrain.getElevationForLngLatZoom(new LngLat(lng, lat), zoom);
      return e === 0 || !isFinite(e) ? NaN : e;
    }

    var stage = 0;
    var features = null;
    var keys = null;
    var coveredCache = new Map();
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

    var surf = [];
    var fill = [];
    var seen = new Set();
    var fi = 0;
    var workMs = 0;
    var elevBox = null;
    var elevN = 48;
    var elevGrid = null;
    var elevRow = 0;
    var needsInlandElev = false;
    var fMeta = useWorker ? new Float64Array(1024 * 7) : null;
    var fMetaN = 0;
    var rLens = useWorker ? new Int32Array(2048) : null;
    var rLensN = 0;
    var wPts = useWorker ? new Int32Array(32768) : null;
    var wPtsN = 0;

    function uploadMesh(data, surfVerts, totalVerts) {
      if (job.cancelled || self.failed || !self.gl) return;
      self._job = null;
      self._builtOrigin = [ox, oy];
      self._builtZoom = zoom;
      self._drop();
      if (!totalVerts || !data || !data.length) return;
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
      var wx = ((ox / scale) % 4096 + 4096) % 4096, wy = ((oy / scale) % 4096 + 4096) % 4096;
      self.mesh = {
        vao: vao, buffer: buffer, surf: surfVerts, count: totalVerts,
        origin: [ox, oy], scale: scale, wrap: [wx, wy], hasTerrain: hasTerrain,
      };
      map.triggerRepaint();
    }

    function finish() {
      var total = surf.length + fill.length;
      if (!total) { uploadMesh(null, 0, 0); return; }
      var data = new Float32Array(total);
      data.set(surf, 0);
      data.set(fill, surf.length);
      uploadMesh(data, surf.length / 5, total / 5);
    }

    function step() {
      if (job.cancelled || self.failed || !self.gl) {
        if (self._job === job) self._job = null;
        return;
      }
      if (self._moving || (map.isMoving && map.isMoving())) {
        job.cancelled = true;
        if (self._job === job) self._job = null;
        return;
      }
      var sliceStart = performance.now();
      try {
        if (stage === 0) {
          features = map.querySourceFeatures(self.source, { sourceLayer: 'water' });
          stage = 1;
          if (performance.now() - sliceStart > 4) { setTimeout(step, 0); return; }
        }
        if (stage === 1) {
          // Minecraft-style frustum culling: only triangulate water tiles that
          // actually intersect the visible viewport (+20% margin, capped at REACH).
          var bx0 = ox - REACH * scale, bx1 = ox + REACH * scale;
          var by0 = oy - REACH * scale, by1 = oy + REACH * scale;
          try {
            var b = map.getBounds();
            if (b) {
              var nw = maplibregl.MercatorCoordinate.fromLngLat(b.getNorthWest(), 0);
              var se = maplibregl.MercatorCoordinate.fromLngLat(b.getSouthEast(), 0);
              var vx0 = Math.min(nw.x, se.x), vx1 = Math.max(nw.x, se.x);
              var vy0 = Math.min(nw.y, se.y), vy1 = Math.max(nw.y, se.y);
              if (isFinite(vx0) && isFinite(vy0) && (vx1 - vx0) < 0.25) {
                var pw = (vx1 - vx0) * 0.2, ph = (vy1 - vy0) * 0.2;
                bx0 = Math.max(bx0, vx0 - pw); bx1 = Math.min(bx1, vx1 + pw);
                by0 = Math.max(by0, vy0 - ph); by1 = Math.min(by1, vy1 + ph);
              }
            }
          } catch (e) { /* fallback to REACH */ }
          elevBox = [bx0, bx1, by0, by1];
          keys = new Set();
          var near = [];
          for (var fd = 0; fd < features.length; fd++) {
            var ff = features[fd];
            if (!ff._vectorTileFeature) continue;
            keys.add(ff._z + '/' + ff._x + '/' + ff._y);
            var tn0 = Math.pow(2, ff._z);
            var tx0 = ff._x / tn0, tx1 = (ff._x + 1) / tn0;
            var ty0 = ff._y / tn0, ty1 = (ff._y + 1) / tn0;
            if (tx1 < bx0 || tx0 > bx1 || ty1 < by0 || ty0 > by1) continue;
            var cx0 = Math.max(tx0, Math.min(tx1, ox));
            var cy0 = Math.max(ty0, Math.min(ty1, oy));
            var dist0 = Math.hypot(cx0 - ox, cy0 - oy) / scale;
            if (dist0 <= REACH) near.push([dist0, ff]);
          }
          near.sort(function (a, b) { return a[0] - b[0]; });
          features = near.map(function (p) { return p[1]; });
          if (useWorker && hasTerrain) {
            for (var ic = 0; ic < features.length; ic++) {
              var pr = features[ic].properties;
              if (!pr || pr.class !== 'ocean') { needsInlandElev = true; break; }
            }
            if (needsInlandElev) elevGrid = new Float32Array((elevN + 1) * (elevN + 1));
          }
          stage = 2;
          if (performance.now() - sliceStart > 4) { setTimeout(step, 0); return; }
        }
        // Off-thread Web Worker path: pack raw rings & dispatch with zero-copy transfer.
        if (useWorker) {
          if (needsInlandElev && elevGrid && elevRow <= elevN) {
            var dxE = (elevBox[1] - elevBox[0]) / elevN;
            var dyE = (elevBox[3] - elevBox[2]) / elevN;
            while (elevRow <= elevN) {
              var myE = elevBox[2] + elevRow * dyE;
              var latE = Math.atan(Math.sinh(Math.PI * (1 - 2 * myE))) * 180 / Math.PI;
              for (var ei = 0; ei <= elevN; ei++) {
                var lngE = (elevBox[0] + ei * dxE) * 360 - 180;
                var hE = terrain.getElevationForLngLatZoom(new LngLat(lngE, latE), zoom);
                elevGrid[elevRow * (elevN + 1) + ei] = (hE === 0 || !isFinite(hE)) ? NaN : hE;
              }
              elevRow++;
              if (performance.now() - sliceStart > 4) { setTimeout(step, 0); return; }
            }
          }
          var packBudget = 4;
          while (fi < features.length) {
            if (performance.now() - sliceStart > packBudget) { setTimeout(step, 0); return; }
            var wf = features[fi++], wvt = wf._vectorTileFeature;
            if (!wvt || wvt.type !== 3) continue;
            var wprops = wf.properties || {};
            var wcls = wprops.class;
            if (wcls === 'swimming_pool' || wprops.brunnel === 'tunnel' || +wprops.intermittent === 1) continue;
            var wtz = wf._z, wtx = wf._x, wty = wf._y;
            var wrings = wvt.loadGeometry();
            if (!wrings.length || !wrings[0].length) continue;
            var wE = wvt.extent || 4096;
            var wTileKey = wtz + '/' + wtx + '/' + wty;
            if (!coveredCache.has(wTileKey)) coveredCache.set(wTileKey, covered(wtz, wtx, wty));
            var wFoam = coveredCache.get(wTileKey) ? 0 : wcls === 'ocean' ? 1 : wcls === 'lake' ? 0.5 : 0;
            if (fMetaN + 7 > fMeta.length) {
              var nfm = new Float64Array(fMeta.length * 2);
              nfm.set(fMeta);
              fMeta = nfm;
            }
            fMeta[fMetaN++] = wtz;
            fMeta[fMetaN++] = wtx;
            fMeta[fMetaN++] = wty;
            fMeta[fMetaN++] = wE;
            fMeta[fMetaN++] = wFoam;
            fMeta[fMetaN++] = wcls === 'ocean' ? 1 : 0;
            fMeta[fMetaN++] = wrings.length;
            for (var wri = 0; wri < wrings.length; wri++) {
              var wr = wrings[wri];
              if (rLensN + 1 > rLens.length) {
                var nrl = new Int32Array(rLens.length * 2);
                nrl.set(rLens);
                rLens = nrl;
              }
              rLens[rLensN++] = wr.length;
              if (wPtsN + wr.length * 2 > wPts.length) {
                var nwp = new Int32Array(Math.max(wPts.length * 2, wPtsN + wr.length * 2));
                nwp.set(wPts);
                wPts = nwp;
              }
              for (var wpi = 0; wpi < wr.length; wpi++) {
                wPts[wPtsN++] = wr[wpi].x;
                wPts[wPtsN++] = wr[wpi].y;
              }
            }
          }
          var fmOut = fMeta.slice(0, fMetaN);
          var rlOut = rLens.slice(0, rLensN);
          var wpOut = wPts.slice(0, wPtsN);
          var wTransfers = [fmOut.buffer, rlOut.buffer, wpOut.buffer];
          if (elevGrid) wTransfers.push(elevGrid.buffer);
          meshWorker.run('water', {
            ox: ox, oy: oy, scale: scale, band: band,
            lift: hasTerrain ? LIFT : 0.02, hasTerrain: hasTerrain,
            elev: elevGrid, elevN: elevN, elevBox: elevBox,
            featMeta: fmOut, ringLens: rlOut, pts: wpOut,
          }, wTransfers).then(function (res) {
            uploadMesh(res.vertices, res.surf, res.count);
          }, function () {
            if (self._job === job) self._job = null;
          });
          return;
        }
        var sliceBudget = 4;
        while (fi < features.length) {
          var elapsedSlice = performance.now() - sliceStart;
          if (elapsedSlice > sliceBudget) {
            workMs += elapsedSlice;
            if (workMs >= BUDGET) break;
            setTimeout(step, 0);
            return;
          }
          var f = features[fi++], vt = f._vectorTileFeature;
          if (!vt || vt.type !== 3) continue;
          var props = f.properties || {};
          var cls = props.class;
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
            var lift = hasTerrain ? LIFT : 0.02;
            var tri = triangulate(coords, holes, 2);
            for (var t = 0; t < tri.length; t++) {
              var iv = tri[t];
              fill.push(coords[iv * 2], coords[iv * 2 + 1], (heights ? heights[iv] : level) + lift, 1, 0);
            }
            if (!foam) continue;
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
                var z0 = (heights ? heights[ringBase + e] : level) + lift;
                var z1 = (heights ? heights[ringBase + e2] : level) + lift;
                surf.push(
                  x0, y0, z0, 0, foam, x1, y1, z1, 0, foam, x1 + nx, y1 + ny, z1, 1, foam,
                  x0, y0, z0, 0, foam, x1 + nx, y1 + ny, z1, 1, foam, x0 + nx, y0 + ny, z0, 1, foam);
              }
            }
          }
        }
        finish();
      } catch (err) {
        self.failed = true;
        if (globalThis.console) console.warn('Aurora water off:', err && err.message);
      }
    }
    step();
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
    var model = this._modelMat;
    model[0] = s; model[1] = 0; model[2] = 0; model[3] = 0;
    model[4] = 0; model[5] = s; model[6] = 0; model[7] = 0;
    model[8] = 0; model[9] = 0; model[10] = s; model[11] = 0;
    model[12] = m.origin[0]; model[13] = m.origin[1]; model[14] = 0; model[15] = 1;
    mulInto(this._mvpMat, mvp, model);
    this._mvp32.set(this._mvpMat);
    var eye = eyeAt(map, m, this._canvasH);
    var az = this.sun.azimuth * Math.PI / 180, el = this.sun.elevation * Math.PI / 180;
    var L = light(this.sun.elevation);
    var p = this.prog;
    gl.useProgram(p.program);
    gl.uniformMatrix4fv(p.u.u_matrix, false, this._mvp32);
    gl.uniform2f(p.u.u_wrap, m.wrap[0], m.wrap[1]);
    gl.uniform1f(p.u.u_time, ((performance.now() - this.t0) / 1000) % 3600);
    gl.uniform1f(p.u.u_opacity, opacity);
    // Over the vector map the water is dark midnight at every zoom; over
    // the photo it keeps the photo's bright reflections.
    gl.uniform1f(p.u.u_dark_arch, stylized ? 1 : 0);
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

    var shLayer = this._getShadows();
    var sh = shLayer && shLayer.shadowState ? shLayer.shadowState() : null;
    gl.activeTexture(gl.TEXTURE1);
    if (sh && sh.texture && sh.lightMatrix) {
      var k = s / sh.scale;
      var tx = (m.origin[0] - sh.origin[0]) / sh.scale;
      var ty = (m.origin[1] - sh.origin[1]) / sh.scale;
      var toS = this._toShadow;
      toS[0] = k; toS[1] = 0; toS[2] = 0; toS[3] = 0;
      toS[4] = 0; toS[5] = k; toS[6] = 0; toS[7] = 0;
      toS[8] = 0; toS[9] = 0; toS[10] = k; toS[11] = 0;
      toS[12] = tx; toS[13] = ty; toS[14] = sh.zBias || 0; toS[15] = 1;
      mulInto(this._shMat, sh.lightMatrix, toS);
      this._shMat32.set(this._shMat);
      gl.bindTexture(gl.TEXTURE_2D, sh.texture);
      gl.uniformMatrix4fv(p.u.u_shadow_mat, false, this._shMat32);
      gl.uniform4f(p.u.u_shadow_xy, k, tx, ty, 0);
      gl.uniform1f(p.u.u_shadow_strength, sh.strength);
      gl.uniform1f(p.u.u_shadow_texel, sh.texel);
      gl.uniform2f(p.u.u_shadow_fade, sh.radius * 0.7, sh.radius * 0.95);
    } else {
      gl.bindTexture(gl.TEXTURE_2D, this.dummyShadow);
      gl.uniformMatrix4fv(p.u.u_shadow_mat, false, this._shIdentity);
      gl.uniform4f(p.u.u_shadow_xy, 1, 0, 0, 0);
      gl.uniform1f(p.u.u_shadow_strength, 0);
      gl.uniform1f(p.u.u_shadow_texel, 0);
      gl.uniform2f(p.u.u_shadow_fade, 1000, 1400);
    }
    gl.uniform1i(p.u.u_shadow, 1);
    gl.activeTexture(gl.TEXTURE0);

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
    gl.activeTexture(gl.TEXTURE1);
    gl.bindTexture(gl.TEXTURE_2D, null);
    gl.activeTexture(gl.TEXTURE0);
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
    /// true over the vector map (the default), false over the photo.
    setStylized: function (on) { stylized = !!on; },
    /// options: {id, source ('osm'), fps}.
    create: function (options) { return new Water(options || {}); },
  };
})();
