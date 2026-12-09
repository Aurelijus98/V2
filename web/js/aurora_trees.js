// Aurora Globe: low-poly 3D trees at street level (web).
//
// Trees stand where OpenStreetMap has woods and parks (OpenFreeMap
// `landcover` wood / park grass, `landuse` park and cemetery), on a
// jittered lattice fixed to the world, so a rebuild puts the same trees in
// the same places. They keep off buildings, roads, paths, pitches and
// water, and thin out with distance. The shadow layer (aurora_shadows.js)
// builds them with its building pass and draws them instanced (WebGL2), lit
// by the app's sun, casting and receiving shadows through its shadow map.
(function () {
  'use strict';

  var CELL = 4; // metres per cell of the free-ground grid
  var LATTICE = 5; // metres between lattice points (about)

  function smoothstep(a, b, x) {
    var t = Math.min(1, Math.max(0, (x - a) / (b - a)));
    return t * t * (3 - 2 * t);
  }

  function hash(ix, iy, seed) {
    var h = Math.imul(ix | 0, 0x27d4eb2d) ^ Math.imul(iy | 0, 0x165667b1) ^ Math.imul(seed, 0x9e3779b1);
    h = Math.imul(h ^ (h >>> 15), 0x85ebca6b);
    h = Math.imul(h ^ (h >>> 13), 0xc2b2ae35);
    h ^= h >>> 16;
    return (h >>> 0) / 4294967296;
  }

  // Full road widths in metres (OpenMapTiles transportation classes).
  var WIDTH = {
    motorway: 22, trunk: 18, primary: 15, secondary: 13, tertiary: 11,
    minor: 9, service: 6, busway: 9, raceway: 10, track: 4, path: 3,
    rail: 7, transit: 6,
  };

  // ------------------------------------------------------------ placement

  /// A placement job run in slices: step(deadline) returns true when done,
  /// then `result` holds {broad, conifer} instance arrays
  /// (x, y, z, height, rotation, variety per tree; metres around the
  /// origin, x east, y south, z above sea level).
  function scatter(o) {
    var map = o.map, source = o.source;
    var R = o.R, ox = o.ox, oy = o.oy, scale = o.scale;
    var n = Math.ceil(2 * R / CELL);
    var zone = new Uint8Array(n * n); // 0 nothing, 1 park, 2 wood
    var roofs = o.roofs;

    function mx(lng) { return ((lng + 180) / 360 - ox) / scale; }
    function my(lat) {
      var s = Math.sin(lat * Math.PI / 180);
      return (0.5 - Math.log((1 + s) / (1 - s)) / (4 * Math.PI) - oy) / scale;
    }
    function query(layer, filter) {
      try {
        return map.querySourceFeatures(source, filter ? { sourceLayer: layer, filter: filter } : { sourceLayer: layer });
      } catch (e) {
        return [];
      }
    }

    /// Fills a polygon (rings of [lng, lat]) into the grid: value 0 clears.
    function fill(polygon, value) {
      var edges = [];
      var miny = Infinity, maxy = -Infinity, minx = Infinity, maxx = -Infinity;
      for (var r = 0; r < polygon.length; r++) {
        var ring = polygon[r];
        if (!ring || ring.length < 4) continue;
        var px = mx(ring[0][0]), py = my(ring[0][1]);
        for (var i = 1; i < ring.length; i++) {
          var qx = mx(ring[i][0]), qy = my(ring[i][1]);
          if (py !== qy) edges.push(px, py, qx, qy);
          if (qy < miny) miny = qy; if (qy > maxy) maxy = qy;
          if (qx < minx) minx = qx; if (qx > maxx) maxx = qx;
          px = qx; py = qy;
        }
      }
      if (!edges.length || maxx < -R || minx > R || maxy < -R || miny > R) return;
      var j0 = Math.max(0, Math.floor((miny + R) / CELL));
      var j1 = Math.min(n - 1, Math.floor((maxy + R) / CELL));
      if (j1 < j0) return;
      // Edges bucketed by the rows they cross.
      var rows = new Array(j1 - j0 + 1);
      for (var e = 0; e < edges.length; e += 4) {
        var ya = edges[e + 1], yb = edges[e + 3];
        var lo = Math.max(j0, Math.ceil((Math.min(ya, yb) + R) / CELL - 0.5));
        var hi = Math.min(j1, Math.floor((Math.max(ya, yb) + R) / CELL - 0.5));
        for (var j = lo; j <= hi; j++) (rows[j - j0] || (rows[j - j0] = [])).push(e);
      }
      var xs = [];
      for (var jj = j0; jj <= j1; jj++) {
        var bucket = rows[jj - j0];
        if (!bucket) continue;
        var cy = (jj + 0.5) * CELL - R;
        xs.length = 0;
        for (var b = 0; b < bucket.length; b++) {
          var k = bucket[b];
          var y0 = edges[k + 1], y1 = edges[k + 3];
          if ((y0 > cy) !== (y1 > cy)) {
            xs.push(edges[k] + (cy - y0) * (edges[k + 2] - edges[k]) / (y1 - y0));
          }
        }
        if (xs.length < 2) continue;
        xs.sort(function (a, c) { return a - c; });
        var row = jj * n;
        for (var s = 0; s + 1 < xs.length; s += 2) {
          var i0 = Math.max(0, Math.ceil((xs[s] + R) / CELL - 0.5));
          var i1 = Math.min(n - 1, Math.floor((xs[s + 1] + R) / CELL - 0.5));
          for (var ii = i0; ii <= i1; ii++) {
            if (value === 0) zone[row + ii] = 0;
            else if (zone[row + ii] < value) zone[row + ii] = value;
          }
        }
      }
    }

    function polygons(feature) {
      var g = feature.geometry;
      if (!g) return [];
      return g.type === 'Polygon' ? [g.coordinates] : g.type === 'MultiPolygon' ? g.coordinates : [];
    }

    /// Clears the grid within [half] metres of a line.
    function clearLine(coords, half) {
      var r = Math.ceil(half / CELL);
      var px = mx(coords[0][0]), py = my(coords[0][1]);
      for (var i = 1; i < coords.length; i++) {
        var qx = mx(coords[i][0]), qy = my(coords[i][1]);
        if (Math.max(px, qx) > -R - half && Math.min(px, qx) < R + half &&
            Math.max(py, qy) > -R - half && Math.min(py, qy) < R + half) {
          var len = Math.hypot(qx - px, qy - py);
          var steps = Math.max(1, Math.ceil(len / (CELL * 0.5)));
          for (var t = 0; t <= steps; t++) {
            var x = px + (qx - px) * t / steps, y = py + (qy - py) * t / steps;
            var ci = Math.floor((x + R) / CELL), cj = Math.floor((y + R) / CELL);
            for (var dj = -r; dj <= r; dj++) {
              var j = cj + dj;
              if (j < 0 || j >= n) continue;
              for (var di = -r; di <= r; di++) {
                var ii = ci + di;
                if (ii < 0 || ii >= n) continue;
                var dx = (ii + 0.5) * CELL - R - x, dy = (j + 0.5) * CELL - R - y;
                if (dx * dx + dy * dy <= half * half) zone[j * n + ii] = 0;
              }
            }
          }
        }
        px = qx; py = qy;
      }
    }

    function lines(feature) {
      var g = feature.geometry;
      if (!g) return [];
      return g.type === 'LineString' ? [g.coordinates] : g.type === 'MultiLineString' ? g.coordinates : [];
    }

    // Run each querySourceFeatures call inside its own slice step so 7 vector
    // tile scans never execute synchronously in one 60+ ms burst.
    var stages = [];
    var work = [];
    function queueFills(layer, filter, value) {
      stages.push(function () {
        var features = query(layer, filter);
        for (var fi = 0; fi < features.length; fi++) {
          (function (f) {
            work.push(function () {
              var p = polygons(f);
              for (var i = 0; i < p.length; i++) fill(p[i], value);
            });
          })(features[fi]);
        }
      });
    }

    // 1. Where trees grow.
    queueFills('landcover', ['==', ['get', 'class'], 'wood'], 2);
    queueFills('landcover', ['all', ['==', ['get', 'class'], 'grass'],
      ['in', ['get', 'subclass'], ['literal', ['park', 'garden', 'village_green', 'recreation_ground', 'cemetery']]]], 1);
    queueFills('landuse', ['in', ['get', 'class'], ['literal', ['park', 'cemetery']]], 1);
    // 2. Where they do not.
    queueFills('landuse', ['in', ['get', 'class'], ['literal', ['pitch', 'stadium', 'playground', 'track', 'railway']]], 0);
    queueFills('water', null, 0);
    stages.push(function () {
      var features = query('waterway');
      for (var fi = 0; fi < features.length; fi++) {
        (function (f) {
          work.push(function () {
            var ls = lines(f);
            for (var i = 0; i < ls.length; i++) clearLine(ls[i], 4);
          });
        })(features[fi]);
      }
    });
    stages.push(function () {
      var features = query('transportation');
      for (var fi = 0; fi < features.length; fi++) {
        var f = features[fi];
        var p = f.properties || {};
        if (p.brunnel === 'tunnel' || p.class === 'ferry') continue;
        var half = (WIDTH[p.class] || 6) / 2 + 2; // crowns keep clear too
        (function (feat, h) {
          work.push(function () {
            var ls = lines(feat);
            for (var i = 0; i < ls.length; i++) clearLine(ls[i], h);
          });
        })(f, half);
      }
    });

    // 3. The lattice: a power-of-two step in Mercator units, so the points
    // do not move when the origin does.
    var k = Math.round(Math.log2(1 / (LATTICE * scale)));
    var step = Math.pow(2, -k);
    var stepM = step / scale;
    var ix0 = Math.floor((ox - R * scale) / step), ix1 = Math.ceil((ox + R * scale) / step);
    var iy0 = Math.floor((oy - R * scale) / step), iy1 = Math.ceil((oy + R * scale) / step);
    var near = o.near || 180;
    var found = [];
    function roofAt(x, y) {
      if (!roofs) return false;
      var i = Math.floor((x + R) / roofs.cell), j = Math.floor((y + R) / roofs.cell);
      if (i < 0 || j < 0 || i >= roofs.n || j >= roofs.n) return false;
      return roofs.data[j * roofs.n + i] > -Infinity;
    }
    var iyRow = iy0;

    var job = { result: null };
    var stageIdx = 0;
    var next = 0;
    job.step = function (deadline) {
      while (stageIdx < stages.length) {
        stages[stageIdx++]();
        while (next < work.length) {
          work[next++]();
          if (performance.now() > deadline) return false;
        }
        if (performance.now() > deadline) return false;
      }
      while (next < work.length) {
        work[next++]();
        if (performance.now() > deadline) return false;
      }
      while (iyRow <= iy1) {
        var iy = iyRow++;
        for (var ix = ix0; ix <= ix1; ix++) {
          var x = ((ix + 0.15 + 0.7 * hash(ix, iy, 1)) * step - ox) / scale;
          var y = ((iy + 0.15 + 0.7 * hash(ix, iy, 2)) * step - oy) / scale;
          var d = Math.hypot(x, y);
          if (d > R * 0.97) continue;
          var gi = Math.floor((x + R) / CELL), gj = Math.floor((y + R) / CELL);
          if (gi < 0 || gj < 0 || gi >= n || gj >= n) continue;
          var kind = zone[gj * n + gi];
          if (!kind) continue;
          var spacing = kind === 2 ? 6.5 : 12;
          var p = (stepM / spacing) * (stepM / spacing) * Math.min(1, (near / Math.max(d, 1)) * (near / Math.max(d, 1)));
          if (hash(ix, iy, 3) >= p) continue;
          // Crowns keep clear of walls (footprints are stamped by cell).
          if (roofAt(x, y) || roofAt(x + 5, y) || roofAt(x - 5, y) || roofAt(x, y + 5) ||
              roofAt(x, y - 5) || roofAt(x + 4, y + 4) || roofAt(x - 4, y - 4) ||
              roofAt(x + 4, y - 4) || roofAt(x - 4, y + 4)) continue;
          var conifer = hash(ix, iy, 4) < (kind === 2 ? 0.45 : 0.12);
          var h = kind === 2 ? 11 + 8 * hash(ix, iy, 5) : 8 + 6 * hash(ix, iy, 5);
          if (d > near) h *= 1 + 0.2 * Math.min(1, (d - near) / (2 * near)); // sparser, so fuller
          found.push(d, conifer ? 1 : 0, x, y, o.groundAt(x, y) - 0.3, h,
            hash(ix, iy, 6) * Math.PI * 2, hash(ix, iy, 7));
        }
        if (performance.now() > deadline) return false;
      }
      job.result = pack(found, o.max || 8000);
      return true;
    };
    return job;
  }

  /// Nearest [max] trees, split by kind.
  function pack(found, max) {
    var count = found.length / 8;
    var order = new Array(count);
    for (var i = 0; i < count; i++) order[i] = i;
    if (count > max) {
      order.sort(function (a, b) { return found[a * 8] - found[b * 8]; });
      order.length = max;
    }
    var nb = 0, nc = 0;
    order.forEach(function (t) { if (found[t * 8 + 1]) nc++; else nb++; });
    var broad = new Float32Array(nb * 6), conifer = new Float32Array(nc * 6);
    var bi = 0, ci = 0;
    order.forEach(function (t) {
      var dst = found[t * 8 + 1] ? conifer : broad;
      var at = found[t * 8 + 1] ? (ci++) * 6 : (bi++) * 6;
      for (var c = 0; c < 6; c++) dst[at + c] = found[t * 8 + 2 + c];
    });
    return { broad: broad, conifer: conifer };
  }

  // ------------------------------------------------------------- meshes
  // Unit tree (height 1), flat-shaded: x, y, z, normal, part (0 trunk, 1 leaves).

  function Builder() { this.data = []; }
  Builder.prototype.tri = function (a, b, c, part, centre) {
    var ux = b[0] - a[0], uy = b[1] - a[1], uz = b[2] - a[2];
    var vx = c[0] - a[0], vy = c[1] - a[1], vz = c[2] - a[2];
    var nx = uy * vz - uz * vy, ny = uz * vx - ux * vz, nz = ux * vy - uy * vx;
    var len = Math.hypot(nx, ny, nz) || 1;
    nx /= len; ny /= len; nz /= len;
    var gx = (a[0] + b[0] + c[0]) / 3 - centre[0];
    var gy = (a[1] + b[1] + c[1]) / 3 - centre[1];
    var gz = (a[2] + b[2] + c[2]) / 3 - centre[2];
    if (nx * gx + ny * gy + nz * gz < 0) { nx = -nx; ny = -ny; nz = -nz; }
    [a, b, c].forEach(function (p) { this.data.push(p[0], p[1], p[2], nx, ny, nz, part); }, this);
  };
  Builder.prototype.trunk = function (radius, top) {
    var sides = 5;
    var centre = [0, 0, top / 2];
    for (var i = 0; i < sides; i++) {
      var a = 2 * Math.PI * i / sides, b = 2 * Math.PI * (i + 1) / sides;
      var p0 = [radius * Math.cos(a), radius * Math.sin(a), 0];
      var p1 = [radius * Math.cos(b), radius * Math.sin(b), 0];
      var p2 = [p1[0], p1[1], top], p3 = [p0[0], p0[1], top];
      this.tri(p0, p1, p2, 0, centre);
      this.tri(p0, p2, p3, 0, centre);
    }
  };
  Builder.prototype.cone = function (z0, radius, z1, sides, twist) {
    var centre = [0, 0, z0 + (z1 - z0) / 4];
    var apex = [0, 0, z1], bottom = [0, 0, z0];
    for (var i = 0; i < sides; i++) {
      var a = 2 * Math.PI * (i + twist) / sides, b = 2 * Math.PI * (i + 1 + twist) / sides;
      var p0 = [radius * Math.cos(a), radius * Math.sin(a), z0];
      var p1 = [radius * Math.cos(b), radius * Math.sin(b), z0];
      this.tri(p0, p1, apex, 1, centre);
      this.tri(bottom, p1, p0, 1, centre);
    }
  };
  Builder.prototype.blob = function (cx, cy, cz, rx, rz, seed) {
    // Icosphere, one subdivision, a little lumpy.
    var t = (1 + Math.sqrt(5)) / 2;
    var v = [[-1, t, 0], [1, t, 0], [-1, -t, 0], [1, -t, 0], [0, -1, t], [0, 1, t],
      [0, -1, -t], [0, 1, -t], [t, 0, -1], [t, 0, 1], [-t, 0, -1], [-t, 0, 1]];
    var f = [[0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11], [1, 5, 9], [5, 11, 4],
      [11, 10, 2], [10, 7, 6], [7, 1, 8], [3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9],
      [4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1]];
    v = v.map(function (p) { var l = Math.hypot(p[0], p[1], p[2]); return [p[0] / l, p[1] / l, p[2] / l]; });
    var mid = {};
    function middle(a, b) {
      var key = a < b ? a + ':' + b : b + ':' + a;
      if (mid[key] === undefined) {
        var p = [(v[a][0] + v[b][0]) / 2, (v[a][1] + v[b][1]) / 2, (v[a][2] + v[b][2]) / 2];
        var l = Math.hypot(p[0], p[1], p[2]);
        v.push([p[0] / l, p[1] / l, p[2] / l]);
        mid[key] = v.length - 1;
      }
      return mid[key];
    }
    var faces = [];
    f.forEach(function (tri) {
      var a = middle(tri[0], tri[1]), b = middle(tri[1], tri[2]), c = middle(tri[2], tri[0]);
      faces.push([tri[0], a, c], [tri[1], b, a], [tri[2], c, b], [a, b, c]);
    });
    var centre = [cx, cy, cz];
    var p = v.map(function (q, i) {
      var k = 1 + 0.16 * (hash(i, seed, 9) - 0.5);
      return [cx + q[0] * rx * k, cy + q[1] * rx * k, cz + q[2] * rz * k];
    });
    faces.forEach(function (tri) { this.tri(p[tri[0]], p[tri[1]], p[tri[2]], 1, centre); }, this);
  };

  function broadleaf() {
    var b = new Builder();
    b.trunk(0.035, 0.45);
    b.blob(0, 0, 0.64, 0.33, 0.33, 1);
    b.blob(0.12, 0.06, 0.5, 0.2, 0.18, 2);
    b.blob(-0.1, -0.08, 0.52, 0.19, 0.17, 3);
    return new Float32Array(b.data);
  }

  function conifer() {
    var b = new Builder();
    b.trunk(0.03, 0.3);
    b.cone(0.16, 0.25, 0.66, 7, 0);
    b.cone(0.4, 0.19, 0.86, 7, 0.5);
    b.cone(0.62, 0.12, 1.0, 7, 0.25);
    return new Float32Array(b.data);
  }

  // ------------------------------------------------------------ shaders
  var COMMON =
    '#version 300 es\n' +
    'in vec3 a_pos;\n' +
    'in vec3 a_normal;\n' +
    'in float a_part;\n' +
    'in vec4 a_inst;\n' + // x, y, z (metres), height
    'in vec2 a_var;\n' + // rotation, variety
    'uniform float u_grow;\n' +
    'uniform vec2 u_fade;\n' +
    'uniform vec2 u_offset;\n' + // tree frame → shadow frame
    'vec3 tree(out vec3 n) {\n' +
    '  float g = u_grow * (1.0 - smoothstep(u_fade.x, u_fade.y, length(a_inst.xy)));\n' +
    '  float h = max(a_inst.w * g, 1e-3);\n' +
    '  float w = h * (0.85 + 0.3 * fract(a_var.y * 13.7));\n' +
    '  float c = cos(a_var.x), s = sin(a_var.x);\n' +
    '  vec2 p = vec2(c * a_pos.x - s * a_pos.y, s * a_pos.x + c * a_pos.y);\n' +
    '  vec2 q = vec2(c * a_normal.x - s * a_normal.y, s * a_normal.x + c * a_normal.y);\n' +
    '  n = normalize(vec3(q / w, a_normal.z / h));\n' +
    '  return a_inst.xyz + vec3(p * w, a_pos.z * h);\n' +
    '}\n';

  var COLOR_VS = COMMON +
    'uniform mat4 u_matrix;\n' +
    'uniform mat4 u_light;\n' +
    'uniform float u_normal_bias;\n' +
    'out vec3 v_normal;\n' +
    'out vec4 v_light;\n' +
    'out float v_part;\n' +
    'out float v_var;\n' +
    'void main() {\n' +
    '  vec3 n;\n' +
    '  vec3 world = tree(n);\n' +
    '  v_normal = n;\n' +
    '  v_part = a_part;\n' +
    '  v_var = a_var.y;\n' +
    '  v_light = u_light * vec4(world + vec3(u_offset, 0.0) + n * u_normal_bias, 1.0);\n' +
    '  gl_Position = u_matrix * vec4(world, 1.0);\n' +
    '}\n';

  var COLOR_FS =
    '#version 300 es\n' +
    'precision highp float;\n' +
    'precision highp sampler2DShadow;\n' +
    'uniform sampler2DShadow u_shadow;\n' +
    'uniform float u_texel;\n' +
    'uniform float u_shadowed;\n' +
    'uniform vec3 u_sun;\n' +
    'uniform vec3 u_sun_color;\n' +
    'uniform vec3 u_ambient;\n' +
    'uniform vec3 u_leaf_a;\n' +
    'uniform vec3 u_leaf_b;\n' +
    'uniform vec3 u_trunk;\n' +
    'in vec3 v_normal;\n' +
    'in vec4 v_light;\n' +
    'in float v_part;\n' +
    'in float v_var;\n' +
    'out vec4 o_color;\n' +
    'void main() {\n' +
    '  vec3 n = normalize(v_normal);\n' +
    '  float ndl = max(dot(n, u_sun), 0.0);\n' +
    '  float lit = 1.0;\n' +
    '  vec3 c = v_light.xyz / v_light.w * 0.5 + 0.5;\n' +
    '  if (u_shadowed > 0.5 && ndl > 0.0 && all(greaterThan(c.xy, vec2(0.0))) && all(lessThan(c.xy, vec2(1.0)))) {\n' +
    '    lit = 0.0;\n' +
    '    for (int i = -1; i <= 1; i++) {\n' +
    '      for (int j = -1; j <= 1; j++) {\n' +
    '        lit += texture(u_shadow, vec3(c.xy + vec2(float(i), float(j)) * u_texel, c.z));\n' +
    '      }\n' +
    '    }\n' +
    '    lit /= 9.0;\n' +
    '  }\n' +
    '  vec3 base = v_part > 0.5 ? mix(u_leaf_a, u_leaf_b, v_var) : u_trunk;\n' +
    '  float sky = 0.72 + 0.28 * n.z;\n' +
    '  o_color = vec4(base * (u_ambient * sky + u_sun_color * ndl * lit), 1.0);\n' +
    '}\n';

  var DEPTH_VS = COMMON +
    'uniform mat4 u_light;\n' +
    'void main() {\n' +
    '  vec3 n;\n' +
    '  vec3 world = tree(n);\n' +
    '  gl_Position = u_light * vec4(world + vec3(u_offset, 0.0), 1.0);\n' +
    '}\n';
  var DEPTH_FS =
    '#version 300 es\n' +
    'precision mediump float;\n' +
    'void main() {}\n';

  var ATTRIBS = ['a_pos', 'a_normal', 'a_part', 'a_inst', 'a_var'];

  function compile(gl, vs, fs) {
    function shader(type, src) {
      var s = gl.createShader(type);
      gl.shaderSource(s, src);
      gl.compileShader(s);
      if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s) || 'shader');
      return s;
    }
    var p = gl.createProgram();
    gl.attachShader(p, shader(gl.VERTEX_SHADER, vs));
    gl.attachShader(p, shader(gl.FRAGMENT_SHADER, fs));
    ATTRIBS.forEach(function (name, i) { gl.bindAttribLocation(p, i, name); });
    gl.linkProgram(p);
    if (!gl.getProgramParameter(p, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(p) || 'link');
    var u = {};
    var count = gl.getProgramParameter(p, gl.ACTIVE_UNIFORMS);
    for (var i = 0; i < count; i++) {
      var name = gl.getActiveUniform(p, i).name;
      u[name] = gl.getUniformLocation(p, name);
    }
    return { program: p, u: u };
  }

  // Leaf colours: two ends of a range per kind; trunk.
  var LEAVES = [
    [[0.36, 0.53, 0.25], [0.55, 0.69, 0.33]], // broadleaf
    [[0.2, 0.37, 0.24], [0.31, 0.48, 0.3]], // conifer
  ];
  var TRUNK = [0.36, 0.28, 0.21];

  function Renderer(gl) {
    this.gl = gl;
    this.color = compile(gl, COLOR_VS, COLOR_FS);
    this.depth = compile(gl, DEPTH_VS, DEPTH_FS);
    this.kinds = [broadleaf(), conifer()].map(function (mesh) {
      var base = gl.createBuffer();
      gl.bindBuffer(gl.ARRAY_BUFFER, base);
      gl.bufferData(gl.ARRAY_BUFFER, mesh, gl.STATIC_DRAW);
      var inst = gl.createBuffer();
      var vao = gl.createVertexArray();
      gl.bindVertexArray(vao);
      gl.bindBuffer(gl.ARRAY_BUFFER, base);
      gl.enableVertexAttribArray(0);
      gl.vertexAttribPointer(0, 3, gl.FLOAT, false, 28, 0);
      gl.enableVertexAttribArray(1);
      gl.vertexAttribPointer(1, 3, gl.FLOAT, false, 28, 12);
      gl.enableVertexAttribArray(2);
      gl.vertexAttribPointer(2, 1, gl.FLOAT, false, 28, 24);
      gl.bindBuffer(gl.ARRAY_BUFFER, inst);
      gl.enableVertexAttribArray(3);
      gl.vertexAttribPointer(3, 4, gl.FLOAT, false, 24, 0);
      gl.vertexAttribDivisor(3, 1);
      gl.enableVertexAttribArray(4);
      gl.vertexAttribPointer(4, 2, gl.FLOAT, false, 24, 16);
      gl.vertexAttribDivisor(4, 1);
      gl.bindVertexArray(null);
      gl.bindBuffer(gl.ARRAY_BUFFER, null);
      return { base: base, inst: inst, vao: vao, vertices: mesh.length / 7, count: 0 };
    });
    this.count = 0;
    this.origin = [0, 0];
    this.scale = 1;
  }

  Renderer.prototype.upload = function (trees, origin, scale) {
    var gl = this.gl;
    var arrays = [trees.broad, trees.conifer];
    this.count = 0;
    this.kinds.forEach(function (k, i) {
      gl.bindBuffer(gl.ARRAY_BUFFER, k.inst);
      gl.bufferData(gl.ARRAY_BUFFER, arrays[i], gl.STATIC_DRAW);
      k.count = arrays[i].length / 6;
      this.count += k.count;
    }, this);
    gl.bindBuffer(gl.ARRAY_BUFFER, null);
    this.origin = origin;
    this.scale = scale;
  };

  function shared(gl, p, o) {
    gl.uniform1f(p.u.u_grow, o.grow);
    gl.uniform2f(p.u.u_fade, o.fade[0], o.fade[1]);
    gl.uniform2f(p.u.u_offset, o.offset[0], o.offset[1]);
  }

  /// Into the shadow map (its framebuffer and state already set).
  Renderer.prototype.drawDepth = function (lightMatrix, o) {
    if (!this.count || !(o.grow > 0)) return;
    var gl = this.gl, p = this.depth;
    gl.useProgram(p.program);
    gl.uniformMatrix4fv(p.u.u_light, false, new Float32Array(lightMatrix));
    shared(gl, p, o);
    this.kinds.forEach(function (k) {
      if (!k.count) return;
      gl.bindVertexArray(k.vao);
      gl.drawArraysInstanced(gl.TRIANGLES, 0, k.vertices, k.count);
    });
    gl.bindVertexArray(null);
  };

  /// Light for the sun: {sunColor, ambient} from its elevation (degrees).
  function light(elevation) {
    var day = smoothstep(-5, 5, elevation);
    var warm = 1 - smoothstep(3, 24, elevation);
    var sun = smoothstep(-1, 4, elevation) * 0.85;
    var sunColor = [1, 0.97 - 0.33 * warm, 0.9 - 0.5 * warm].map(function (c) { return c * sun; });
    var dayAmbient = [0.5 + 0.06 * warm, 0.54 - 0.06 * warm, 0.6 - 0.12 * warm];
    var night = [0.24, 0.27, 0.38]; // moonlight, like the night buildings
    var ambient = dayAmbient.map(function (c, i) { return night[i] + (c - night[i]) * day; });
    return { sunColor: sunColor, ambient: ambient };
  }

  /// Into the map. [o]: grow, fade, offset, matrix (camera, tree frame),
  /// lightMatrix, shadow (depth texture or null), texel, bias, sun (vector),
  /// elevation.
  Renderer.prototype.draw = function (o) {
    if (!this.count || !(o.grow > 0)) return;
    var gl = this.gl, p = this.color;
    var l = light(o.elevation);
    gl.useProgram(p.program);
    gl.uniformMatrix4fv(p.u.u_matrix, false, new Float32Array(o.matrix));
    gl.uniformMatrix4fv(p.u.u_light, false, new Float32Array(o.lightMatrix || new Float64Array(16)));
    shared(gl, p, o);
    gl.uniform1f(p.u.u_normal_bias, o.bias || 0.5);
    gl.uniform1f(p.u.u_texel, o.texel || 0);
    gl.uniform1f(p.u.u_shadowed, o.shadow && o.lightMatrix ? 1 : 0);
    gl.uniform3f(p.u.u_sun, o.sun[0], o.sun[1], o.sun[2]);
    gl.uniform3f(p.u.u_sun_color, l.sunColor[0], l.sunColor[1], l.sunColor[2]);
    gl.uniform3f(p.u.u_ambient, l.ambient[0], l.ambient[1], l.ambient[2]);
    gl.uniform3f(p.u.u_trunk, TRUNK[0], TRUNK[1], TRUNK[2]);
    gl.activeTexture(gl.TEXTURE0);
    gl.bindTexture(gl.TEXTURE_2D, o.shadow || null);
    gl.uniform1i(p.u.u_shadow, 0);
    gl.enable(gl.DEPTH_TEST);
    gl.depthFunc(gl.LEQUAL);
    gl.depthMask(true);
    gl.disable(gl.BLEND);
    gl.disable(gl.STENCIL_TEST);
    gl.disable(gl.CULL_FACE);
    gl.disable(gl.POLYGON_OFFSET_FILL);
    this.kinds.forEach(function (k, i) {
      if (!k.count) return;
      var leaves = LEAVES[i];
      gl.uniform3f(p.u.u_leaf_a, leaves[0][0], leaves[0][1], leaves[0][2]);
      gl.uniform3f(p.u.u_leaf_b, leaves[1][0], leaves[1][1], leaves[1][2]);
      gl.bindVertexArray(k.vao);
      gl.drawArraysInstanced(gl.TRIANGLES, 0, k.vertices, k.count);
    });
    gl.bindVertexArray(null);
    gl.bindTexture(gl.TEXTURE_2D, null);
  };

  Renderer.prototype.dispose = function () {
    var gl = this.gl;
    this.kinds.forEach(function (k) {
      gl.deleteBuffer(k.base);
      gl.deleteBuffer(k.inst);
      gl.deleteVertexArray(k.vao);
    });
    gl.deleteProgram(this.color.program);
    gl.deleteProgram(this.depth.program);
    this.count = 0;
  };

  globalThis.AuroraTrees = {
    scatter: scatter,
    renderer: function (gl) { return new Renderer(gl); },
  };
})();
