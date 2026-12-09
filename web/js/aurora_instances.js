// Aurora Globe: WebGL2 GPU Instancing (InstancedMesh) for repeating 3D objects
// (markers, campsites, and opt-in trees).
//
// All repeating 3D archetypes live in ONE static vertex+index GPU atlas buffer
// and all live world instances live in ONE contiguous per-instance GPU buffer
// (32 bytes/instance, vertexAttribDivisor = 1). Thousands of 3D markers or
// campsites render in a single gl.drawElementsInstanced() call (< 0.05 ms),
// lit by the live sun, receiving real-time building/mountain shadows, and
// emitting a warm glow at dusk/night.
//
// All coordinate projection, spatial deduplication, frustum culling, and
// Float32Array instance packing run off-thread in aurora_mesh_worker.js.
(function () {
  'use strict';

  var START = 13.8; // street/trail zoom where 3D instanced props fade in
  var FULL = 14.4;
  var REACH = 3200; // metres around the view centre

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

  // ------------------------------------------------ shared 3D mesh atlas
  // Packs all repeating archetypes into ONE static vertex buffer + ONE index
  // buffer. Vertex layout (7 floats = 28 B): pos(3), normal(3), emissive(1).
  function buildAtlas() {
    var verts = [];
    var indices = [];
    var archetypes = [];

    function pushTri(ax, ay, az, bx, by, bz, cx, cy, cz, emissive) {
      var ux = bx - ax, uy = by - ay, uz = bz - az;
      var vx = cx - ax, vy = cy - ay, vz = cz - az;
      var nx = uy * vz - uz * vy;
      var ny = uz * vx - ux * vz;
      var nz = ux * vy - uy * vx;
      var l = Math.hypot(nx, ny, nz) || 1;
      nx /= l; ny /= l; nz /= l;
      var base = verts.length / 7;
      verts.push(
        ax, ay, az, nx, ny, nz, emissive,
        bx, by, bz, nx, ny, nz, emissive,
        cx, cy, cz, nx, ny, nz, emissive
      );
      indices.push(base, base + 1, base + 2);
    }

    function pushQuad(ax, ay, az, bx, by, bz, cx, cy, cz, dx, dy, dz, emissive) {
      pushTri(ax, ay, az, bx, by, bz, cx, cy, cz, emissive);
      pushTri(ax, ay, az, cx, cy, cz, dx, dy, dz, emissive);
    }

    function pushRing(rIn, rOut, z, segs, emissive) {
      for (var i = 0; i < segs; i++) {
        var a0 = (i / segs) * Math.PI * 2;
        var a1 = ((i + 1) / segs) * Math.PI * 2;
        var c0 = Math.cos(a0), s0 = Math.sin(a0);
        var c1 = Math.cos(a1), s1 = Math.sin(a1);
        pushQuad(
          c0 * rIn, s0 * rIn, z,
          c0 * rOut, s0 * rOut, z,
          c1 * rOut, s1 * rOut, z,
          c1 * rIn, s1 * rIn, z,
          emissive
        );
      }
    }

    // Archetype 0: 3D Marker (faceted floating crystal pin + glowing ground ring)
    var i0 = indices.length;
    var segs = 8;
    var rMid = 2.1, zBot = 2.2, zMid = 7.2, zTop = 10.6;
    for (var m = 0; m < segs; m++) {
      var a0 = (m / segs) * Math.PI * 2;
      var a1 = ((m + 1) / segs) * Math.PI * 2;
      var x0 = Math.cos(a0) * rMid, y0 = Math.sin(a0) * rMid;
      var x1 = Math.cos(a1) * rMid, y1 = Math.sin(a1) * rMid;
      // Upper crown
      pushTri(x0, y0, zMid, x1, y1, zMid, 0, 0, zTop, 0.55);
      // Lower tapered pin
      pushTri(x1, y1, zMid, x0, y0, zMid, 0, 0, zBot, 0.3);
    }
    pushRing(1.5, 2.5, 0.14, 12, 0.9);
    archetypes.push({ name: 'marker', indexOffset: i0, indexCount: indices.length - i0 });

    // Archetype 1: 3D Campsite (architectural A-frame tent + warm lantern doorway + campfire)
    var i1 = indices.length;
    var hw = 1.75, hl = 2.35, th = 2.65;
    // Left and right sloped tent walls
    pushQuad(-hw, -hl, 0, -hw, hl, 0, 0, hl, th, 0, -hl, th, 0.06);
    pushQuad(hw, hl, 0, hw, -hl, 0, 0, -hl, th, 0, hl, th, 0.06);
    // Back gable
    pushTri(hw, -hl, 0, -hw, -hl, 0, 0, -hl, th, 0.04);
    // Front gable surround + warm glowing doorway (emissive = 1.0 at dusk/night)
    pushTri(-hw, hl, 0, -hw * 0.52, hl, 0, 0, hl, th, 0.06);
    pushTri(hw * 0.52, hl, 0, hw, hl, 0, 0, hl, th, 0.06);
    pushTri(-hw * 0.52, hl - 0.08, 0, hw * 0.52, hl - 0.08, 0, 0, hl - 0.08, th * 0.84, 1.0);
    // Tiny glowing campfire ember core in front of the tent
    var fx = 0, fy = hl + 2.1, fr = 0.55, fh = 0.6;
    for (var f = 0; f < 6; f++) {
      var fa0 = (f / 6) * Math.PI * 2, fa1 = ((f + 1) / 6) * Math.PI * 2;
      pushTri(
        fx + Math.cos(fa0) * fr, fy + Math.sin(fa0) * fr, 0.08,
        fx + Math.cos(fa1) * fr, fy + Math.sin(fa1) * fr, 0.08,
        fx, fy, fh,
        1.0
      );
    }
    archetypes.push({ name: 'campsite', indexOffset: i1, indexCount: indices.length - i1 });

    // Archetype 2: 3D Tree (clean low-poly conifer, kept OFF by default; opt-in via API)
    var i2 = indices.length;
    var trSegs = 6;
    for (var t = 0; t < trSegs; t++) {
      var ta0 = (t / trSegs) * Math.PI * 2, ta1 = ((t + 1) / trSegs) * Math.PI * 2;
      var tc0 = Math.cos(ta0), ts0 = Math.sin(ta0), tc1 = Math.cos(ta1), ts1 = Math.sin(ta1);
      // Trunk
      pushQuad(tc0 * 0.32, ts0 * 0.32, 0, tc1 * 0.32, ts1 * 0.32, 0, tc1 * 0.24, ts1 * 0.24, 2.2, tc0 * 0.24, ts0 * 0.24, 2.2, 0.0);
      // Lower & upper canopy cones
      pushTri(tc0 * 2.1, ts0 * 2.1, 1.8, tc1 * 2.1, ts1 * 2.1, 1.8, 0, 0, 6.2, 0.0);
      pushTri(tc0 * 1.45, ts0 * 1.45, 4.4, tc1 * 1.45, ts1 * 1.45, 4.4, 0, 0, 8.6, 0.0);
    }
    archetypes.push({ name: 'tree', indexOffset: i2, indexCount: indices.length - i2 });

    return {
      vertices: new Float32Array(verts),
      indices: new Uint16Array(indices),
      archetypes: archetypes,
    };
  }

  // ------------------------------------------------------------- shaders
  var VS = [
    '#version 300 es',
    'layout(location = 0) in vec3 a_pos;',
    'layout(location = 1) in vec3 a_normal;',
    'layout(location = 2) in float a_emissive;',
    'layout(location = 3) in vec4 i_pos_scale;', // (x, y, z, scale)
    'layout(location = 4) in vec4 i_color_yaw;', // (r, g, b, yaw)
    'uniform mat4 u_matrix;',
    'uniform mat4 u_shadow_mat;',
    'uniform vec4 u_shadow_xy;',
    'uniform float u_time;',
    'uniform float u_kind;',
    'out vec3 v_normal;',
    'out vec3 v_color;',
    'out float v_emissive;',
    'out vec4 v_shadow;',
    'out vec2 v_shadow_xy;',
    'void main() {',
    '  float yaw = i_color_yaw.w + (u_kind < 0.5 ? u_time * 0.55 : 0.0);',
    '  float c = cos(yaw), s = sin(yaw);',
    '  vec3 lp = a_pos * i_pos_scale.w;',
    // Subtle hover animation for floating 3D markers (above ground ring).
    '  if (u_kind < 0.5 && a_pos.z > 0.5) {',
    '    lp.z += sin(u_time * 2.2 + i_pos_scale.x * 0.04) * 0.45 * i_pos_scale.w;',
    '  }',
    '  vec3 rp = vec3(lp.x * c - lp.y * s, lp.x * s + lp.y * c, lp.z);',
    '  vec3 rn = vec3(a_normal.x * c - a_normal.y * s, a_normal.x * s + a_normal.y * c, a_normal.z);',
    '  vec3 wp = i_pos_scale.xyz + rp;',
    '  v_normal = normalize(rn);',
    '  v_color = i_color_yaw.rgb;',
    '  v_emissive = a_emissive;',
    '  v_shadow = u_shadow_mat * vec4(wp, 1.0);',
    '  v_shadow_xy = wp.xy * u_shadow_xy.x + u_shadow_xy.yz;',
    '  gl_Position = u_matrix * vec4(wp, 1.0);',
    '}',
  ].join('\n');

  var FS = [
    '#version 300 es',
    'precision highp float;',
    'precision highp sampler2DShadow;',
    'in vec3 v_normal;',
    'in vec3 v_color;',
    'in float v_emissive;',
    'in vec4 v_shadow;',
    'in vec2 v_shadow_xy;',
    'uniform sampler2DShadow u_shadow;',
    'uniform float u_shadow_strength;',
    'uniform vec2 u_shadow_fade;',
    'uniform vec3 u_sun;',
    'uniform float u_day;',
    'uniform float u_opacity;',
    'out vec4 o_color;',
    'void main() {',
    '  vec3 n = normalize(v_normal);',
    '  float ndl = max(dot(n, u_sun), 0.0);',
    '  float lit = 1.0;',
    '  if (u_shadow_strength > 0.001 && ndl > 0.01) {',
    '    vec3 sc = v_shadow.xyz / v_shadow.w * 0.5 + 0.5;',
    '    if (all(greaterThan(sc.xy, vec2(0.0))) && all(lessThan(sc.xy, vec2(1.0)))) {',
    '      float s = texture(u_shadow, vec3(sc.xy, sc.z - 0.0005));',
    '      float sf = (1.0 - smoothstep(u_shadow_fade.x, u_shadow_fade.y, length(v_shadow_xy))) * smoothstep(0.0, 0.12, u_sun.z);',
    '      lit = mix(1.0, s, sf * u_shadow_strength);',
    '    }',
    '  }',
    '  float hemi = 0.5 + 0.5 * n.z;',
    '  vec3 ambDay = mix(vec3(0.28, 0.30, 0.34), vec3(0.56, 0.64, 0.78), hemi);',
    '  vec3 ambNight = mix(vec3(0.05, 0.07, 0.12), vec3(0.11, 0.15, 0.24), hemi);',
    '  vec3 ambient = mix(ambNight, ambDay, u_day);',
    '  vec3 sunCol = vec3(1.0, 0.94, 0.84) * (0.72 * ndl * lit * u_day);',
    '  vec3 col = v_color * (ambient + sunCol);',
    '  if (v_emissive > 0.01) {',
    '    vec3 glow = mix(v_color * 1.35, vec3(1.0, 0.76, 0.36), 0.55);',
    '    float nightBoost = mix(1.0, 0.28, u_day);',
    '    col = mix(col, glow, clamp(v_emissive * nightBoost, 0.0, 1.0));',
    '  }',
    '  o_color = vec4(col, u_opacity);',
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
    ['u_matrix', 'u_shadow_mat', 'u_shadow_xy', 'u_time', 'u_kind', 'u_shadow',
      'u_shadow_strength', 'u_shadow_fade', 'u_sun', 'u_day',
      'u_opacity'].forEach(function (n) { u[n] = gl.getUniformLocation(p, n); });
    return { program: p, u: u };
  }

  function parseColorRgb(c, fallback) {
    if (typeof c === 'number' && isFinite(c)) return c & 0xffffff;
    if (typeof c === 'string') {
      var m = /^#?([0-9a-f]{6})$/i.exec(c.trim());
      if (m) return parseInt(m[1], 16);
    }
    return fallback;
  }

  var KIND_MAP = { marker: 0, campsite: 1, tree: 2 };
  var sharedMarkers = [];
  var sharedEnabled = { marker: true, campsite: true, tree: false };
  var activeLayers = [];

  // --------------------------------------------------------------- layer
  function InstancedLayer(options) {
    this.id = (options && options.id) || 'aurora-instances';
    this.type = 'custom';
    this.renderingMode = '3d';
    this.source = (options && options.source) || 'osm';
    this.sun = { azimuth: 180, elevation: 45 };
    this.t0 = performance.now();
    this.mesh = null; // { groups, total, origin, scale, hasTerrain }
    this.failed = false;
    this._moving = false;
    this._settleTimer = null;
    this._timer = null;
    this._job = null;
    this._tilesChanged = true;
    this._shadowLayer = null;
    this._modelMat = new Float64Array(16);
    this._mvpMat = new Float64Array(16);
    this._mvp32 = new Float32Array(16);
    this._toShadow = new Float64Array(16);
    this._shMat = new Float64Array(16);
    this._shMat32 = new Float32Array(16);
    this._shIdentity = new Float32Array([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]);
  }

  InstancedLayer.prototype._getShadows = function () {
    if (this._shadowLayer && this._shadowLayer.map === this.map) return this._shadowLayer;
    var map = this.map;
    if (!map || !map.getLayer) return null;
    var l = map.getLayer('aurora-shadows');
    this._shadowLayer = (l && l.implementation) || null;
    return this._shadowLayer;
  };

  InstancedLayer.prototype.onAdd = function (map, gl) {
    this.map = map;
    this.gl = gl;
    if (typeof WebGL2RenderingContext === 'undefined' || !(gl instanceof WebGL2RenderingContext)) {
      this.failed = true;
      return;
    }
    try {
      this.prog = compile(gl);
      var atlas = buildAtlas();
      this.archetypes = atlas.archetypes;
      this.meshVbo = gl.createBuffer();
      gl.bindBuffer(gl.ARRAY_BUFFER, this.meshVbo);
      gl.bufferData(gl.ARRAY_BUFFER, atlas.vertices, gl.STATIC_DRAW);
      this.meshEbo = gl.createBuffer();
      gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, this.meshEbo);
      gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, atlas.indices, gl.STATIC_DRAW);
      this.instanceVbo = gl.createBuffer();
      this.vao = gl.createVertexArray();
      gl.bindVertexArray(this.vao);
      gl.bindBuffer(gl.ARRAY_BUFFER, this.meshVbo);
      gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, this.meshEbo);
      gl.enableVertexAttribArray(0);
      gl.vertexAttribPointer(0, 3, gl.FLOAT, false, 28, 0);
      gl.enableVertexAttribArray(1);
      gl.vertexAttribPointer(1, 3, gl.FLOAT, false, 28, 12);
      gl.enableVertexAttribArray(2);
      gl.vertexAttribPointer(2, 1, gl.FLOAT, false, 28, 24);
      // Per-instance attributes (divisor = 1) bound to ONE instance GPU buffer.
      gl.bindBuffer(gl.ARRAY_BUFFER, this.instanceVbo);
      gl.bufferData(gl.ARRAY_BUFFER, 32, gl.DYNAMIC_DRAW);
      gl.enableVertexAttribArray(3);
      gl.vertexAttribPointer(3, 4, gl.FLOAT, false, 32, 0);
      gl.vertexAttribDivisor(3, 1);
      gl.enableVertexAttribArray(4);
      gl.vertexAttribPointer(4, 4, gl.FLOAT, false, 32, 16);
      gl.vertexAttribDivisor(4, 1);
      gl.bindVertexArray(null);
      gl.bindBuffer(gl.ARRAY_BUFFER, null);
      gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, null);

      // 1×1 depth-compare dummy texture for WebGL2 sampler2DShadow compliance.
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
      var prevVp = gl.getParameter(gl.VIEWPORT);
      var prevDm = gl.getParameter(gl.DEPTH_WRITEMASK);
      var prevSc = gl.isEnabled(gl.SCISSOR_TEST);
      var initFbo = gl.createFramebuffer();
      gl.bindFramebuffer(gl.FRAMEBUFFER, initFbo);
      gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.TEXTURE_2D, this.dummyShadow, 0);
      if (prevSc) gl.disable(gl.SCISSOR_TEST);
      gl.viewport(0, 0, 1, 1);
      gl.depthMask(true);
      gl.clearDepth(1);
      gl.clear(gl.DEPTH_BUFFER_BIT);
      gl.depthMask(prevDm);
      if (prevSc) gl.enable(gl.SCISSOR_TEST);
      gl.bindFramebuffer(gl.FRAMEBUFFER, prevFbo);
      gl.viewport(prevVp[0], prevVp[1], prevVp[2], prevVp[3]);
      gl.deleteFramebuffer(initFbo);
    } catch (e) {
      this.failed = true;
      return;
    }

    activeLayers.push(this);
    var self = this;
    this._onStyleLoad = function () { self._shadowLayer = null; };
    this._onMoveStart = function () {
      self._moving = true;
      if (self._settleTimer) { clearTimeout(self._settleTimer); self._settleTimer = null; }
    };
    this._onMoveEnd = function () {
      if (self._settleTimer) clearTimeout(self._settleTimer);
      self._settleTimer = setTimeout(function () {
        self._settleTimer = null;
        self._moving = false;
        self._schedule();
      }, 320);
    };
    this._onData = function (e) {
      if (e && e.tile && (e.sourceId === self.source || e.sourceId === 'terrain')) {
        self._tilesChanged = true;
        if (!self._moving) self._schedule();
      }
    };
    map.on('style.load', this._onStyleLoad);
    map.on('movestart', this._onMoveStart);
    map.on('move', this._onMoveStart);
    map.on('moveend', this._onMoveEnd);
    map.on('sourcedata', this._onData);
    this._schedule();
  };

  InstancedLayer.prototype.onRemove = function (map, gl) {
    var idx = activeLayers.indexOf(this);
    if (idx >= 0) activeLayers.splice(idx, 1);
    map.off('style.load', this._onStyleLoad);
    map.off('movestart', this._onMoveStart);
    map.off('move', this._onMoveStart);
    map.off('moveend', this._onMoveEnd);
    map.off('sourcedata', this._onData);
    clearTimeout(this._settleTimer);
    clearTimeout(this._timer);
    if (this._job) { this._job.cancelled = true; this._job = null; }
    if (this.vao) gl.deleteVertexArray(this.vao);
    if (this.meshVbo) gl.deleteBuffer(this.meshVbo);
    if (this.meshEbo) gl.deleteBuffer(this.meshEbo);
    if (this.instanceVbo) gl.deleteBuffer(this.instanceVbo);
    if (this.dummyShadow) gl.deleteTexture(this.dummyShadow);
    if (this.prog) gl.deleteProgram(this.prog.program);
    this.mesh = null;
    this._shadowLayer = null;
    this.gl = null;
  };

  InstancedLayer.prototype.setSun = function (azimuth, elevation) {
    this.sun = { azimuth: azimuth, elevation: elevation };
  };

  InstancedLayer.prototype._schedule = function (immediate) {
    if (this.failed || !this.map) return;
    if (this._timer) {
      if (!immediate) return;
      clearTimeout(this._timer);
      this._timer = null;
    }
    if (this._moving && !immediate) return;
    var self = this;
    var wait = immediate ? 0 : Math.max(80, 650 - (Date.now() - (this._built || 0)));
    this._timer = setTimeout(function () {
      self._timer = null;
      if (!immediate && (self._moving || (self.map && self.map.isMoving && self.map.isMoving()))) return;
      self._rebuild();
    }, wait);
  };

  InstancedLayer.prototype._rebuild = function () {
    var map = this.map, gl = this.gl;
    if (!map || !gl || this.failed) return;
    var zoom = map.getZoom();
    var hasCustom = sharedEnabled.marker && sharedMarkers.length > 0;
    if (zoom < START - 0.3 && !hasCustom) {
      this.mesh = null;
      this._built = Date.now();
      return;
    }
    var center = map.getCenter();
    var origin = maplibregl.MercatorCoordinate.fromLngLat(center, 0);
    var scale = origin.meterInMercatorCoordinateUnits();
    var ox = origin.x, oy = origin.y;

    if (this.mesh && !this._tilesChanged && this._builtOrigin) {
      var dist = Math.hypot((ox - this._builtOrigin[0]) / scale, (oy - this._builtOrigin[1]) / scale);
      if (dist < REACH * 0.25 && Math.abs(zoom - (this._builtZoom || 0)) < 1.2) return;
    }

    if (this._job) this._job.cancelled = true;
    this._built = Date.now();
    this._tilesChanged = false;
    var job = { cancelled: false };
    this._job = job;
    var self = this;

    var terrain = map.terrain;
    var hasTerrain = !!(terrain && terrain.exaggeration > 0);
    var LngLat = maplibregl.LngLat;
    function elevAt(lng, lat) {
      if (!hasTerrain) return 0;
      var e = terrain.getElevationForLngLatZoom(new LngLat(lng, lat), zoom);
      return isFinite(e) ? e : 0;
    }

    var viewBox = { x0: -REACH, x1: REACH, y0: -REACH, y1: REACH };
    try {
      var b = map.getBounds();
      if (b) {
        var nw = maplibregl.MercatorCoordinate.fromLngLat(b.getNorthWest(), 0);
        var se = maplibregl.MercatorCoordinate.fromLngLat(b.getSouthEast(), 0);
        var vx0 = Math.min((nw.x - ox) / scale, (se.x - ox) / scale);
        var vx1 = Math.max((nw.x - ox) / scale, (se.x - ox) / scale);
        var vy0 = Math.min((nw.y - oy) / scale, (se.y - oy) / scale);
        var vy1 = Math.max((nw.y - oy) / scale, (se.y - oy) / scale);
        if (isFinite(vx0) && isFinite(vy0) && (vx1 - vx0) < REACH * 12) {
          viewBox = {
            x0: Math.max(-REACH, vx0 - 200), x1: Math.min(REACH, vx1 + 200),
            y0: Math.max(-REACH, vy0 - 200), y1: Math.min(REACH, vy1 + 200),
          };
        }
      }
    } catch (e) { /* full REACH */ }

    var raw = [];
    // 1. Custom 3D markers (žymekliai) pushed via AuroraInstances.setMarkers().
    if (sharedEnabled.marker && sharedMarkers.length) {
      for (var mi = 0; mi < sharedMarkers.length; mi++) {
        var mk = sharedMarkers[mi];
        if (!mk || !isFinite(mk.lng) || !isFinite(mk.lat)) continue;
        var kind = KIND_MAP[mk.type] !== undefined ? KIND_MAP[mk.type] : 0;
        var col = parseColorRgb(mk.color, 0xffc65c);
        var sz = isFinite(mk.scale) ? mk.scale : 1.0;
        var yaw = isFinite(mk.yaw) ? mk.yaw : NaN;
        raw.push(mk.lng, mk.lat, elevAt(mk.lng, mk.lat), sz, kind, col, yaw);
      }
    }
    // 2. Real campsites & mountain shelters from OpenFreeMap `poi` tiles.
    if (sharedEnabled.campsite && zoom >= START - 0.3) {
      var pois = [];
      try {
        pois = map.querySourceFeatures(this.source, { sourceLayer: 'poi' });
      } catch (e) { pois = []; }
      for (var pi = 0; pi < pois.length; pi++) {
        var f = pois[pi];
        var g = f && f.geometry;
        if (!g || g.type !== 'Point' || !g.coordinates) continue;
        var props = f.properties || {};
        var cls = props.class;
        var sub = props.subclass;
        var isCamp = cls === 'campsite' || sub === 'camp_site' || sub === 'caravan_site' ||
          sub === 'alpine_hut' || sub === 'wilderness_hut';
        if (!isCamp) continue;
        var lng = g.coordinates[0], lat = g.coordinates[1];
        if (!isFinite(lng) || !isFinite(lat)) continue;
        // Warm terracotta/ochre expedition tent palette.
        var tint = (sub === 'alpine_hut' || sub === 'wilderness_hut') ? 0xd99b56 : 0xe07b42;
        raw.push(lng, lat, elevAt(lng, lat), 1.15, 1, tint, NaN);
      }
    }

    if (!raw.length) {
      this._job = null;
      this._builtOrigin = [ox, oy];
      this._builtZoom = zoom;
      this.mesh = null;
      return;
    }

    var rawBuf = new Float64Array(raw);
    function commit(instances, groups, total) {
      if (job.cancelled || self.failed || !self.gl) return;
      self._job = null;
      self._builtOrigin = [ox, oy];
      self._builtZoom = zoom;
      if (!total) { self.mesh = null; return; }
      gl.bindBuffer(gl.ARRAY_BUFFER, self.instanceVbo);
      gl.bufferData(gl.ARRAY_BUFFER, instances, gl.DYNAMIC_DRAW);
      gl.bindBuffer(gl.ARRAY_BUFFER, null);
      self.mesh = {
        groups: groups, total: total,
        origin: [ox, oy], scale: scale, hasTerrain: hasTerrain,
      };
      map.triggerRepaint();
    }

    var worker = globalThis.AuroraMeshWorker;
    if (worker && worker.available && worker.available()) {
      worker.run('instances', {
        ox: ox, oy: oy, scale: scale, viewBox: viewBox, raw: rawBuf,
      }, [rawBuf.buffer]).then(function (res) {
        commit(res.instances, res.groups, res.total);
      }, function () {
        if (self._job === job) self._job = null;
      });
    } else {
      // Main-thread fallback when Web Workers are unavailable.
      var buckets = [[], [], []];
      for (var ri = 0; ri < rawBuf.length; ri += 7) {
        var x = ((rawBuf[ri] + 180) / 360 - ox) / scale;
        var sn = Math.sin(rawBuf[ri + 1] * Math.PI / 180);
        var y = (0.5 - Math.log((1 + sn) / (1 - sn)) / (4 * Math.PI) - oy) / scale;
        if (x < viewBox.x0 || x > viewBox.x1 || y < viewBox.y0 || y > viewBox.y1) continue;
        var k = rawBuf[ri + 4] | 0;
        var rgb = rawBuf[ri + 5] | 0;
        var yw = isFinite(rawBuf[ri + 6]) ? rawBuf[ri + 6] : 0;
        buckets[k].push(x, y, rawBuf[ri + 2], rawBuf[ri + 3],
          ((rgb >> 16) & 255) / 255, ((rgb >> 8) & 255) / 255, (rgb & 255) / 255, yw);
      }
      var tot = (buckets[0].length + buckets[1].length + buckets[2].length) / 8;
      var buf = new Float32Array(tot * 8);
      var grps = [[0, 0], [0, 0], [0, 0]];
      var off = 0;
      for (var bk = 0; bk < 3; bk++) {
        var n = buckets[bk].length / 8;
        grps[bk] = [off, n];
        if (n > 0) { buf.set(buckets[bk], off * 8); off += n; }
      }
      commit(buf, grps, tot);
    }
  };

  InstancedLayer.prototype.render = function (gl, args) {
    if (this.failed) return;
    var m = this.mesh;
    if (!m || !m.total) return;
    var pd = args && args.defaultProjectionData;
    if (pd && pd.projectionTransition > 0.001) return;
    var mvp = pd ? pd.mainMatrix : args;
    if (!mvp) return;
    var zoom = this.map.getZoom();
    var hasMarkers = m.groups[0] && m.groups[0][1] > 0;
    var opacity = hasMarkers ? 1.0 : smoothstep(START, FULL, zoom);
    if (opacity < 0.01) return;

    var s = m.scale;
    var model = this._modelMat;
    model[0] = s; model[1] = 0; model[2] = 0; model[3] = 0;
    model[4] = 0; model[5] = s; model[6] = 0; model[7] = 0;
    model[8] = 0; model[9] = 0; model[10] = s; model[11] = 0;
    model[12] = m.origin[0]; model[13] = m.origin[1]; model[14] = 0; model[15] = 1;
    mulInto(this._mvpMat, mvp, model);
    this._mvp32.set(this._mvpMat);

    var az = this.sun.azimuth * Math.PI / 180;
    var el = this.sun.elevation * Math.PI / 180;
    var day = smoothstep(-6, 8, this.sun.elevation);
    var p = this.prog;
    gl.useProgram(p.program);
    gl.uniformMatrix4fv(p.u.u_matrix, false, this._mvp32);
    gl.uniform1f(p.u.u_time, ((performance.now() - this.t0) / 1000) % 3600);
    gl.uniform3f(p.u.u_sun, Math.sin(az) * Math.cos(el), -Math.cos(az) * Math.cos(el), Math.sin(el));
    gl.uniform1f(p.u.u_day, day);
    gl.uniform1f(p.u.u_opacity, opacity);

    var shLayer = this._getShadows();
    var sh = shLayer && shLayer.shadowState ? shLayer.shadowState() : null;
    gl.activeTexture(gl.TEXTURE0);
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
      gl.uniform2f(p.u.u_shadow_fade, sh.radius * 0.7, sh.radius * 0.95);
    } else {
      gl.bindTexture(gl.TEXTURE_2D, this.dummyShadow);
      gl.uniformMatrix4fv(p.u.u_shadow_mat, false, this._shIdentity);
      gl.uniform4f(p.u.u_shadow_xy, 1, 0, 0, 0);
      gl.uniform1f(p.u.u_shadow_strength, 0);
      gl.uniform2f(p.u.u_shadow_fade, 1000, 1400);
    }
    gl.uniform1i(p.u.u_shadow, 0);

    gl.enable(gl.DEPTH_TEST);
    gl.depthFunc(gl.LEQUAL);
    gl.depthMask(true);
    gl.disable(gl.CULL_FACE);
    gl.enable(gl.BLEND);
    gl.blendEquation(gl.FUNC_ADD);
    gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);
    gl.bindVertexArray(this.vao);
    gl.bindBuffer(gl.ARRAY_BUFFER, this.instanceVbo);

    for (var gIdx = 0; gIdx < 3; gIdx++) {
      var grp = m.groups[gIdx];
      if (!grp || !grp[1]) continue;
      if (gIdx > 0 && zoom < START) continue;
      var arch = this.archetypes[gIdx];
      var byteOff = grp[0] * 32;
      gl.vertexAttribPointer(3, 4, gl.FLOAT, false, 32, byteOff);
      gl.vertexAttribPointer(4, 4, gl.FLOAT, false, 32, byteOff + 16);
      gl.uniform1f(p.u.u_kind, gIdx);
      gl.drawElementsInstanced(gl.TRIANGLES, arch.indexCount, gl.UNSIGNED_SHORT, arch.indexOffset * 2, grp[1]);
    }

    gl.bindVertexArray(null);
    gl.bindBuffer(gl.ARRAY_BUFFER, null);
    gl.bindTexture(gl.TEXTURE_2D, null);
    if (hasMarkers && !document.hidden && !(this.map.isMoving && this.map.isMoving())) {
      this.map.triggerRepaint();
    }
  };

  ['render', '_rebuild'].forEach(function (name) {
    var fn = InstancedLayer.prototype[name];
    InstancedLayer.prototype[name] = function () {
      if (this.failed) return;
      try {
        return fn.apply(this, arguments);
      } catch (e) {
        this.failed = true;
        if (globalThis.console) console.warn('Aurora instances off:', e && e.message);
      }
    };
  });

  function refreshAll(immediate) {
    for (var i = 0; i < activeLayers.length; i++) {
      activeLayers[i]._tilesChanged = true;
      activeLayers[i]._schedule(immediate);
    }
  }

  globalThis.AuroraInstances = {
    create: function (options) { return new InstancedLayer(options || {}); },
    /// Replaces custom 3D markers [{lng, lat, color?, scale?, type?, yaw?}].
    setMarkers: function (list) {
      sharedMarkers = Array.isArray(list) ? list.slice() : [];
      refreshAll(true);
    },
    setCategoryEnabled: function (name, enabled) {
      if (name in sharedEnabled) {
        sharedEnabled[name] = !!enabled;
        refreshAll(true);
      }
    },
    stats: function () {
      var l = activeLayers[activeLayers.length - 1];
      return {
        total: (l && l.mesh && l.mesh.total) || 0,
        groups: (l && l.mesh && l.mesh.groups) || [[0, 0], [0, 0], [0, 0]],
        workerActive: !!(globalThis.AuroraMeshWorker && AuroraMeshWorker.available()),
      };
    },
  };
})();
