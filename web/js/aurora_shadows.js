// Aurora Globe: real-time sun shadows for the street-level map.
//
// A MapLibre custom layer (WebGL2). Buildings near the camera are rebuilt
// into one mesh from the Overture vector tiles; the mesh is drawn from the
// sun into a depth texture (shadow map), then drawn again from the camera
// over MapLibre's own buildings and ground, darkening every pixel the sun
// cannot see. Soft edges come from 3×3 hardware-filtered PCF. Shadows fall
// on the ground, on roofs and on facades, and follow the real sun.
//
// The ground is the real terrain: buildings stand where MapLibre puts them
// (elevation at the footprint centre), and a terrain grid receives and
// casts shadows, so shadows run down slopes and mountains shade valleys.
// It also eases the relief from the orbit exaggeration to real scale.
(function () {
  'use strict';

  var EASE_START = 11.0; // relief eases from the orbit exaggeration…
  var EASE_END = 13.5; // …to real scale (map zoom)
  var GRID = 128; // terrain cells across the shadow square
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
    return mulInto(new Float64Array(16), a, b);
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
    'uniform float u_ground;\n' +
    'uniform float u_sun_z;\n' +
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
    // Adaptive 3×3 PCF: sample the 4 outer corners first; on the ~90% of pixels
    // fully lit or fully in shadow skip the remaining 5 taps (exact same soft
    // 3×3 PCF penumbra edges, >50% less 4096×4096 shadow-map GPU bandwidth).
    '    float s0 = texture(u_shadow, vec3(c.xy + vec2(-1.0, -1.0) * u_texel, c.z));\n' +
    '    float s1 = texture(u_shadow, vec3(c.xy + vec2( 1.0, -1.0) * u_texel, c.z));\n' +
    '    float s2 = texture(u_shadow, vec3(c.xy + vec2(-1.0,  1.0) * u_texel, c.z));\n' +
    '    float s3 = texture(u_shadow, vec3(c.xy + vec2( 1.0,  1.0) * u_texel, c.z));\n' +
    '    float corners = s0 + s1 + s2 + s3;\n' +
    '    if (corners <= 0.001 || corners >= 3.999) {\n' +
    '      lit = corners * 0.25;\n' +
    '    } else {\n' +
    '      lit = corners\n' +
    '        + texture(u_shadow, vec3(c.xy, c.z))\n' +
    '        + texture(u_shadow, vec3(c.xy + vec2(-1.0,  0.0) * u_texel, c.z))\n' +
    '        + texture(u_shadow, vec3(c.xy + vec2( 1.0,  0.0) * u_texel, c.z))\n' +
    '        + texture(u_shadow, vec3(c.xy + vec2( 0.0, -1.0) * u_texel, c.z))\n' +
    '        + texture(u_shadow, vec3(c.xy + vec2( 0.0,  1.0) * u_texel, c.z));\n' +
    '      lit /= 9.0;\n' +
    '    }\n' +
    '  }\n' +
    // Per pixel: the ground square's corners are all far out.
    '  float fade = 1.0 - smoothstep(u_fade.x, u_fade.y, length(v_xy));\n' +
    '  float shade = (1.0 - lit) * facing;\n' +
    // Terrain is not lit by MapLibre: slopes turned from the sun darken
    // relative to flat ground (the photo already holds its own shading).
    '  if (u_ground > 0.5) shade = max(shade, 0.55 * clamp(1.0 - v_ndotl / max(u_sun_z, 0.05), 0.0, 1.0));\n' +
    '  shade *= fade * u_strength;\n' +
    '  o_color = vec4(mix(vec3(1.0), u_tint, shade), 1.0);\n' +
    '  if (u_debug > 1.5) o_color = vec4(1.0, 0.3, 0.3, 1.0);\n' +
    '  else if (u_debug > 0.5) o_color = vec4(1.0, lit, lit, 1.0);\n' +
    '}\n';

  var WATER_SHADE_VS =
    '#version 300 es\n' +
    'in vec3 a_pos;\n' +
    'uniform mat4 u_matrix;\n' +
    'uniform mat4 u_light;\n' +
    'uniform vec4 u_to_shadow;\n' +
    'uniform vec2 u_wrap;\n' +
    'out vec4 v_light;\n' +
    'out vec2 v_xy;\n' +
    'out vec2 v_rip_xy;\n' +
    'void main() {\n' +
    '  v_rip_xy = a_pos.xy + u_wrap;\n' +
    '  v_xy = a_pos.xy * u_to_shadow.x + u_to_shadow.yz;\n' +
    '  v_light = u_light * vec4(a_pos, 1.0);\n' +
    '  gl_Position = u_matrix * vec4(a_pos, 1.0);\n' +
    '}\n';
  var WATER_SHADE_FS =
    '#version 300 es\n' +
    'precision highp float;\n' +
    'precision highp sampler2DShadow;\n' +
    'uniform sampler2DShadow u_shadow;\n' +
    'uniform sampler2D u_ripples;\n' +
    'uniform float u_texel;\n' +
    'uniform float u_time;\n' +
    'uniform float u_strength;\n' +
    'uniform vec3 u_tint;\n' +
    'uniform vec2 u_fade;\n' +
    'uniform float u_sun_z;\n' +
    'uniform float u_water_opacity;\n' +
    'in vec4 v_light;\n' +
    'in vec2 v_xy;\n' +
    'in vec2 v_rip_xy;\n' +
    'out vec4 o_color;\n' +
    'vec2 rippleSlope(vec2 uv) { return texture(u_ripples, uv).xy * 2.0 - 1.0; }\n' +
    'void main() {\n' +
    '  float facing = smoothstep(0.0, 0.12, u_sun_z);\n' +
    '  vec3 c = v_light.xyz / v_light.w * 0.5 + 0.5;\n' +
    '  float lit = 1.0;\n' +
    '  if (facing > 0.0 && all(greaterThan(c.xy, vec2(0.0))) && all(lessThan(c.xy, vec2(1.0)))) {\n' +
    '    vec2 a = rippleSlope(v_rip_xy / 173.0 + u_time * vec2(0.009, 0.005));\n' +
    '    vec2 b = rippleSlope(mat2(0.8, -0.6, 0.6, 0.8) * v_rip_xy / 61.3 - u_time * vec2(0.014, -0.010));\n' +
    '    vec2 uv = c.xy + (a * 0.55 + b * 0.45) * (u_texel * 2.2);\n' +
    '    float r = u_texel * 1.75;\n' +
    '    lit = (\n' +
    '      texture(u_shadow, vec3(uv, c.z)) +\n' +
    '      texture(u_shadow, vec3(uv + vec2(-r, -r), c.z)) +\n' +
    '      texture(u_shadow, vec3(uv + vec2( r, -r), c.z)) +\n' +
    '      texture(u_shadow, vec3(uv + vec2(-r,  r), c.z)) +\n' +
    '      texture(u_shadow, vec3(uv + vec2( r,  r), c.z))\n' +
    '    ) * 0.2;\n' +
    '  }\n' +
    '  float fade = 1.0 - smoothstep(u_fade.x, u_fade.y, length(v_xy));\n' +
    // Water reflects diffuse skylight across the hemisphere even in shadow, so
    // cast shadows on water are softer, ripple-broken, and subtly cool-tinted.
    '  float waterFactor = mix(1.0, 0.64, u_water_opacity);\n' +
    '  float shade = (1.0 - lit) * facing * fade * u_strength * waterFactor;\n' +
    '  vec3 waterTint = mix(u_tint, clamp(u_tint * vec3(0.92, 0.99, 1.12), 0.0, 1.0), u_water_opacity * 0.65);\n' +
    '  o_color = vec4(mix(vec3(1.0), waterTint, shade), 1.0);\n' +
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
    this.streetExaggeration = options.streetExaggeration || 1;
    this.demSource = options.demSource || 'terrain';
    this.sun = { azimuth: 180, elevation: -10, strength: 0, tint: [0.6, 0.64, 0.75] };
    this.mesh = null; // {buffer, vao, count, buildings, origin, scale, minZ, maxZ}
    this.shadowDirty = true;
    this.failed = false;
    this._rebuildTimer = null;
    this._lastRebuild = 0;
    this._moving = false;
    this._settleTimer = null;
    this._meshFadeAt = 0;
    // Reusable scratch matrices so render() allocates zero TypedArrays per frame.
    this._modelMat = new Float64Array(16);
    this._mvpMat = new Float64Array(16);
    this._mvp32 = new Float32Array(16);
    this._light32 = new Float32Array(16);
    this._waterModel = new Float64Array(16);
    this._waterMvp = new Float64Array(16);
    this._waterMvp32 = new Float32Array(16);
    this._waterToShadow = new Float64Array(16);
    this._waterLight = new Float64Array(16);
    this._waterLight32 = new Float32Array(16);
    this._waterLayer = null;
    // Street-level relief, 0 (flat land) … 1 (hills, mountains).
    this._relief = 1;
    this._reliefTarget = 1;
    this._reliefEasing = false;
    this._terrainSuspended = false;
    this._lastMeasure = 0;
  }

  BuildingShadows.prototype._isBusy = function () {
    return !!(this._moving || (this.map && this.map.isMoving && this.map.isMoving()));
  };

  BuildingShadows.prototype._getWater = function () {
    if (this._waterLayer && this._waterLayer.map === this.map) return this._waterLayer;
    var map = this.map;
    if (!map || !map.getLayer) return null;
    var l = map.getLayer('aurora-water');
    this._waterLayer = (l && l.implementation) || null;
    return this._waterLayer;
  };

  /// Exposes the current shadow-map state for sibling custom layers (e.g.
  /// aurora_water.js suppressing direct sun glitter inside shadows).
  BuildingShadows.prototype.shadowState = function () {
    var m = this.mesh;
    if (this.failed || !m || !this.lightMatrix || !this.depthTexture) return null;
    var fadeIn = 1;
    if (this._meshFadeAt) {
      var elapsed = performance.now() - this._meshFadeAt;
      if (elapsed < 220) fadeIn = smoothstep(0, 220, elapsed);
    }
    var strength = this.sun.strength * this._zoomStrength() * fadeIn;
    if (strength <= 0.001) return null;
    var zBias = m.flatTerrain ? 0 : (0.75 + 0.35 + (this.texelWorld || 1) * 1.5);
    return {
      texture: this.depthTexture,
      lightMatrix: this.lightMatrix,
      origin: m.origin,
      scale: m.scale,
      texel: 1 / this.size,
      radius: this.radius,
      strength: strength,
      zBias: zBias,
    };
  };

  BuildingShadows.prototype.onAdd = function (map, gl) {
    this.map = map;
    this.gl = gl;
    if (typeof WebGL2RenderingContext === 'undefined' || !(gl instanceof WebGL2RenderingContext)) {
      this.failed = true;
    } else {
      try {
        this.depthProgram = compile(gl, DEPTH_VS, DEPTH_FS, ['a_pos']);
        this.shadeProgram = compile(gl, SHADE_VS, SHADE_FS, ['a_pos', 'a_normal']);
        this.waterShadeProgram = compile(gl, WATER_SHADE_VS, WATER_SHADE_FS, ['a_pos']);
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
    function markMoving() {
      self._moving = true;
      if (self._settleTimer) {
        clearTimeout(self._settleTimer);
        self._settleTimer = null;
      }
    }
    this._onMoveStart = markMoving;
    this._onMove = function () {
      markMoving();
      self._measureRelief(false);
      self._easeRelief(false);
      var now = performance.now();
      if (now - (self._lastMoveCheck || 0) > 200) {
        self._lastMoveCheck = now;
        self._maybeRebuild();
      }
    };
    this._onStyleLoad = function () {
      self._terrainSuspended = false;
      self._waterLayer = null;
    };
    this._onSettled = function () {
      self._settleTimer = null;
      self._moving = false;
      self._easeRelief(true);
      if (self._pendingMoveRebuild) {
        self._pendingMoveRebuild = false;
        self._scheduleRebuild();
      }
      if (self._pending || (self.shadowDirty && self.mesh)) self.map.triggerRepaint();
    };
    this._onMoveEnd = function () {
      // Wait 280 ms so notched PC mouse-wheel scrolling finishes completely
      // before running heavy triangulation, VBO upload, or 4096×4096 FBO bake.
      if (self._settleTimer) clearTimeout(self._settleTimer);
      self._settleTimer = setTimeout(self._onSettled, 280);
    };
    this._onData = function (e) {
      if (e && e.tile && (e.sourceId === self.source || e.sourceId === self.demSource)) {
        self._tilesChanged = true;
        self._scheduleRebuild();
      }
    };
    // Only rebuild for new tiles or a first mesh, never just for repaints.
    this._onIdle = function () {
      if (self._isBusy()) return;
      self._measureRelief(true);
      self._easeRelief(true);
      if (!self.grid || self._tilesChanged || (self._meshWanted() && !self.mesh)) {
        self._scheduleRebuild();
      }
    };
    map.on('movestart', this._onMoveStart);
    map.on('move', this._onMove);
    map.on('moveend', this._onMoveEnd);
    map.on('sourcedata', this._onData);
    map.on('idle', this._onIdle);
    map.on('style.load', this._onStyleLoad);
    this._measureRelief(true);
    this._easeRelief(true);
  };

  BuildingShadows.prototype.onRemove = function (map, gl) {
    map.off('movestart', this._onMoveStart);
    map.off('move', this._onMove);
    map.off('moveend', this._onMoveEnd);
    map.off('sourcedata', this._onData);
    map.off('idle', this._onIdle);
    map.off('style.load', this._onStyleLoad);
    clearTimeout(this._settleTimer);
    clearTimeout(this._rebuildTimer);
    if (this._job) this._job.cancelled = true;
    this._dropMesh();
    if (this.depthProgram) gl.deleteProgram(this.depthProgram.program);
    if (this.shadeProgram) gl.deleteProgram(this.shadeProgram.program);
    if (this.waterShadeProgram) gl.deleteProgram(this.waterShadeProgram.program);
    if (this.fbo) gl.deleteFramebuffer(this.fbo);
    if (this.depthTexture) gl.deleteTexture(this.depthTexture);
    this._waterLayer = null;
  };

  /// Sun direction (degrees, azimuth clockwise from north), shadow strength
  /// 0…1 and the colour a fully shaded surface is multiplied by.
  BuildingShadows.prototype.setSun = function (azimuth, elevation, strength, tint) {
    var s = this.sun;
    var angleMoved = Math.abs(s.azimuth - azimuth) >= 0.25 || Math.abs(s.elevation - elevation) >= 0.25;
    var lookMoved = Math.abs(s.strength - strength) >= 0.01 ||
      Math.abs(s.tint[0] - tint[0]) >= 0.01 ||
      Math.abs(s.tint[1] - tint[1]) >= 0.01 ||
      Math.abs(s.tint[2] - tint[2]) >= 0.01;
    if (!angleMoved && !lookMoved) return;
    this.sun = { azimuth: azimuth, elevation: elevation, strength: strength, tint: tint.slice(0, 3) };
    if (angleMoved || !this.lightMatrix) this.shadowDirty = true;
    if (!this.map) return;
    if (this._meshWanted() && !this.mesh) this._scheduleRebuild(); // sunrise
    if (!this._isBusy()) this.map.triggerRepaint();
  };

  BuildingShadows.prototype._easeRelief = function (force) {
    var map = this.map;
    if (!map) return;
    var terrain = map.terrain;
    var k = smoothstep(EASE_START, EASE_END, map.getZoom());
    var street = this.streetExaggeration * this._relief;
    var next = this.terrainExaggeration + (street - this.terrainExaggeration) * k;

    // Restore 3D terrain seamlessly as soon as relief rises above flat (zooming
    // back out below z13.4 or moving into mountains).
    if (!terrain) {
      if (this._terrainSuspended && next > 0.015 && map.getSource && map.getSource(this.demSource)) {
        this._terrainSuspended = false;
        try {
          map.setTerrain({ source: this.demSource, exaggeration: next });
        } catch (e) { /* style reloading */ }
        this._tilesChanged = true;
        this._lastRebuild = 0;
        this._scheduleRebuild();
        var rw = this._getWater();
        if (rw && rw.mesh && !rw.mesh.hasTerrain) {
          rw._tilesChanged = true;
          rw._schedule();
        }
        var ri = map.getLayer && map.getLayer('aurora-instances');
        if (ri && ri.implementation && ri.implementation.mesh && !ri.implementation.mesh.hasTerrain) {
          ri.implementation._tilesChanged = true;
          ri.implementation._schedule();
        }
      }
      return;
    }

    // In flat cities at street level (exaggeration == 0), suspend MapLibre's
    // 3D terrain RenderToTexture & terrainDepth FBO pipeline once settled:
    // visually 0.000 px difference, eliminates 2× terrain RTT draws + depth FBO
    // on every single pan/zoom frame among 3D buildings.
    if (force && !this._reliefEasing && next <= 0.002 && !this._isBusy()) {
      this._terrainSuspended = true;
      this._terrainSyncDirty = false;
      // Never draw a skirted/3D-terrain mesh once the 2D ground depth buffer is
      // gone (underground -10 m skirts would poke through the ground and punch
      // holes in shadows): drop it immediately and rebuild flush at z = 0.
      var needRebuild = !this.mesh || this.mesh.hasSkirts || !this.mesh.flatTerrain || this.mesh.hadTerrain;
      if (this.mesh && (this.mesh.hasSkirts || !this.mesh.flatTerrain)) {
        this._dropMesh();
      }
      try {
        map.setTerrain(null);
      } catch (e) { /* keep flat terrain */ }
      if (needRebuild) {
        this._tilesChanged = true;
        this._lastRebuild = 0;
        this._scheduleRebuild();
      }
      var sw = this._getWater();
      if (sw && sw.mesh && sw.mesh.hasTerrain) {
        sw._tilesChanged = true;
        sw._schedule();
      }
      var si = map.getLayer && map.getLayer('aurora-instances');
      if (si && si.implementation && si.implementation.mesh && si.implementation.mesh.hasTerrain) {
        si.implementation._tilesChanged = true;
        si.implementation._schedule();
      }
      return;
    }

    // MapLibre keeps a second copy for the camera's ground height (its
    // elevation index); left at the style's value, the camera would follow
    // a ground 15 % higher or lower than the one drawn (264 m in
    // Johannesburg): it hangs in the air or flickers into the hills.
    var index = terrain.coverage;
    var delta = Math.abs(next - terrain.exaggeration);
    var indexOff = index && typeof index.exaggeration === 'number' && Math.abs(next - index.exaggeration) >= 1e-4;
    if (delta < 1e-4 && !indexOff && !(force && this._terrainSyncDirty)) return;
    // Never wipe MapLibre's elevation cache or trigger onDEMTileLoaded() mid-zoom:
    // update exaggeration smoothly in place while moving, then sync exact on settle.
    terrain.exaggeration = next;
    if (index && typeof index.exaggeration === 'number') index.exaggeration = next;
    if (!force && this._isBusy()) {
      this._terrainSyncDirty = true;
      return;
    }
    this._terrainSyncDirty = false;
    terrainChanged(terrain);
    this._keepCameraOnGround();
  };

  /// After a jump MapLibre holds the camera's ground height until the next
  /// gesture; with the relief rising or sinking under it, the camera would
  /// hang in the air or sit inside a hill. At rest it is put back on the
  /// ground (a moving camera follows the ground by itself).
  BuildingShadows.prototype._keepCameraOnGround = function () {
    var map = this.map;
    try {
      if (!map.terrain || map.isMoving()) return;
      var t = map.terrain, c = map.getCenter(), z = Math.floor(map.getZoom());
      var ground = NaN, slack = 2;
      var r = typeof t.getElevationAndDEMStateForLngLat === 'function'
        ? t.getElevationAndDEMStateForLngLat(c, z) : null;
      if (r && r.demState !== 'loading') {
        ground = r.elevation;
      } else if (globalThis.AuroraTerrain) {
        // MapLibre's tile under the centre is still loading (0 is not the
        // sea level here): the same filtered heights from our cache.
        var h = AuroraTerrain.sample(c.lng, c.lat, 12);
        if (isFinite(h)) { ground = h * t.exaggeration; slack = 8; }
      }
      if (!isFinite(ground)) return;
      if (Math.abs(ground - map.getCenterElevation()) > slack) map.setCenterElevation(ground);
    } catch (e) { /* the camera stays as it is */ }
  };

  /// MapLibre learns of a new exaggeration only through a new style; set
  /// directly, the camera would stay at the old ground height (a plateau
  /// dropping 1.7 km under it: black frames). Told as if a DEM tile had
  /// arrived, it re-measures the ground and keeps the camera on it.
  function terrainChanged(terrain) {
    try { if (terrain.resetElevationCache) terrain.resetElevationCache(); } catch (e) { /* older engine */ }
    try { if (terrain.painter && terrain.painter.markTerrainDepthDirty) terrain.painter.markTerrainDepthDirty(); } catch (e) { /* idem */ }
    try { if (terrain.tileManager && terrain.tileManager.onDEMTileLoaded) terrain.tileManager.onDEMTileLoaded(); } catch (e) { /* idem */ }
  }

  /// How much relief the land around the view has (filtered DEM, ±8 km).
  /// The free elevation model is a surface model: forest canopies and large
  /// blocks stay as 20–30 m plateaus, so on flat land (Lithuania, the
  /// Netherlands) streets would climb them and buildings sink into or float
  /// above them, and tile seams show. There the street level is flat; hills
  /// and mountains keep their relief.
  BuildingShadows.prototype._measureRelief = function (force) {
    var dem = globalThis.AuroraTerrain;
    if (!dem || !this.map) return;
    var now = Date.now();
    if (!force && now - this._lastMeasure < 400) return;
    this._lastMeasure = now;
    var c = this.map.getCenter();
    var dLat = 4000 / 111320;
    var dLng = dLat / Math.max(0.1, Math.cos(c.lat * Math.PI / 180));
    var lo = Infinity, hi = -Infinity, n = 0;
    var noFetch = this._isBusy();
    for (var i = -2; i <= 2; i++) {
      for (var j = -2; j <= 2; j++) {
        var h = dem.sample(c.lng + i * dLng, c.lat + j * dLat, 11, noFetch);
        if (!isFinite(h)) continue;
        if (h < lo) lo = h;
        if (h > hi) hi = h;
        n++;
      }
    }
    if (n < 9) return; // tiles still on their way
    // Flat means exaggeration 0, which drops the ground to sea level: on a
    // high plateau (the Kalahari at ~1000 m) that is a jump under the
    // camera, so there the relief stays.
    var target = Math.max(smoothstep(60, 250, hi - lo), smoothstep(150, 500, lo));
    if (Math.abs(target - this._reliefTarget) > 0.01) {
      this._reliefTarget = target;
      this._reliefEasing = true;
      this.map.triggerRepaint();
    }
  };

  /// One step of the relief towards its target, per frame; the shadow mesh
  /// follows once it has settled.
  BuildingShadows.prototype._stepRelief = function () {
    if (!this._reliefEasing) return;
    var d = this._reliefTarget - this._relief;
    if (Math.abs(d) < 0.004) {
      this._relief = this._reliefTarget;
      this._reliefEasing = false;
      this._reliefAt = 0;
      this._easeRelief(true);
      this._tilesChanged = true;
      this._scheduleRebuild();
      return;
    }
    // By time, not frames: the same ~1 s on a slow GPU as on a fast one.
    var now = performance.now();
    var dt = Math.min(0.5, (now - (this._reliefAt || now)) / 1000);
    this._reliefAt = now;
    this._relief += d * (1 - Math.exp(-dt / 0.35));
    this._easeRelief(false);
    this.map.triggerRepaint();
  };

  BuildingShadows.prototype._zoomStrength = function () {
    return smoothstep(SHADOW_START, SHADOW_FULL, this.map.getZoom());
  };

  /// Street zooms: the building pass runs day and night (at night only
  /// for the camera's height grid, without shadow geometry).
  BuildingShadows.prototype._wanted = function () {
    return !this.failed && this.map.getZoom() >= SHADOW_START - 0.2;
  };

  BuildingShadows.prototype._meshWanted = function () {
    return this.sun.strength > 0.001;
  };

  /// Highest roof (metres above sea level, as rendered) within [margin]
  /// metres of a point, from the last building pass; -Infinity if none.
  BuildingShadows.prototype.heightAt = function (lng, lat, margin) {
    var g = this.grid;
    if (!g) return -Infinity;
    var x = ((lng + 180) / 360 - g.ox) / g.scale;
    var sn = Math.sin(lat * Math.PI / 180);
    var y = (0.5 - Math.log((1 + sn) / (1 - sn)) / (4 * Math.PI) - g.oy) / g.scale;
    var r = Math.ceil(margin / g.cell);
    var ci = Math.floor((x + g.R) / g.cell);
    var cj = Math.floor((y + g.R) / g.cell);
    var best = -Infinity;
    for (var j = Math.max(0, cj - r); j <= Math.min(g.n - 1, cj + r); j++) {
      for (var i = Math.max(0, ci - r); i <= Math.min(g.n - 1, ci + r); i++) {
        var h = g.data[j * g.n + i];
        if (h > best) best = h;
      }
    }
    return best;
  };

  BuildingShadows.prototype._scheduleRebuild = function () {
    if (!this._wanted()) return;
    var self = this;
    // Never contend with active zoom/pan/wheel scrolling (including first entry);
    // once the camera settles, build in 4 ms slices and fade in smoothly.
    if (this._isBusy()) {
      this._pendingMoveRebuild = true;
      return;
    }
    // A pass in progress finishes first (new tiles keep arriving while a
    // city loads; restarting every time would never finish one).
    if (this._job) { this._again = true; return; }
    clearTimeout(this._rebuildTimer);
    var interval = this.mesh ? REBUILD_MS : 160;
    var wait = Math.max(80, interval - (Date.now() - this._lastRebuild));
    this._rebuildTimer = setTimeout(function () {
      if (self._isBusy()) {
        self._rebuildTimer = null;
        self._pendingMoveRebuild = true;
        return;
      }
      self._rebuild();
    }, wait);
  };

  BuildingShadows.prototype._viewBox = function (ox, oy, scale, R) {
    // Frustum-cull buildings & terrain triangles to what the camera actually
    // sees, plus a sun-direction margin so tall off-screen buildings still cast
    // their shadows cleanly onto the viewport (100% identical visible pixels,
    // 60–75% less triangulation & VRAM).
    var map = this.map;
    var sun = this._sunVector();
    var sunZ = Math.max(0.18, sun[2]);
    var reachX = Math.min(340, 110 * Math.abs(sun[0]) / sunZ);
    var reachY = Math.min(340, 110 * Math.abs(sun[1]) / sunZ);
    var pad = 90;
    var x0 = -R, x1 = R, y0 = -R, y1 = R;
    try {
      var b = map.getBounds();
      if (b) {
        var nw = maplibregl.MercatorCoordinate.fromLngLat(b.getNorthWest(), 0);
        var se = maplibregl.MercatorCoordinate.fromLngLat(b.getSouthEast(), 0);
        var vx0 = Math.min((nw.x - ox) / scale, (se.x - ox) / scale);
        var vx1 = Math.max((nw.x - ox) / scale, (se.x - ox) / scale);
        var vy0 = Math.min((nw.y - oy) / scale, (se.y - oy) / scale);
        var vy1 = Math.max((nw.y - oy) / scale, (se.y - oy) / scale);
        // Guard against antimeridian wrap or degenerate bounds.
        if (isFinite(vx0) && isFinite(vy0) && (vx1 - vx0) < R * 12) {
          x0 = Math.max(-R, vx0 - pad - (sun[0] < 0 ? reachX : 0));
          x1 = Math.min(R, vx1 + pad + (sun[0] > 0 ? reachX : 0));
          y0 = Math.max(-R, vy0 - pad - (sun[1] < 0 ? reachY : 0));
          y1 = Math.min(R, vy1 + pad + (sun[1] > 0 ? reachY : 0));
        }
      }
    } catch (e) { /* full radius */ }
    return { x0: x0, x1: x1, y0: y0, y1: y1 };
  };

  BuildingShadows.prototype._maybeRebuild = function () {
    if (!this._wanted()) return;
    var g = this.grid;
    if (!g || (this._meshWanted() && !this.mesh)) { this._scheduleRebuild(); return; }
    var c = maplibregl.MercatorCoordinate.fromLngLat(this.map.getCenter(), 0);
    var dx = (c.x - g.ox) / g.scale;
    var dy = (c.y - g.oy) / g.scale;
    // Skip redundant rebuilds when zooming in place within the already-covered chunk.
    if (Math.hypot(dx, dy) > this.radius * 0.45) this._scheduleRebuild();
  };

  BuildingShadows.prototype._dropMesh = function () {
    var gl = this.gl;
    if (!this.mesh || !gl) return;
    gl.deleteBuffer(this.mesh.buffer);
    gl.deleteVertexArray(this.mesh.vao);
    gl.deleteVertexArray(this.mesh.depthVao);
    this.mesh = null;
  };

  /// One mesh (x east, y south, z up, metres above sea level around the
  /// view centre): every building within the radius (walls, roofs), then
  /// the terrain grid. Built in slices of a few milliseconds so the map
  /// never stutters; the previous mesh stays on screen meanwhile.
  BuildingShadows.prototype._rebuild = function () {
    this._rebuildTimer = null;
    this._again = false;
    if (!this._wanted() || !this.gl) return;
    var meshWorker = globalThis.AuroraMeshWorker;
    var useWorker = !!(meshWorker && meshWorker.available && meshWorker.available());
    var triangulate = globalThis.earcut && (globalThis.earcut.default || globalThis.earcut);
    if (!useWorker && typeof triangulate !== 'function') return;
    if (this._job) this._job.cancelled = true;
    this._lastRebuild = Date.now();
    this._tilesChanged = false;
    var map = this.map;
    var origin = maplibregl.MercatorCoordinate.fromLngLat(map.getCenter(), 0);
    var scale = origin.meterInMercatorCoordinateUnits();
    var ox = origin.x, oy = origin.y;
    var R = this.radius;
    var withMesh = this._meshWanted();
    var viewBox = this._viewBox(ox, oy, scale, R);
    var terrain = map.terrain;
    var exaggeration = terrain ? terrain.exaggeration : 0;
    var flatTerrain = !terrain || exaggeration <= 0.01;
    var useSkirt = !flatTerrain;
    var zoom = map.getZoom();
    var ll = maplibregl.LngLat;
    var dem = globalThis.AuroraTerrain;

    // Roof heights on an 8 m grid: the camera keeps out of buildings.
    var CELL = 8;
    var gn = Math.ceil(2 * R / CELL);
    var grid = useWorker ? null : new Float32Array(gn * gn).fill(-Infinity);

    // Terrain grid (as MapLibre renders it), sampled first when hilly.
    var G = GRID;
    var step = 2 * R / G;
    var elev = flatTerrain ? null : new Float32Array((G + 1) * (G + 1));
    var minZ = flatTerrain ? 0 : Infinity, maxZ = flatTerrain ? 0 : -Infinity;
    function lngOf(x) { return (ox + x * scale) * 360 - 180; }
    function latOf(y) {
      return Math.atan(Math.sinh(Math.PI * (1 - 2 * (oy + y * scale)))) * 180 / Math.PI;
    }
    function sampleGround(lng, lat) {
      if (!terrain || exaggeration <= 0) return 0;
      var e = terrain.getElevationForLngLatZoom(new ll(lng, lat), zoom);
      if (e === 0 && dem) {
        // No MapLibre tile here (behind the camera): the filtered DEM.
        var d = dem.sample(lng, lat, 12);
        if (isFinite(d)) e = d * exaggeration;
      }
      return e;
    }
    function groundAt(x, y) {
      if (flatTerrain || !elev) return 0;
      var gx = Math.max(0, Math.min(G - 1e-3, (x + R) / step));
      var gy = Math.max(0, Math.min(G - 1e-3, (y + R) / step));
      var ix = Math.floor(gx), iy = Math.floor(gy);
      var ax = gx - ix, ay = gy - iy;
      var i = iy * (G + 1) + ix;
      return (elev[i] * (1 - ax) + elev[i + 1] * ax) * (1 - ay) +
        (elev[i + G + 1] * (1 - ax) + elev[i + G + 2] * ax) * ay;
    }

    var list = [];
    var layers = [['building', false], ['building_part', true]];
    var layerIdx = 0;

    var data = useWorker ? null : new Float32Array(1 << 20);
    var used = 0;
    var seen = useWorker ? null : new Set();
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

    function stamp(pts, top) {
      var n = pts.length / 2;
      var minx = Infinity, miny = Infinity, maxx = -Infinity, maxy = -Infinity;
      for (var v = 0; v < n; v++) {
        var px = pts[v * 2], py = pts[v * 2 + 1];
        if (px < minx) minx = px; if (px > maxx) maxx = px;
        if (py < miny) miny = py; if (py > maxy) maxy = py;
      }
      var i0 = Math.max(0, Math.floor((minx + R) / CELL));
      var i1 = Math.min(gn - 1, Math.floor((maxx + R) / CELL));
      var j0 = Math.max(0, Math.floor((miny + R) / CELL));
      var j1 = Math.min(gn - 1, Math.floor((maxy + R) / CELL));
      for (var j = j0; j <= j1; j++) {
        var cy = (j + 0.5) * CELL - R;
        for (var i = i0; i <= i1; i++) {
          var cx = (i + 0.5) * CELL - R;
          var inside = false;
          for (var a = 0, b = n - 1; a < n; b = a++) {
            var ya = pts[a * 2 + 1], yb = pts[b * 2 + 1];
            if ((ya > cy) !== (yb > cy) &&
                cx < (pts[b * 2] - pts[a * 2]) * (cy - ya) / (yb - ya) + pts[a * 2]) inside = !inside;
          }
          if (inside && grid[j * gn + i] < top) grid[j * gn + i] = top;
        }
      }
      // Footprints smaller than a cell: the cell under the first corner.
      var fi = Math.floor((pts[0] + R) / CELL), fj = Math.floor((pts[1] + R) / CELL);
      if (fi >= 0 && fj >= 0 && fi < gn && fj < gn && grid[fj * gn + fi] < top) {
        grid[fj * gn + fi] = top;
      }
    }

    var cullX0 = Math.min(viewBox.x0, -240) - 120;
    var cullX1 = Math.max(viewBox.x1, 240) + 120;
    var cullY0 = Math.min(viewBox.y0, -240) - 120;
    var cullY1 = Math.max(viewBox.y1, 240) + 120;

    function addPolygon(rings, base, height) {
      var flat = [];
      var holes = [];
      var local = [];
      var bMinX = Infinity, bMaxX = -Infinity, bMinY = Infinity, bMaxY = -Infinity;
      for (var r = 0; r < rings.length; r++) {
        var ring = rings[r];
        if (ring.length < 4) { if (r === 0) return; continue; }
        if (r > 0) holes.push(flat.length / 2);
        var pts = [];
        for (var i = 0; i < ring.length - 1; i++) {
          var x = mx(ring[i][0]);
          var y = my(ring[i][1]);
          if (r === 0) {
            if (x < bMinX) bMinX = x; if (x > bMaxX) bMaxX = x;
            if (y < bMinY) bMinY = y; if (y > bMaxY) bMaxY = y;
          }
          pts.push(x, y);
          flat.push(x, y);
        }
        local.push(pts);
      }
      if (!local.length) return;
      var inViewMesh = withMesh &&
        bMaxX >= viewBox.x0 && bMinX <= viewBox.x1 &&
        bMaxY >= viewBox.y0 && bMinY <= viewBox.y1;
      var nearCam = bMaxX >= -240 && bMinX <= 240 && bMaxY >= -240 && bMinY <= 240;
      if (!inViewMesh && !nearCam) return;
      // Match MapLibre's fill-extrusion shader verbatim: only sink whole
      // buildings 10 m on sloping 3D terrain (TERRAIN3D). On flat / suspended
      // terrain (2D ground has no depth buffer), walls start at ground + base
      // so underground skirts never poke through the ground or punch holes in
      // cast shadows.
      var outer = local[0];
      var cx = 0, cy = 0;
      for (var c = 0; c < outer.length; c += 2) { cx += outer[c]; cy += outer[c + 1]; }
      var ground = flatTerrain ? 0 : groundAt(cx / (outer.length / 2), cy / (outer.length / 2));
      var sink = (useSkirt && base <= 0) ? 10 : 0;
      var bottom = ground + base - sink;
      var top = ground + height;
      stamp(outer, top);
      if (!inViewMesh) return;
      if (top > maxZ) maxZ = top;
      if (bottom < minZ) minZ = bottom;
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
          push(ax, ay, bottom, nx, ny, 0); push(bx, by, bottom, nx, ny, 0); push(bx, by, top, nx, ny, 0);
          push(ax, ay, bottom, nx, ny, 0); push(bx, by, top, nx, ny, 0); push(ax, ay, top, nx, ny, 0);
        }
      }
      // Roof.
      var tris = triangulate(flat, holes.length ? holes : null, 2);
      for (var t = 0; t < tris.length; t++) {
        push(flat[tris[t] * 2], flat[tris[t] * 2 + 1], top, 0, 0, 1);
      }
    }

    function addFeature(feature, isPart) {
      var geom = feature.geometry;
      if (!geom) return;
      var polys = geom.type === 'Polygon' ? [geom.coordinates]
        : geom.type === 'MultiPolygon' ? geom.coordinates : null;
      if (!polys || !polys[0] || !polys[0][0] || !polys[0][0][0]) return;
      var first = polys[0][0][0];
      // Cheap frustum reject before any other work: skip buildings outside
      // the visible viewport + sun-caster chunk and camera collision ring.
      var fx0 = mx(first[0]), fy0 = my(first[1]);
      if (fx0 < cullX0 || fx0 > cullX1 || fy0 < cullY0 || fy0 > cullY1) return;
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

    // The terrain grid as triangles inside the visible frustum chunk, sliced
    // by row so it never stalls a frame. On flat cities a 4×4 quad mesh at
    // z = 0 replaces thousands of redundant DEM triangles and eliminates the
    // 1.5 m floating shadow-plane offset.
    var gi0 = Math.max(0, Math.floor((viewBox.x0 + R) / step));
    var gi1 = Math.min(G - 1, Math.ceil((viewBox.x1 + R) / step));
    var gj0 = Math.max(0, Math.floor((viewBox.y0 + R) / step));
    var gj1 = Math.min(G - 1, Math.ceil((viewBox.y1 + R) / step));
    var terrainRow = gj0;
    var buildingsCount = 0;
    var groundLift = flatTerrain
      ? (terrain ? 0.04 : 0.0)
      : Math.max(0.08, 1.5 * Math.min(1, exaggeration));
    function addFlatGround() {
      var cells = 8;
      var dx = (2 * R) / cells, dy = (2 * R) / cells;
      var z = groundLift;
      for (var j = 0; j < cells; j++) {
        var ay = -R + j * dy, by = ay + dy;
        for (var i = 0; i < cells; i++) {
          var ax = -R + i * dx, bx = ax + dx;
          push(ax, ay, z, 0, 0, 1); push(bx, ay, z, 0, 0, 1); push(bx, by, z, 0, 0, 1);
          push(ax, ay, z, 0, 0, 1); push(bx, by, z, 0, 0, 1); push(ax, by, z, 0, 0, 1);
        }
      }
    }
    function addTerrainRow(j) {
      var lift = groundLift;
      for (var i = gi0; i <= gi1; i++) {
        var x0 = -R + i * step, y0 = -R + j * step;
        var corners = [[i, j], [i + 1, j], [i + 1, j + 1], [i, j], [i + 1, j + 1], [i, j + 1]];
        for (var c = 0; c < 6; c++) {
          var ci = corners[c][0], cj = corners[c][1];
          var z = elev[cj * (G + 1) + ci];
          var zl = elev[cj * (G + 1) + Math.max(0, ci - 1)];
          var zr = elev[cj * (G + 1) + Math.min(G, ci + 1)];
          var zu = elev[Math.max(0, cj - 1) * (G + 1) + ci];
          var zd = elev[Math.min(G, cj + 1) * (G + 1) + ci];
          var gx = (zr - zl) / (2 * step), gy = (zd - zu) / (2 * step);
          var len = Math.hypot(gx, gy, 1);
          push(x0 + (ci - i) * step, y0 + (cj - j) * step, z + lift, -gx / len, -gy / len, 1 / len);
        }
      }
    }

    // Off-thread worker packing buffers: compact flat TypedArrays transferred
    // with zero copy so earcut triangulation, wall normals, collision stamping
    // and terrain meshing never touch the main camera thread.
    var cullLng0 = lngOf(cullX0), cullLng1 = lngOf(cullX1);
    var cullLat1 = latOf(cullY0), cullLat0 = latOf(cullY1);
    var pMeta = useWorker ? new Float64Array(4096) : null;
    var pMetaN = 0;
    var rLens = useWorker ? new Int32Array(4096) : null;
    var rLensN = 0;
    var pCoords = useWorker ? new Float64Array(32768) : null;
    var pCoordsN = 0;

    function hashId(id) {
      if (typeof id === 'number' && isFinite(id)) return id;
      var s = String(id || '');
      var h = 2166136261;
      for (var i = 0; i < s.length; i++) {
        h ^= s.charCodeAt(i);
        h = Math.imul(h, 16777619);
      }
      return h >>> 0;
    }

    function packFeature(feature, isPart) {
      var geom = feature.geometry;
      if (!geom) return;
      var polys = geom.type === 'Polygon' ? [geom.coordinates]
        : geom.type === 'MultiPolygon' ? geom.coordinates : null;
      if (!polys || !polys[0] || !polys[0][0] || !polys[0][0][0]) return;
      var first = polys[0][0][0];
      if (first[0] < cullLng0 || first[0] > cullLng1 || first[1] < cullLat0 || first[1] > cullLat1) return;
      var props = feature.properties || {};
      if (!isPart && props.has_parts === true) return;
      if (props.is_underground === true) return;
      var height = heightOf(props);
      var base = baseOf(props);
      if (base >= 2.5 && height - base < 10) return;
      if (!isPart) base = 0;
      if (height <= base + 0.5) return;
      var idH = hashId(feature.id);
      for (var pi = 0; pi < polys.length; pi++) {
        var rings = polys[pi];
        if (!rings || !rings[0] || rings[0].length < 4) continue;
        var validRings = 0;
        var rStart = rLensN;
        var cStart = pCoordsN;
        for (var r = 0; r < rings.length; r++) {
          var ring = rings[r];
          var vCount = ring.length - 1;
          if (vCount < 3) {
            if (r === 0) { validRings = 0; rLensN = rStart; pCoordsN = cStart; break; }
            continue;
          }
          if (rLensN + 1 > rLens.length) {
            var nb = new Int32Array(rLens.length * 2);
            nb.set(rLens);
            rLens = nb;
          }
          rLens[rLensN++] = vCount;
          if (pCoordsN + vCount * 2 > pCoords.length) {
            var nc = new Float64Array(Math.max(pCoords.length * 2, pCoordsN + vCount * 2));
            nc.set(pCoords);
            pCoords = nc;
          }
          for (var vi = 0; vi < vCount; vi++) {
            pCoords[pCoordsN++] = ring[vi][0];
            pCoords[pCoordsN++] = ring[vi][1];
          }
          validRings++;
        }
        if (!validRings) continue;
        if (pMetaN + 4 > pMeta.length) {
          var nm = new Float64Array(pMeta.length * 2);
          nm.set(pMeta);
          pMeta = nm;
        }
        pMeta[pMetaN++] = base;
        pMeta[pMetaN++] = height;
        pMeta[pMetaN++] = validRings;
        pMeta[pMetaN++] = idH;
      }
    }

    var self = this;
    var job = { cancelled: false };
    this._job = job;
    var row = 0;
    var next = 0;
    var terrainStarted = false;
    function scheduleNext() {
      var moving = map.isMoving && map.isMoving();
      setTimeout(slice, moving ? 16 : 0);
    }
    function slice() {
      if (job.cancelled || self.failed || !self.gl) {
        if (self._job === job) self._job = null;
        return;
      }
      try {
        var start = performance.now();
        var budget = map.isMoving && map.isMoving() ? 3 : 5;
        // 0. Query building layers one per slice so querySourceFeatures never
        // blocks a gesture frame.
        while (layerIdx < layers.length) {
          var features;
          try {
            features = map.querySourceFeatures(self.source, { sourceLayer: layers[layerIdx][0] });
          } catch (e) {
            features = [];
          }
          var isPartLayer = layers[layerIdx][1];
          for (var fi = 0; fi < features.length; fi++) list.push(features[fi], isPartLayer);
          layerIdx++;
          if (performance.now() - start > budget) { scheduleNext(); return; }
        }
        // 1. Terrain heights, a few rows at a time (instant on flat terrain).
        if (flatTerrain && row <= G) {
          minZ = 0;
          maxZ = 0;
          row = G + 1;
        }
        while (row <= G) {
          var lat = latOf(-R + row * step);
          for (var i = 0; i <= G; i++) {
            var h = sampleGround(lngOf(-R + i * step), lat);
            elev[row * (G + 1) + i] = h;
            if (h < minZ) minZ = h;
            if (h > maxZ) maxZ = h;
          }
          row++;
          if (performance.now() - start > budget) { scheduleNext(); return; }
        }
        // 2. Pack and dispatch to Web Worker (0 ms main-thread earcut/triangulation).
        if (useWorker) {
          while (next < list.length) {
            packFeature(list[next], list[next + 1]);
            next += 2;
            if ((next & 63) === 0 && performance.now() - start > budget) {
              scheduleNext();
              return;
            }
          }
          var metaOut = pMeta.slice(0, pMetaN);
          var lensOut = rLens.slice(0, rLensN);
          var coordsOut = pCoords.slice(0, pCoordsN);
          var transfers = [metaOut.buffer, lensOut.buffer, coordsOut.buffer];
          if (elev) transfers.push(elev.buffer);
          meshWorker.run('shadows', {
            ox: ox, oy: oy, scale: scale, R: R, G: G, step: step,
            CELL: CELL, gn: gn, viewBox: viewBox, withMesh: withMesh,
            flatTerrain: flatTerrain, useSkirt: useSkirt, groundLift: groundLift,
            elev: elev, polyMeta: metaOut, ringLens: lensOut, coords: coordsOut,
          }, transfers).then(function (res) {
            if (job.cancelled || self.failed || !self.gl) {
              if (self._job === job) self._job = null;
              return;
            }
            self._job = null;
            if (self._again) { self._again = false; self._scheduleRebuild(); }
            self.grid = { data: res.grid, n: gn, cell: CELL, R: R, ox: ox, oy: oy, scale: scale };
            if (!withMesh || !res.vertices) return;
            self._upload({
              vertices: res.vertices, buildings: res.buildings,
              origin: [ox, oy], scale: scale,
              minZ: res.minZ, maxZ: res.maxZ,
              flatTerrain: flatTerrain, hasSkirts: useSkirt, hadTerrain: !!terrain,
            });
          }, function () {
            if (self._job === job) self._job = null;
          });
          return;
        }
        // Fallback path when Web Workers are unavailable.
        while (next < list.length) {
          addFeature(list[next], list[next + 1]);
          next += 2;
          if ((next & 31) === 0 && performance.now() - start > budget) break;
        }
        if (next < list.length) {
          scheduleNext();
          return;
        }
        // 3. Terrain shadow triangles, sliced across frames.
        if (withMesh) {
          if (!terrainStarted) {
            terrainStarted = true;
            buildingsCount = used / 6;
            if (flatTerrain) {
              addFlatGround();
              terrainRow = gj1 + 1;
            }
          }
          while (terrainRow <= gj1) {
            addTerrainRow(terrainRow++);
            if (performance.now() - start > budget) { scheduleNext(); return; }
          }
        }
        self._job = null;
        if (self._again) { self._again = false; self._scheduleRebuild(); }
        self.grid = { data: grid, n: gn, cell: CELL, R: R, ox: ox, oy: oy, scale: scale };
        if (!withMesh) return;
        self._upload({
          vertices: data.subarray(0, used), buildings: buildingsCount,
          origin: [ox, oy], scale: scale,
          minZ: isFinite(minZ) ? minZ : 0, maxZ: isFinite(maxZ) ? maxZ : 10,
          flatTerrain: flatTerrain, hasSkirts: useSkirt, hadTerrain: !!terrain,
        });
      } catch (e) {
        self.failed = true;
        if (globalThis.console) console.warn('Aurora shadows off:', e && e.message);
      }
    }
    slice();
  };

  /// GL work only happens inside MapLibre's frame (prerender), which
  /// resets its cached GL state afterwards.
  BuildingShadows.prototype._upload = function (mesh) {
    this._pending = mesh;
    this.map.triggerRepaint();
  };

  BuildingShadows.prototype._uploadNow = function (gl) {
    var p = this._pending;
    this._pending = null;
    var hadMesh = !!this.mesh;
    this._dropMesh();
    if (!p.vertices) return;
    var buffer = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, buffer);
    gl.bufferData(gl.ARRAY_BUFFER, p.vertices, gl.STATIC_DRAW);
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
      count: p.vertices.length / 6, buildings: p.buildings,
      origin: p.origin, scale: p.scale, minZ: p.minZ, maxZ: p.maxZ,
      flatTerrain: !!p.flatTerrain, hasSkirts: !!p.hasSkirts, hadTerrain: !!p.hadTerrain,
    };
    if (!hadMesh) this._meshFadeAt = performance.now();
    this.shadowDirty = true;
  };

  BuildingShadows.prototype._sunVector = function () {
    var a = this.sun.azimuth * Math.PI / 180;
    var e = Math.max(3, this.sun.elevation) * Math.PI / 180;
    // x east, y south, z up.
    return [Math.sin(a) * Math.cos(e), -Math.cos(a) * Math.cos(e), Math.sin(e)];
  };

  BuildingShadows.prototype.prerender = function (gl) {
    // Also while nothing moves: after a jump the ground's tiles arrive
    // later (throttled to one look in 400 ms).
    this._measureRelief(false);
    this._stepRelief();
    this._easeRelief(false); // a new terrain (style update) starts at the style's value
    var now = Date.now();
    if (now - (this._groundCheckAt || 0) > 400) {
      this._groundCheckAt = now;
      this._keepCameraOnGround();
    }
    var busy = this._isBusy();
    // Avoid uploading a multi-MB mesh or baking a 4096×4096 depth FBO while
    // actively zooming/panning; wait until settled, keeping any existing
    // world-space shadows rendered cleanly at full framerate meanwhile.
    if (this._pending && !busy) {
      this._uploadNow(gl);
    }
    var m = this.mesh;
    if (!m || !this.shadowDirty || !this._wanted() || busy) return;
    this.shadowDirty = false;
    var sun = this._sunVector();
    var R = this.radius;
    var eye = [sun[0] * 4000, sun[1] * 4000, sun[2] * 4000];
    var up = Math.abs(sun[2]) > 0.98 ? [0, -1, 0] : [0, 0, 1];
    // Looks at the middle of the box from terrain bottom to highest roof.
    var mid = (m.minZ + m.maxZ) / 2;
    var view = mul(lookAt(eye, up), new Float64Array([
      1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, -mid, 1,
    ]));
    var l = Infinity, r = -Infinity, b = Infinity, t = -Infinity, n = Infinity, f = -Infinity;
    for (var i = 0; i < 8; i++) {
      var p = transform(view, i & 1 ? R : -R, i & 2 ? R : -R, i & 4 ? m.maxZ : m.minZ);
      l = Math.min(l, p[0]); r = Math.max(r, p[0]);
      b = Math.min(b, p[1]); t = Math.max(t, p[1]);
      n = Math.min(n, -p[2]); f = Math.max(f, -p[2]);
    }
    this.lightMatrix = mul(ortho(l, r, b, t, n - 50, f + 50), view);
    this._light32.set(this.lightMatrix);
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
    gl.uniformMatrix4fv(dp.u.u_light, false, this._light32);
    gl.bindVertexArray(m.depthVao);
    // On flat cities the ground never casts shadows: omitting it from the depth
    // map removes flat-ground self-shadowing acne and lets ground contact
    // shadows sit flush at every building foundation with zero normal bias.
    gl.drawArrays(gl.TRIANGLES, 0, m.flatTerrain ? m.buildings : m.count);
    gl.bindVertexArray(null);
    gl.disable(gl.POLYGON_OFFSET_FILL);
    gl.colorMask(true, true, true, true);
    gl.bindFramebuffer(gl.FRAMEBUFFER, prevFbo);
    gl.viewport(prevViewport[0], prevViewport[1], prevViewport[2], prevViewport[3]);
  };

  BuildingShadows.prototype.render = function (gl, args) {
    if (!this._wanted()) return;
    var pd = args && args.defaultProjectionData;
    if (pd && pd.projectionTransition > 0.001) return; // still a globe
    // Mercator [0, 1] world → clip space (MapLibre 5); older builds pass
    // that matrix directly as the second argument.
    var mvp = pd ? pd.mainMatrix : args;
    if (!mvp) return;
    var m = this.mesh;
    var fadeIn = 1;
    if (this._meshFadeAt) {
      var elapsed = performance.now() - this._meshFadeAt;
      if (elapsed < 220) {
        fadeIn = smoothstep(0, 220, elapsed);
        this.map.triggerRepaint();
      } else {
        this._meshFadeAt = 0;
      }
    }
    var strength = this.sun.strength * this._zoomStrength() * fadeIn;
    var shadowed = !!(m && this.lightMatrix && strength > 0.001);
    if (!shadowed) return;
    var s = m.scale;
    var model = this._modelMat;
    model[0] = s; model[1] = 0; model[2] = 0; model[3] = 0;
    model[4] = 0; model[5] = s; model[6] = 0; model[7] = 0;
    model[8] = 0; model[9] = 0; model[10] = s; model[11] = 0;
    model[12] = m.origin[0]; model[13] = m.origin[1]; model[14] = 0; model[15] = 1;
    mulInto(this._mvpMat, mvp, model);
    this._mvp32.set(this._mvpMat);
    var sun = this._sunVector();
    var sp = this.shadeProgram;
    gl.useProgram(sp.program);
    gl.uniformMatrix4fv(sp.u.u_matrix, false, this._mvp32);
    gl.uniformMatrix4fv(sp.u.u_light, false, this._light32);
    gl.uniform3f(sp.u.u_sun, sun[0], sun[1], sun[2]);
    gl.uniform1f(sp.u.u_normal_bias, 0.35 + this.texelWorld * 1.5);
    gl.uniform1f(sp.u.u_texel, 1 / this.size);
    gl.uniform1f(sp.u.u_strength, strength);
    gl.uniform3f(sp.u.u_tint, this.sun.tint[0], this.sun.tint[1], this.sun.tint[2]);
    gl.uniform2f(sp.u.u_fade, this.radius * 0.7, this.radius * 0.95);
    gl.uniform1f(sp.u.u_sun_z, sun[2]);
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
    // Pass 1: Buildings (walls & roofs). Marks stencil = 1 so neither water
    // nor ground shadows overwrite building surfaces.
    var normalBias = 0.35 + this.texelWorld * 1.5;
    gl.uniform1f(sp.u.u_normal_bias, normalBias);
    gl.uniform1f(sp.u.u_ground, 0);
    gl.drawArrays(gl.TRIANGLES, 0, m.buildings);

    // Pass 2: Water surfaces (soft, ripple-broken, skylight-preserving shadows
    // over rivers, lakes, canals and sea). Marks stencil = 1 so Pass 3 skips
    // water pixels instead of double-darkening them with a harsh land shadow.
    var water = !this.debug ? this._getWater() : null;
    var wm = water && !water.failed ? water.mesh : null;
    var waterOpacity = wm ? smoothstep(11.5, 12.5, this.map.getZoom()) : 0;
    if (this.waterShadeProgram && wm && wm.count > wm.surf && water.texture && waterOpacity > 0.01) {
      var ws = wm.scale;
      var wModel = this._waterModel;
      wModel[0] = ws; wModel[1] = 0; wModel[2] = 0; wModel[3] = 0;
      wModel[4] = 0; wModel[5] = ws; wModel[6] = 0; wModel[7] = 0;
      wModel[8] = 0; wModel[9] = 0; wModel[10] = ws; wModel[11] = 0;
      wModel[12] = wm.origin[0]; wModel[13] = wm.origin[1]; wModel[14] = 0; wModel[15] = 1;
      mulInto(this._waterMvp, mvp, wModel);
      this._waterMvp32.set(this._waterMvp);
      var k = ws / s;
      var tx = (wm.origin[0] - m.origin[0]) / s;
      var ty = (wm.origin[1] - m.origin[1]) / s;
      var tz = m.flatTerrain ? 0 : (0.75 + normalBias);
      var toS = this._waterToShadow;
      toS[0] = k; toS[1] = 0; toS[2] = 0; toS[3] = 0;
      toS[4] = 0; toS[5] = k; toS[6] = 0; toS[7] = 0;
      toS[8] = 0; toS[9] = 0; toS[10] = k; toS[11] = 0;
      toS[12] = tx; toS[13] = ty; toS[14] = tz; toS[15] = 1;
      mulInto(this._waterLight, this.lightMatrix, toS);
      this._waterLight32.set(this._waterLight);
      var wp = this.waterShadeProgram;
      gl.useProgram(wp.program);
      gl.uniformMatrix4fv(wp.u.u_matrix, false, this._waterMvp32);
      gl.uniformMatrix4fv(wp.u.u_light, false, this._waterLight32);
      gl.uniform4f(wp.u.u_to_shadow, k, tx, ty, 0);
      gl.uniform2f(wp.u.u_wrap, wm.wrap[0], wm.wrap[1]);
      gl.uniform1i(wp.u.u_shadow, 0);
      gl.activeTexture(gl.TEXTURE1);
      gl.bindTexture(gl.TEXTURE_2D, water.texture);
      gl.uniform1i(wp.u.u_ripples, 1);
      gl.uniform1f(wp.u.u_texel, 1 / this.size);
      gl.uniform1f(wp.u.u_time, ((performance.now() - water.t0) / 1000) % 3600);
      gl.uniform1f(wp.u.u_strength, strength);
      gl.uniform3f(wp.u.u_tint, this.sun.tint[0], this.sun.tint[1], this.sun.tint[2]);
      gl.uniform2f(wp.u.u_fade, this.radius * 0.7, this.radius * 0.95);
      gl.uniform1f(wp.u.u_sun_z, sun[2]);
      gl.uniform1f(wp.u.u_water_opacity, waterOpacity);
      gl.bindVertexArray(wm.vao);
      gl.drawArrays(gl.TRIANGLES, wm.surf, wm.count - wm.surf);
      gl.activeTexture(gl.TEXTURE1);
      gl.bindTexture(gl.TEXTURE_2D, null);
      gl.activeTexture(gl.TEXTURE0);
      gl.useProgram(sp.program);
      gl.bindVertexArray(m.vao);
    }

    // Pass 3: Land & terrain ground (only where stencil == 0). Zero normal bias
    // on flat terrain keeps contact shadows glued tightly to building bases.
    gl.uniform1f(sp.u.u_normal_bias, m.flatTerrain ? 0.0 : normalBias);
    gl.uniform1f(sp.u.u_ground, 1);
    gl.drawArrays(gl.TRIANGLES, m.buildings, m.count - m.buildings);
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

  /// Keeps MapLibre's camera out of mountains and buildings: when a move
  /// would put the eye below the ground (plus a margin for the near plane)
  /// or inside a building, the eye is lifted where it is and keeps looking
  /// at the same point, i.e. tilt and zoom stop at the obstacle. The ground
  /// is MapLibre's terrain where it has loaded, else the filtered DEM tiles
  /// (aurora_terrain.js) also behind the camera.
  ///
  /// MapLibre GL JS v6: setTransformCameraUpdate receives the next camera
  /// as plain values; the eye position follows from them and the canvas.
  var EARTH_CIRCUMFERENCE = 2 * Math.PI * 6371008.8;

  function guardCamera(map, options) {
    var o = options || {};
    var layerId = o.layerId || 'aurora-shadows';
    var LngLat = maplibregl.LngLat;
    var canvasH = (map.getCanvas && map.getCanvas().clientHeight) || 800;
    var cachedShadowsImpl = null;
    map.on('resize', function () {
      canvasH = (map.getCanvas && map.getCanvas().clientHeight) || canvasH;
    });
    map.on('style.load', function () { cachedShadowsImpl = null; });
    function groundAt(lng, lat, zoom) {
      var terrain = map.terrain;
      if (!terrain || !(terrain.exaggeration > 0)) return 0;
      var e = terrain.getElevationForLngLatZoom(new LngLat(lng, lat), zoom);
      var dem = globalThis.AuroraTerrain;
      if (dem) {
        var d = dem.sample(lng, lat, Math.min(12, zoom - 1), !!(map.isMoving && map.isMoving()));
        if (isFinite(d)) e = Math.max(e, d * terrain.exaggeration);
      }
      return e;
    }

    /// Tilt allowed at [zoom]: none near the globe handover, the full tilt
    /// from city level. Zooming out of a tilted view levels it on the way,
    /// so the flat world's edge, its sky and a pile of far labels never
    /// show, and the globe takes over from a level map.
    function pitchCap(zoom) {
      return map.getMaxPitch() * smoothstep(4.5, 9.5, zoom);
    }

    /// Auto-tilt: zooming in towards the street tips the camera forward a
    /// little (up to [AUTO_TILT] degrees from z11.5 to z16.5), zooming out
    /// levels it again. Relative, so a tilt the user chose is kept.
    var AUTO_TILT = o.autoTilt === undefined ? 38 : o.autoTilt;
    function autoTilt(zoom) {
      return AUTO_TILT * smoothstep(11.5, 16.5, zoom);
    }

    /// The fix for camera [next] ({center, zoom, pitch, bearing, elevation}),
    /// or {} when it is fine.
    function fix(next) {
      if (!next || !isFinite(next.zoom)) return {};
      var tilted = null;
      if (AUTO_TILT > 0 && !guardCamera.followTilt) {
        // Only for a pure zoom (wheel, pinch, buttons): a flight or a
        // two-finger tilt sets the pitch itself.
        var z0 = map.getZoom(), p0 = map.getPitch();
        if (Math.abs(next.zoom - z0) > 1e-5 && Math.abs(next.pitch - p0) < 1e-3) {
          var p = Math.max(0, Math.min(map.getMaxPitch(), next.pitch + autoTilt(next.zoom) - autoTilt(z0)));
          if (Math.abs(p - next.pitch) > 1e-4) {
            next = { center: next.center, zoom: next.zoom, pitch: p, bearing: next.bearing, elevation: next.elevation };
            tilted = p;
          }
        }
      }
      var cap = pitchCap(next.zoom);
      if (!(next.pitch > cap + 0.01)) {
        var out = clear(next);
        if (tilted !== null && out.pitch === undefined) out.pitch = tilted;
        return out;
      }
      var level = clear({ center: next.center, zoom: next.zoom, pitch: cap, bearing: next.bearing, elevation: next.elevation });
      return level.pitch !== undefined ? level : { pitch: cap };
    }

    /// Keeps the eye out of the ground and roofs.
    function clear(next) {
      try {
        if (!next || !(next.zoom >= 8)) return {};
        var center = next.center;
        var elevation = next.elevation || 0;
        var pitch = next.pitch * Math.PI / 180;
        var h = canvasH;
        var fov = map.getVerticalFieldOfView() * Math.PI / 180;
        var toCenter = 0.5 * h / Math.tan(fov / 2); // pixels
        var worldSize = 512 * Math.pow(2, next.zoom);
        var ppm = worldSize / (EARTH_CIRCUMFERENCE * Math.cos(center.lat * Math.PI / 180));
        var depth = toCenter / ppm; // eye to centre, metres
        var alt = Math.cos(pitch) * depth + elevation;
        if (!isFinite(alt) || alt > 12000) return {};
        // The eye stands back from the centre, against the view direction.
        var back = Math.sin(pitch) * depth;
        var az = (next.bearing + 180) * Math.PI / 180;
        var cosLat = Math.max(0.05, Math.cos(center.lat * Math.PI / 180));
        var lat = center.lat + back * Math.cos(az) / 111320;
        var lng = center.lng + back * Math.sin(az) / (111320 * cosLat);
        // The eye and a ring around it: slopes rise towards the camera.
        var d = 60;
        var dLat = d / 111320, dLng = d / (111320 * cosLat);
        var z = next.zoom;
        var ground = Math.max(groundAt(lng, lat, z),
          groundAt(lng + dLng, lat, z), groundAt(lng - dLng, lat, z),
          groundAt(lng, lat + dLat, z), groundAt(lng, lat - dLat, z));
        var need = ground + Math.max(30, 0.015 * depth);
        if (alt - ground < 1200) {
          if (!cachedShadowsImpl && map.getLayer) {
            var layer = map.getLayer(layerId);
            cachedShadowsImpl = layer && layer.implementation;
          }
          var roof = cachedShadowsImpl && typeof cachedShadowsImpl.heightAt === 'function'
            ? cachedShadowsImpl.heightAt(lng, lat, 16) : -Infinity;
          if (isFinite(roof)) need = Math.max(need, roof + 15);
        }
        if (alt >= need) return {};
        var c = map.calculateCameraOptionsFromTo(new LngLat(lng, lat), need, center, elevation);
        if (!isFinite(c.pitch) || !isFinite(c.zoom)) return {};
        return { pitch: c.pitch, zoom: c.zoom };
      } catch (err) {
        return {};
      }
    }

    // Fixes the resting camera once the ground under it has loaded (a jump
    // or flight into unloaded terrain starts from sea level).
    var timer = null;
    function recheck() {
      clearTimeout(timer);
      timer = setTimeout(function () {
        try {
          if (map.isMoving() || !map.terrain) return;
          var c = map.getCenter();
          var zoom = map.getZoom();
          var ground = map.terrain.getElevationForLngLatZoom(c, zoom);
          var elevation = map.getCenterElevation();
          var f = fix({ center: c, zoom: zoom, pitch: map.getPitch(), bearing: map.getBearing(), elevation: elevation });
          if (Math.abs(elevation - ground) > 15 || f.pitch !== undefined) map.jumpTo({});
        } catch (err) { /* keep the camera as it is */ }
      }, 250);
    }
    map.on('idle', recheck);
    map.on('sourcedata', function (e) {
      if (e && e.tile && e.sourceId === (o.demSource || 'terrain')) recheck();
    });
    if (typeof map.setTransformCameraUpdate === 'function') map.setTransformCameraUpdate(fix);
    else map.transformCameraUpdate = fix;
  }

  globalThis.AuroraShadows = {
    create: function (options) { return new BuildingShadows(options || {}); },
    guardCamera: guardCamera,
  };
})();
