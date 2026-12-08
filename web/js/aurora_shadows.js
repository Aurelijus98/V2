// Aurora Globe: real-time sun shadows for the street-level map.
//
// A MapLibre custom layer (WebGL2). Buildings near the camera are rebuilt
// into one mesh from the Overture vector tiles; the mesh is drawn from the
// sun into a depth texture (shadow map), then drawn again from the camera
// over MapLibre's own buildings and ground, darkening every pixel the sun
// cannot see. Soft edges come from 3×3 hardware-filtered PCF. Shadows fall
// on the ground, on roofs and on facades, and follow the real sun.
//
// It also flattens the terrain under the city: the global elevation model
// is a surface model with bumps where tall buildings stand, which would
// lift buildings off the streets.
(function () {
  'use strict';

  var FLAT_START = 12.0; // terrain starts flattening (map zoom)
  var FLAT_END = 13.8; // fully flat: buildings stand on the streets
  var SHADOW_START = 14.0; // shadows fade in…
  var SHADOW_FULL = 14.6; // …to full strength
  var REBUILD_MS = 700;

  function smoothstep(a, b, x) {
    var t = Math.min(1, Math.max(0, (x - a) / (b - a)));
    return t * t * (3 - 2 * t);
  }

  function num(v) {
    return typeof v === 'number' && isFinite(v) ? v : null;
  }

  // Same rules as the style (closeup_style.dart).
  function heightOf(p) {
    var h = num(p.height);
    if (h !== null) return h;
    var floors = num(p.num_floors);
    return (floors === null ? 2.8 : floors) * 3.2;
  }

  function baseOf(p) {
    var b = num(p.min_height);
    if (b !== null) return b;
    var floor = num(p.min_floor);
    return (floor === null ? 0 : floor) * 3.2;
  }

  // ------------------------------------------------------------ matrices
  // Column-major 4×4, Float64 until uploaded.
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

  function lookAt(eye, up) {
    // Looks from eye towards the origin.
    var zx = eye[0], zy = eye[1], zz = eye[2];
    var zl = Math.hypot(zx, zy, zz);
    zx /= zl; zy /= zl; zz /= zl;
    var xx = up[1] * zz - up[2] * zy;
    var xy = up[2] * zx - up[0] * zz;
    var xz = up[0] * zy - up[1] * zx;
    var xl = Math.hypot(xx, xy, xz);
    xx /= xl; xy /= xl; xz /= xl;
    var yx = zy * xz - zz * xy;
    var yy = zz * xx - zx * xz;
    var yz = zx * xy - zy * xx;
    return new Float64Array([
      xx, yx, zx, 0,
      xy, yy, zy, 0,
      xz, yz, zz, 0,
      -(xx * eye[0] + xy * eye[1] + xz * eye[2]),
      -(yx * eye[0] + yy * eye[1] + yz * eye[2]),
      -(zx * eye[0] + zy * eye[1] + zz * eye[2]),
      1,
    ]);
  }

  function ortho(l, r, b, t, n, f) {
    return new Float64Array([
      2 / (r - l), 0, 0, 0,
      0, 2 / (t - b), 0, 0,
      0, 0, -2 / (f - n), 0,
      -(r + l) / (r - l), -(t + b) / (t - b), -(f + n) / (f - n), 1,
    ]);
  }

  function transform(m, x, y, z) {
    return [
      m[0] * x + m[4] * y + m[8] * z + m[12],
      m[1] * x + m[5] * y + m[9] * z + m[13],
      m[2] * x + m[6] * y + m[10] * z + m[14],
    ];
  }

  // ------------------------------------------------------------- shaders
  var DEPTH_VS =
    '#version 300 es\n' +
    'in vec3 a_pos;\n' +
    'uniform mat4 u_light;\n' +
    'void main() { gl_Position = u_light * vec4(a_pos, 1.0); }\n';
  var DEPTH_FS =
    '#version 300 es\n' +
    'precision mediump float;\n' +
    'void main() {}\n';

  var SHADE_VS =
    '#version 300 es\n' +
    'in vec3 a_pos;\n' +
    'in vec3 a_normal;\n' +
    'uniform mat4 u_matrix;\n' +
    'uniform mat4 u_light;\n' +
    'uniform vec3 u_sun;\n' +
    'uniform float u_normal_bias;\n' +
    'out vec4 v_light;\n' +
    'out float v_ndotl;\n' +
    'out vec2 v_xy;\n' +
    'void main() {\n' +
    '  v_ndotl = dot(a_normal, u_sun);\n' +
    '  v_light = u_light * vec4(a_pos + a_normal * u_normal_bias, 1.0);\n' +
    '  v_xy = a_pos.xy;\n' +
    '  gl_Position = u_matrix * vec4(a_pos, 1.0);\n' +
    '}\n';
  var SHADE_FS =
    '#version 300 es\n' +
    'precision highp float;\n' +
    'precision highp sampler2DShadow;\n' +
    'uniform sampler2DShadow u_shadow;\n' +
    'uniform float u_texel;\n' +
    'uniform float u_strength;\n' +
    'uniform vec3 u_tint;\n' +
    'uniform vec2 u_fade;\n' +
    'uniform float u_debug;\n' +
    'in vec4 v_light;\n' +
    'in float v_ndotl;\n' +
    'in vec2 v_xy;\n' +
    'out vec4 o_color;\n' +
    'void main() {\n' +
    // Faces turned away from the sun are already shaded by MapLibre.
    '  float facing = smoothstep(0.0, 0.12, v_ndotl);\n' +
    '  vec3 c = v_light.xyz / v_light.w * 0.5 + 0.5;\n' +
    '  float lit = 1.0;\n' +
    '  if (facing > 0.0 && all(greaterThan(c.xy, vec2(0.0))) && all(lessThan(c.xy, vec2(1.0)))) {\n' +
    '    lit = 0.0;\n' +
    '    for (int i = -1; i <= 1; i++) {\n' +
    '      for (int j = -1; j <= 1; j++) {\n' +
    '        lit += texture(u_shadow, vec3(c.xy + vec2(float(i), float(j)) * u_texel, c.z));\n' +
    '      }\n' +
    '    }\n' +
    '    lit /= 9.0;\n' +
    '  }\n' +
    // Per pixel: the ground square's corners are all far out.
    '  float fade = 1.0 - smoothstep(u_fade.x, u_fade.y, length(v_xy));\n' +
    '  float shade = (1.0 - lit) * facing * fade * u_strength;\n' +
    '  o_color = vec4(mix(vec3(1.0), u_tint, shade), 1.0);\n' +
    '  if (u_debug > 1.5) o_color = vec4(1.0, 0.3, 0.3, 1.0);\n' +
    '  else if (u_debug > 0.5) o_color = vec4(1.0, lit, lit, 1.0);\n' +
    '}\n';

  function compile(gl, vs, fs, attribs) {
    function shader(type, src) {
      var s = gl.createShader(type);
      gl.shaderSource(s, src);
      gl.compileShader(s);
      if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) {
        throw new Error(gl.getShaderInfoLog(s) || 'shader');
      }
      return s;
    }
    var p = gl.createProgram();
    gl.attachShader(p, shader(gl.VERTEX_SHADER, vs));
    gl.attachShader(p, shader(gl.FRAGMENT_SHADER, fs));
    attribs.forEach(function (name, i) { gl.bindAttribLocation(p, i, name); });
    gl.linkProgram(p);
    if (!gl.getProgramParameter(p, gl.LINK_STATUS)) {
      throw new Error(gl.getProgramInfoLog(p) || 'link');
    }
    var u = {};
    var n = gl.getProgramParameter(p, gl.ACTIVE_UNIFORMS);
    for (var i = 0; i < n; i++) {
      var name = gl.getActiveUniform(p, i).name;
      u[name] = gl.getUniformLocation(p, name);
    }
    return { program: p, u: u };
  }

  // ------------------------------------------------------------ the layer
  function BuildingShadows(options) {
    this.id = options.id || 'aurora-shadows';
    this.type = 'custom';
    this.renderingMode = '3d';
    this.source = options.source;
    this.radius = options.radius || 1500;
    this.mapSize = options.mapSize || 4096;
    this.terrainExaggeration = options.terrainExaggeration || 1;
    this.sun = { azimuth: 180, elevation: -10, strength: 0, tint: [0.6, 0.64, 0.75] };
    this.mesh = null; // {buffer, vao, count, casters, origin, scale, maxHeight}
    this.shadowDirty = true;
    this.failed = false;
    this._rebuildTimer = null;
    this._lastRebuild = 0;
  }

  BuildingShadows.prototype.onAdd = function (map, gl) {
    this.map = map;
    this.gl = gl;
    if (typeof WebGL2RenderingContext === 'undefined' || !(gl instanceof WebGL2RenderingContext)) {
      this.failed = true;
    } else {
      try {
        this.depthProgram = compile(gl, DEPTH_VS, DEPTH_FS, ['a_pos']);
        this.shadeProgram = compile(gl, SHADE_VS, SHADE_FS, ['a_pos', 'a_normal']);
        var max = gl.getParameter(gl.MAX_TEXTURE_SIZE) || 2048;
        this.size = Math.min(this.mapSize, max);
        this.depthTexture = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_2D, this.depthTexture);
        gl.texStorage2D(gl.TEXTURE_2D, 1, gl.DEPTH_COMPONENT24, this.size, this.size);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_COMPARE_MODE, gl.COMPARE_REF_TO_TEXTURE);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_COMPARE_FUNC, gl.LEQUAL);
        gl.bindTexture(gl.TEXTURE_2D, null);
        this.fbo = gl.createFramebuffer();
        gl.bindFramebuffer(gl.FRAMEBUFFER, this.fbo);
        gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.TEXTURE_2D, this.depthTexture, 0);
        gl.bindFramebuffer(gl.FRAMEBUFFER, null);
      } catch (e) {
        this.failed = true;
      }
    }

    var self = this;
    this._onMove = function () { self._flattenTerrain(); self._maybeRebuild(); };
    this._onData = function (e) {
      if (e && e.sourceId === self.source && e.tile) {
        self._tilesChanged = true;
        self._scheduleRebuild();
      }
    };
    // Only rebuild for new tiles or a first mesh, never just for repaints.
    this._onIdle = function () {
      if (!self.mesh || self._tilesChanged) self._scheduleRebuild();
    };
    map.on('move', this._onMove);
    map.on('sourcedata', this._onData);
    map.on('idle', this._onIdle);
    this._flattenTerrain();
  };

  BuildingShadows.prototype.onRemove = function (map, gl) {
    map.off('move', this._onMove);
    map.off('sourcedata', this._onData);
    map.off('idle', this._onIdle);
    clearTimeout(this._rebuildTimer);
    this._dropMesh();
    if (this.fbo) gl.deleteFramebuffer(this.fbo);
    if (this.depthTexture) gl.deleteTexture(this.depthTexture);
  };

  /// Sun direction (degrees, azimuth clockwise from north), shadow strength
  /// 0…1 and the colour a fully shaded surface is multiplied by.
  BuildingShadows.prototype.setSun = function (azimuth, elevation, strength, tint) {
    var s = this.sun;
    if (s.azimuth === azimuth && s.elevation === elevation && s.strength === strength &&
        s.tint[0] === tint[0] && s.tint[1] === tint[1] && s.tint[2] === tint[2]) return;
    this.sun = { azimuth: azimuth, elevation: elevation, strength: strength, tint: tint.slice(0, 3) };
    this.shadowDirty = true;
    if (this.map) this.map.triggerRepaint();
  };

  BuildingShadows.prototype._flattenTerrain = function () {
    var terrain = this.map && this.map.terrain;
    if (!terrain) return;
    var z = this.map.getZoom();
    terrain.exaggeration = this.terrainExaggeration * (1 - smoothstep(FLAT_START, FLAT_END, z));
  };

  BuildingShadows.prototype._zoomStrength = function () {
    return smoothstep(SHADOW_START, SHADOW_FULL, this.map.getZoom());
  };

  BuildingShadows.prototype._wanted = function () {
    return !this.failed && this.sun.strength > 0.001 && this.map.getZoom() >= SHADOW_START - 0.2;
  };

  BuildingShadows.prototype._scheduleRebuild = function () {
    if (!this._wanted()) return;
    var self = this;
    clearTimeout(this._rebuildTimer);
    var wait = Math.max(120, REBUILD_MS - (Date.now() - this._lastRebuild));
    this._rebuildTimer = setTimeout(function () { self._rebuild(); }, wait);
  };

  BuildingShadows.prototype._maybeRebuild = function () {
    if (!this._wanted()) return;
    var m = this.mesh;
    if (!m) { this._scheduleRebuild(); return; }
    var c = maplibregl.MercatorCoordinate.fromLngLat(this.map.getCenter(), 0);
    var dx = (c.x - m.origin[0]) / m.scale;
    var dy = (c.y - m.origin[1]) / m.scale;
    if (Math.hypot(dx, dy) > this.radius * 0.3) this._scheduleRebuild();
  };

  BuildingShadows.prototype._dropMesh = function () {
    var gl = this.gl;
    if (!this.mesh || !gl) return;
    gl.deleteBuffer(this.mesh.buffer);
    gl.deleteVertexArray(this.mesh.vao);
    gl.deleteVertexArray(this.mesh.depthVao);
    this.mesh = null;
  };

  /// One mesh (x east, y south, z up, metres around the view centre) of all
  /// buildings within the radius: walls, roofs and a ground square last.
  /// Built in slices of a few milliseconds per frame so the map never
  /// stutters; the previous mesh stays on screen meanwhile.
  BuildingShadows.prototype._rebuild = function () {
    this._rebuildTimer = null;
    if (!this._wanted() || !this.gl) return;
    var triangulate = globalThis.earcut && (globalThis.earcut.default || globalThis.earcut);
    if (typeof triangulate !== 'function') return;
    if (this._job) this._job.cancelled = true;
    this._lastRebuild = Date.now();
    this._tilesChanged = false;
    var map = this.map;
    var origin = maplibregl.MercatorCoordinate.fromLngLat(map.getCenter(), 0);
    var scale = origin.meterInMercatorCoordinateUnits();
    var ox = origin.x, oy = origin.y;
    var R = this.radius;
    var reach = R + 400;

    var list = [];
    var layers = [['building', false], ['building_part', true]];
    for (var li = 0; li < layers.length; li++) {
      var features;
      try {
        features = map.querySourceFeatures(this.source, { sourceLayer: layers[li][0] });
      } catch (e) {
        features = [];
      }
      for (var fi = 0; fi < features.length; fi++) list.push(features[fi], layers[li][1]);
    }

    var data = new Float32Array(1 << 20);
    var used = 0;
    var maxHeight = 10;
    var seen = new Set();
    function push(x, y, z, nx, ny, nz) {
      if (used + 6 > data.length) {
        var bigger = new Float32Array(data.length * 2);
        bigger.set(data);
        data = bigger;
      }
      data[used++] = x; data[used++] = y; data[used++] = z;
      data[used++] = nx; data[used++] = ny; data[used++] = nz;
    }
    function mx(lng) { return ((lng + 180) / 360 - ox) / scale; }
    function my(lat) {
      var s = Math.sin(lat * Math.PI / 180);
      return (0.5 - Math.log((1 + s) / (1 - s)) / (4 * Math.PI) - oy) / scale;
    }

    function addPolygon(rings, base, height) {
      var flat = [];
      var holes = [];
      var local = [];
      for (var r = 0; r < rings.length; r++) {
        var ring = rings[r];
        if (ring.length < 4) { if (r === 0) return; continue; }
        if (r > 0) holes.push(flat.length / 2);
        var pts = [];
        for (var i = 0; i < ring.length - 1; i++) {
          var x = mx(ring[i][0]);
          var y = my(ring[i][1]);
          pts.push(x, y);
          flat.push(x, y);
        }
        local.push(pts);
      }
      if (!local.length) return;
      // Walls, normals pointing out of the solid.
      for (var k = 0; k < local.length; k++) {
        var p = local[k];
        var n = p.length / 2;
        var area = 0;
        for (var a = 0; a < n; a++) {
          var b2 = (a + 1) % n;
          area += p[a * 2] * p[b2 * 2 + 1] - p[b2 * 2] * p[a * 2 + 1];
        }
        var sign = (area > 0 ? 1 : -1) * (k === 0 ? 1 : -1);
        for (var e = 0; e < n; e++) {
          var f = (e + 1) % n;
          var ax = p[e * 2], ay = p[e * 2 + 1], bx = p[f * 2], by = p[f * 2 + 1];
          var dx = bx - ax, dy = by - ay;
          var len = Math.hypot(dx, dy);
          if (len < 0.05) continue;
          var nx = sign * dy / len, ny = -sign * dx / len;
          push(ax, ay, base, nx, ny, 0); push(bx, by, base, nx, ny, 0); push(bx, by, height, nx, ny, 0);
          push(ax, ay, base, nx, ny, 0); push(bx, by, height, nx, ny, 0); push(ax, ay, height, nx, ny, 0);
        }
      }
      // Roof.
      var tris = triangulate(flat, holes.length ? holes : null, 2);
      for (var t = 0; t < tris.length; t++) {
        push(flat[tris[t] * 2], flat[tris[t] * 2 + 1], height, 0, 0, 1);
      }
      if (height > maxHeight) maxHeight = height;
    }

    function addFeature(feature, isPart) {
      var geom = feature.geometry;
      if (!geom) return;
      var polys = geom.type === 'Polygon' ? [geom.coordinates]
        : geom.type === 'MultiPolygon' ? geom.coordinates : null;
      if (!polys || !polys[0] || !polys[0][0] || !polys[0][0][0]) return;
      var first = polys[0][0][0];
      // Cheap reject before any other work: most queried tiles are far.
      if (Math.abs(mx(first[0])) > reach || Math.abs(my(first[1])) > reach) return;
      var props = feature.properties || {};
      if (!isPart && props.has_parts === true) return;
      if (props.is_underground === true) return;
      var height = heightOf(props);
      var base = baseOf(props);
      if (base >= 2.5 && height - base < 10) return; // floating slab
      if (!isPart) base = 0;
      if (height <= base + 0.5) return;
      for (var pi = 0; pi < polys.length; pi++) {
        var ring0 = polys[pi][0];
        if (!ring0 || !ring0[0]) continue;
        var key = feature.id + ':' + ring0[0][0].toFixed(7) + ':' + ring0[0][1].toFixed(7) + ':' + ring0.length;
        if (seen.has(key)) continue; // same piece from a neighbouring tile
        seen.add(key);
        addPolygon(polys[pi], base, height);
      }
    }

    var self = this;
    var job = { cancelled: false };
    this._job = job;
    var next = 0;
    function slice() {
      if (job.cancelled || self.failed || !self.gl) return;
      try {
        var start = performance.now();
        while (next < list.length) {
          addFeature(list[next], list[next + 1]);
          next += 2;
          if ((next & 63) === 0 && performance.now() - start > 8) break;
        }
        if (next < list.length) {
          setTimeout(slice, 0);
          return;
        }
        self._job = null;
        var casters = used / 6;
        // Ground square (receives, does not cast).
        push(-R, -R, 0, 0, 0, 1); push(R, -R, 0, 0, 0, 1); push(R, R, 0, 0, 0, 1);
        push(-R, -R, 0, 0, 0, 1); push(R, R, 0, 0, 0, 1); push(-R, R, 0, 0, 0, 1);
        self._upload(data.subarray(0, used), casters, [ox, oy], scale, maxHeight);
      } catch (e) {
        self.failed = true;
        if (globalThis.console) console.warn('Aurora shadows off:', e && e.message);
      }
    }
    slice();
  };

  /// GL work only happens inside MapLibre's frame (prerender), which
  /// resets its cached GL state afterwards.
  BuildingShadows.prototype._upload = function (vertices, casters, origin, scale, maxHeight) {
    this._pending = { vertices: vertices, casters: casters, origin: origin, scale: scale, maxHeight: maxHeight };
    this.map.triggerRepaint();
  };

  BuildingShadows.prototype._uploadNow = function (gl) {
    var p = this._pending;
    this._pending = null;
    var vertices = p.vertices, casters = p.casters, origin = p.origin, scale = p.scale, maxHeight = p.maxHeight;
    this._dropMesh();
    var buffer = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, buffer);
    gl.bufferData(gl.ARRAY_BUFFER, vertices, gl.STATIC_DRAW);
    var vao = gl.createVertexArray();
    gl.bindVertexArray(vao);
    gl.enableVertexAttribArray(0);
    gl.vertexAttribPointer(0, 3, gl.FLOAT, false, 24, 0);
    gl.enableVertexAttribArray(1);
    gl.vertexAttribPointer(1, 3, gl.FLOAT, false, 24, 12);
    var depthVao = gl.createVertexArray();
    gl.bindVertexArray(depthVao);
    gl.enableVertexAttribArray(0);
    gl.vertexAttribPointer(0, 3, gl.FLOAT, false, 24, 0);
    gl.bindVertexArray(null);
    gl.bindBuffer(gl.ARRAY_BUFFER, null);
    this.mesh = {
      buffer: buffer, vao: vao, depthVao: depthVao,
      count: vertices.length / 6, casters: casters,
      origin: origin, scale: scale, maxHeight: maxHeight,
    };
    this.shadowDirty = true;
  };

  BuildingShadows.prototype._sunVector = function () {
    var a = this.sun.azimuth * Math.PI / 180;
    var e = Math.max(3, this.sun.elevation) * Math.PI / 180;
    // x east, y south, z up.
    return [Math.sin(a) * Math.cos(e), -Math.cos(a) * Math.cos(e), Math.sin(e)];
  };

  BuildingShadows.prototype.prerender = function (gl) {
    if (this._pending) this._uploadNow(gl);
    var m = this.mesh;
    if (!m || !this.shadowDirty || !this._wanted()) return;
    this.shadowDirty = false;
    var sun = this._sunVector();
    var R = this.radius;
    var eye = [sun[0] * 4000, sun[1] * 4000, sun[2] * 4000];
    var up = Math.abs(sun[2]) > 0.98 ? [0, -1, 0] : [0, 0, 1];
    var view = lookAt(eye, up);
    var l = Infinity, r = -Infinity, b = Infinity, t = -Infinity, n = Infinity, f = -Infinity;
    for (var i = 0; i < 8; i++) {
      var p = transform(view, i & 1 ? R : -R, i & 2 ? R : -R, i & 4 ? m.maxHeight : 0);
      l = Math.min(l, p[0]); r = Math.max(r, p[0]);
      b = Math.min(b, p[1]); t = Math.max(t, p[1]);
      n = Math.min(n, -p[2]); f = Math.max(f, -p[2]);
    }
    this.lightMatrix = mul(ortho(l, r, b, t, n - 50, f + 50), view);
    this.texelWorld = Math.max(r - l, t - b) / this.size;

    var prevFbo = gl.getParameter(gl.FRAMEBUFFER_BINDING);
    var prevViewport = gl.getParameter(gl.VIEWPORT);
    gl.bindFramebuffer(gl.FRAMEBUFFER, this.fbo);
    gl.viewport(0, 0, this.size, this.size);
    gl.colorMask(false, false, false, false);
    gl.depthMask(true);
    gl.enable(gl.DEPTH_TEST);
    gl.depthFunc(gl.LESS);
    gl.depthRange(0, 1);
    gl.disable(gl.STENCIL_TEST);
    gl.disable(gl.BLEND);
    gl.disable(gl.CULL_FACE);
    gl.clearDepth(1);
    gl.clear(gl.DEPTH_BUFFER_BIT);
    gl.enable(gl.POLYGON_OFFSET_FILL);
    gl.polygonOffset(2.0, 4.0);
    var dp = this.depthProgram;
    gl.useProgram(dp.program);
    gl.uniformMatrix4fv(dp.u.u_light, false, new Float32Array(this.lightMatrix));
    gl.bindVertexArray(m.depthVao);
    gl.drawArrays(gl.TRIANGLES, 0, m.casters);
    gl.bindVertexArray(null);
    gl.disable(gl.POLYGON_OFFSET_FILL);
    gl.colorMask(true, true, true, true);
    gl.bindFramebuffer(gl.FRAMEBUFFER, prevFbo);
    gl.viewport(prevViewport[0], prevViewport[1], prevViewport[2], prevViewport[3]);
  };

  BuildingShadows.prototype.render = function (gl, args) {
    var m = this.mesh;
    if (!m || !this.lightMatrix || !this._wanted()) return;
    var pd = args && args.defaultProjectionData;
    if (pd && pd.projectionTransition > 0.001) return; // still a globe
    // Mercator [0, 1] world → clip space (MapLibre 5); older builds pass
    // that matrix directly as the second argument.
    var mvp = pd ? pd.mainMatrix : args;
    var strength = this.sun.strength * this._zoomStrength();
    if (!mvp || strength <= 0.001) return;
    var s = m.scale;
    var model = new Float64Array([
      s, 0, 0, 0,
      0, s, 0, 0,
      0, 0, s, 0,
      m.origin[0], m.origin[1], 0, 1,
    ]);
    var matrix = mul(mvp, model);
    var sun = this._sunVector();
    var sp = this.shadeProgram;
    gl.useProgram(sp.program);
    gl.uniformMatrix4fv(sp.u.u_matrix, false, new Float32Array(matrix));
    gl.uniformMatrix4fv(sp.u.u_light, false, new Float32Array(this.lightMatrix));
    gl.uniform3f(sp.u.u_sun, sun[0], sun[1], sun[2]);
    gl.uniform1f(sp.u.u_normal_bias, 0.35 + this.texelWorld * 1.5);
    gl.uniform1f(sp.u.u_texel, 1 / this.size);
    gl.uniform1f(sp.u.u_strength, strength);
    gl.uniform3f(sp.u.u_tint, this.sun.tint[0], this.sun.tint[1], this.sun.tint[2]);
    gl.uniform2f(sp.u.u_fade, this.radius * 0.7, this.radius * 0.95);
    if (sp.u.u_debug) gl.uniform1f(sp.u.u_debug, this.debug || 0);
    gl.activeTexture(gl.TEXTURE0);
    gl.bindTexture(gl.TEXTURE_2D, this.depthTexture);
    gl.uniform1i(sp.u.u_shadow, 0);

    // Multiply onto what MapLibre drew; only the visible surface (depth
    // test against MapLibre's buildings and ground), once per pixel.
    gl.enable(gl.DEPTH_TEST);
    gl.depthFunc(gl.LEQUAL);
    gl.depthMask(false);
    gl.enable(gl.POLYGON_OFFSET_FILL);
    gl.polygonOffset(-1.0, -4.0);
    gl.disable(gl.CULL_FACE);
    gl.enable(gl.BLEND);
    gl.blendEquation(gl.FUNC_ADD);
    gl.blendFunc(gl.DST_COLOR, gl.ZERO);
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
    // MapLibre redraws its tile clipping masks on the next layer.
    if (this.map.painter) this.map.painter.currentStencilSource = undefined;
  };

  // A shadow bug must never take the map down: switch shadows off instead.
  ['prerender', 'render', '_rebuild'].forEach(function (name) {
    var fn = BuildingShadows.prototype[name];
    BuildingShadows.prototype[name] = function () {
      if (this.failed) return;
      try {
        return fn.apply(this, arguments);
      } catch (e) {
        this.failed = true;
        if (globalThis.console) console.warn('Aurora shadows off:', e && e.message);
      }
    };
  });

  globalThis.AuroraShadows = {
    create: function (options) { return new BuildingShadows(options || {}); },
  };
})();
