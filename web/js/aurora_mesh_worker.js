// Aurora Globe: off-thread 3D geometry parser & triangulator (Web Worker).
//
// Moves all CPU-heavy 3D mesh construction off the main camera/render thread:
//   * 'shadows'   — Overture 3D building walls/normals, earcut roof
//                   triangulation, 8 m camera roof-height collision grid, and
//                   flat/DEM terrain shadow receiver geometry.
//   * 'water'     — OSM water Sutherland-Hodgman tile clipping, earcut
//                   triangulation with holes, and shoreline surf ribbons.
//   * 'instances' — Spatial deduplication, frustum culling, and compact GPU
//                   instance-buffer packing for InstancedMesh 3D objects
//                   (markers, campsites, opt-in trees).
//
// Every input and output TypedArray is transferred with zero copy.
'use strict';

try {
  importScripts('../vendor/earcut/earcut.min.js');
} catch (e) {
  // Handled when triangulation is invoked (falls back on main thread).
}

var triangulate = (self.earcut && (self.earcut.default || self.earcut)) || null;

function hash2(a, b) {
  var h = Math.imul(a | 0, 0x27d4eb2d) ^ Math.imul(b | 0, 0x165667b1);
  h = Math.imul(h ^ (h >>> 15), 0x85ebca6b);
  h ^= h >>> 13;
  return (h >>> 0) / 4294967296;
}

// ================================================================ SHADOWS
function buildShadows(msg) {
  if (typeof triangulate !== 'function') {
    throw new Error('earcut unavailable in mesh worker');
  }
  var ox = msg.ox, oy = msg.oy, scale = msg.scale;
  var R = msg.R, G = msg.G, step = msg.step;
  var CELL = msg.CELL, gn = msg.gn;
  var viewBox = msg.viewBox;
  var withMesh = !!msg.withMesh;
  var flatTerrain = !!msg.flatTerrain;
  var useSkirt = !!msg.useSkirt;
  var groundLift = msg.groundLift;
  var elev = msg.elev; // Float32Array((G+1)*(G+1)) or null on flat terrain
  var polyMeta = msg.polyMeta; // Float64Array: [base, height, ringCount, idHash]
  var ringLens = msg.ringLens; // Int32Array
  var coords = msg.coords;     // Float64Array: [lng, lat, ...]

  var grid = new Float32Array(gn * gn);
  grid.fill(-Infinity);

  var minZ = flatTerrain ? 0 : Infinity;
  var maxZ = flatTerrain ? 0 : -Infinity;
  if (!flatTerrain && elev) {
    for (var ei = 0; ei < elev.length; ei++) {
      var eh = elev[ei];
      if (eh < minZ) minZ = eh;
      if (eh > maxZ) maxZ = eh;
    }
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
              cx < (pts[b * 2] - pts[a * 2]) * (cy - ya) / (yb - ya) + pts[a * 2]) {
            inside = !inside;
          }
        }
        if (inside && grid[j * gn + i] < top) grid[j * gn + i] = top;
      }
    }
    var fi = Math.floor((pts[0] + R) / CELL), fj = Math.floor((pts[1] + R) / CELL);
    if (fi >= 0 && fj >= 0 && fi < gn && fj < gn && grid[fj * gn + fi] < top) {
      grid[fj * gn + fi] = top;
    }
  }

  var data = withMesh ? new Float32Array(1 << 19) : null;
  var used = 0;
  function push(x, y, z, nx, ny, nz) {
    if (used + 6 > data.length) {
      var bigger = new Float32Array(data.length * 2);
      bigger.set(data);
      data = bigger;
    }
    data[used++] = x; data[used++] = y; data[used++] = z;
    data[used++] = nx; data[used++] = ny; data[used++] = nz;
  }

  var seen = new Set();
  var polyCount = polyMeta.length / 4;
  var rIdx = 0;
  var cIdx = 0;

  for (var pi = 0; pi < polyCount; pi++) {
    var base = polyMeta[pi * 4];
    var height = polyMeta[pi * 4 + 1];
    var ringCount = polyMeta[pi * 4 + 2] | 0;
    var idHash = polyMeta[pi * 4 + 3];
    if (ringCount <= 0) continue;

    var firstLen = ringLens[rIdx] | 0;
    var firstLng = coords[cIdx];
    var firstLat = coords[cIdx + 1];
    var dedupKey = idHash + ':' + firstLng.toFixed(7) + ':' + firstLat.toFixed(7) + ':' + firstLen;
    var skip = seen.has(dedupKey);
    if (!skip) seen.add(dedupKey);

    var flat = [];
    var holes = [];
    var local = [];
    var bMinX = Infinity, bMaxX = -Infinity, bMinY = Infinity, bMaxY = -Infinity;

    for (var r = 0; r < ringCount; r++) {
      var len = ringLens[rIdx++] | 0;
      if (skip || len < 3) {
        cIdx += len * 2;
        if (r === 0) skip = true;
        continue;
      }
      if (r > 0) holes.push(flat.length / 2);
      var pts = new Array(len * 2);
      for (var i = 0; i < len; i++) {
        var x = mx(coords[cIdx++]);
        var y = my(coords[cIdx++]);
        if (r === 0) {
          if (x < bMinX) bMinX = x; if (x > bMaxX) bMaxX = x;
          if (y < bMinY) bMinY = y; if (y > bMaxY) bMaxY = y;
        }
        pts[i * 2] = x;
        pts[i * 2 + 1] = y;
        flat.push(x, y);
      }
      local.push(pts);
    }

    if (skip || !local.length) continue;

    var inViewMesh = withMesh &&
      bMaxX >= viewBox.x0 && bMinX <= viewBox.x1 &&
      bMaxY >= viewBox.y0 && bMinY <= viewBox.y1;
    var nearCam = bMaxX >= -240 && bMinX <= 240 && bMaxY >= -240 && bMinY <= 240;
    if (!inViewMesh && !nearCam) continue;

    var outer = local[0];
    var cx = 0, cy = 0;
    for (var c = 0; c < outer.length; c += 2) { cx += outer[c]; cy += outer[c + 1]; }
    var ground = flatTerrain ? 0 : groundAt(cx / (outer.length / 2), cy / (outer.length / 2));
    var sink = (useSkirt && base <= 0) ? 10 : 0;
    var bottom = ground + base - sink;
    var top = ground + height;
    stamp(outer, top);
    if (!inViewMesh) continue;

    if (top > maxZ) maxZ = top;
    if (bottom < minZ) minZ = bottom;

    // Walls with outward normals.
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
        var l = Math.hypot(dx, dy);
        if (l < 0.05) continue;
        var nx = sign * dy / l, ny = -sign * dx / l;
        push(ax, ay, bottom, nx, ny, 0); push(bx, by, bottom, nx, ny, 0); push(bx, by, top, nx, ny, 0);
        push(ax, ay, bottom, nx, ny, 0); push(bx, by, top, nx, ny, 0); push(ax, ay, top, nx, ny, 0);
      }
    }

    // Roof via earcut.
    var tris = triangulate(flat, holes.length ? holes : null, 2);
    for (var t = 0; t < tris.length; t++) {
      push(flat[tris[t] * 2], flat[tris[t] * 2 + 1], top, 0, 0, 1);
    }
  }

  var buildingsCount = withMesh ? (used / 6) : 0;

  // Ground receiver mesh.
  if (withMesh) {
    if (flatTerrain) {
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
    } else if (elev) {
      var gi0 = Math.max(0, Math.floor((viewBox.x0 + R) / step));
      var gi1 = Math.min(G - 1, Math.ceil((viewBox.x1 + R) / step));
      var gj0 = Math.max(0, Math.floor((viewBox.y0 + R) / step));
      var gj1 = Math.min(G - 1, Math.ceil((viewBox.y1 + R) / step));
      var corners = [[0, 0], [1, 0], [1, 1], [0, 0], [1, 1], [0, 1]];
      for (var tj = gj0; tj <= gj1; tj++) {
        for (var ti = gi0; ti <= gi1; ti++) {
          var x0 = -R + ti * step, y0 = -R + tj * step;
          for (var c2 = 0; c2 < 6; c2++) {
            var ci = ti + corners[c2][0], cj = tj + corners[c2][1];
            var ez = elev[cj * (G + 1) + ci];
            var zl = elev[cj * (G + 1) + Math.max(0, ci - 1)];
            var zr = elev[cj * (G + 1) + Math.min(G, ci + 1)];
            var zu = elev[Math.max(0, cj - 1) * (G + 1) + ci];
            var zd = elev[Math.min(G, cj + 1) * (G + 1) + ci];
            var gx = (zr - zl) / (2 * step), gy = (zd - zu) / (2 * step);
            var glen = Math.hypot(gx, gy, 1);
            push(x0 + corners[c2][0] * step, y0 + corners[c2][1] * step, ez + groundLift, -gx / glen, -gy / glen, 1 / glen);
          }
        }
      }
    }
  }

  var vertices = withMesh ? data.slice(0, used) : null;
  var transfers = [grid.buffer];
  if (vertices) transfers.push(vertices.buffer);
  return {
    result: {
      jobId: msg.jobId,
      type: 'shadows',
      grid: grid,
      vertices: vertices,
      buildings: buildingsCount,
      minZ: isFinite(minZ) ? minZ : 0,
      maxZ: isFinite(maxZ) ? maxZ : 10,
    },
    transfers: transfers,
  };
}

// ================================================================== WATER
function clipRing(ring, E) {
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

function ringArea(r) {
  var s = 0, n = r.length / 2;
  for (var i = 0, j = n - 1; i < n; j = i++) {
    s += r[j * 2] * r[i * 2 + 1] - r[i * 2] * r[j * 2 + 1];
  }
  return s / 2;
}

function buildWater(msg) {
  if (typeof triangulate !== 'function') {
    throw new Error('earcut unavailable in mesh worker');
  }
  var ox = msg.ox, oy = msg.oy, scale = msg.scale;
  var band = msg.band, lift = msg.lift;
  var hasTerrain = !!msg.hasTerrain;
  var elev = msg.elev;       // Float32Array((GN+1)*(GN+1)) or null
  var elevN = msg.elevN || 0;
  var elevBox = msg.elevBox; // [bx0, bx1, by0, by1] in Mercator [0,1] or null
  var featMeta = msg.featMeta; // Float64Array: [tz, tx, ty, E, foam, isOcean, ringCount] (7/feat)
  var ringLens = msg.ringLens; // Int32Array
  var pts = msg.pts;           // Int32Array

  function ground(x, y) {
    if (!hasTerrain || !elev || !elevBox || elevN <= 0) return 0;
    var mx = ox + x * scale;
    var my = oy + y * scale;
    var gx = (mx - elevBox[0]) / (elevBox[1] - elevBox[0]) * elevN;
    var gy = (my - elevBox[2]) / (elevBox[3] - elevBox[2]) * elevN;
    if (gx < 0 || gy < 0 || gx > elevN || gy > elevN) return NaN;
    var ix = Math.min(elevN - 1, Math.max(0, Math.floor(gx)));
    var iy = Math.min(elevN - 1, Math.max(0, Math.floor(gy)));
    var ax = gx - ix, ay = gy - iy;
    var i = iy * (elevN + 1) + ix;
    var e00 = elev[i], e10 = elev[i + 1], e01 = elev[i + elevN + 1], e11 = elev[i + elevN + 2];
    if (!isFinite(e00) || !isFinite(e10) || !isFinite(e01) || !isFinite(e11)) return NaN;
    return (e00 * (1 - ax) + e10 * ax) * (1 - ay) + (e01 * (1 - ax) + e11 * ax) * ay;
  }

  var surf = [];
  var fill = [];
  var seen = new Set();
  var featCount = featMeta.length / 7;
  var rIdx = 0;
  var pIdx = 0;

  for (var fi = 0; fi < featCount; fi++) {
    var tz = featMeta[fi * 7];
    var tx = featMeta[fi * 7 + 1];
    var ty = featMeta[fi * 7 + 2];
    var E = featMeta[fi * 7 + 3];
    var foam = featMeta[fi * 7 + 4];
    var isOcean = featMeta[fi * 7 + 5] > 0.5;
    var ringCount = featMeta[fi * 7 + 6] | 0;
    if (ringCount <= 0) continue;

    var firstLen = ringLens[rIdx] | 0;
    var p0x = pts[pIdx], p0y = pts[pIdx + 1];
    var key = tz + '/' + tx + '/' + ty + '/' + ringCount + '/' + firstLen + '/' + p0x + ',' + p0y;
    var dup = seen.has(key);
    if (!dup) seen.add(key);

    var n = Math.pow(2, tz);
    var kx = 1 / (E * n * scale);
    var bx = (tx / n - ox) / scale;
    var by = (ty / n - oy) / scale;

    var polys = [], current = null, firstSign = 0;
    for (var ri = 0; ri < ringCount; ri++) {
      var len = ringLens[rIdx++] | 0;
      if (dup || len < 3) {
        pIdx += len * 2;
        continue;
      }
      var flat = new Array(len * 2);
      for (var pi = 0; pi < len * 2; pi++) flat[pi] = pts[pIdx++];
      var a = ringArea(flat);
      if (!a) continue;
      if (!firstSign) firstSign = Math.sign(a);
      var exterior = Math.sign(a) === firstSign;
      var c = clipRing(flat, E);
      if (c.length < 6) continue;
      var m = new Array(c.length);
      var onEdge = new Array(c.length);
      for (var q = 0; q < c.length; q += 2) {
        m[q] = c[q] * kx + bx;
        m[q + 1] = c[q + 1] * kx + by;
        onEdge[q] = c[q] <= 0.5 ? 1 : c[q] >= E - 0.5 ? 2 : 0;
        onEdge[q + 1] = c[q + 1] <= 0.5 ? 1 : c[q + 1] >= E - 0.5 ? 2 : 0;
      }
      var right = exterior ? ringArea(c) > 0 : ringArea(c) < 0;
      if (exterior || !current) { current = { rings: [], meta: [] }; polys.push(current); }
      current.rings.push(m);
      current.meta.push({ edge: onEdge, right: right });
    }

    if (dup) continue;

    for (var gi = 0; gi < polys.length; gi++) {
      var poly = polys[gi];
      var coords = [], holes = [];
      for (var k = 0; k < poly.rings.length; k++) {
        if (k) holes.push(coords.length / 2);
        var rkPts = poly.rings[k];
        for (var v = 0; v < rkPts.length; v++) coords.push(rkPts[v]);
      }
      var level = 0;
      var heights = null;
      if (!isOcean && hasTerrain) {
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
        fill.push(coords[iv * 2], coords[iv * 2 + 1], (heights ? heights[iv] : level) + lift, 1, 0);
      }
      if (!foam) continue;
      var base = 0;
      for (var rk = 0; rk < poly.rings.length; rk++) {
        var ring = poly.rings[rk], meta = poly.meta[rk];
        var ringBase = base;
        var cnt = ring.length / 2;
        base += cnt;
        for (var e = 0; e < cnt; e++) {
          var e2 = (e + 1) % cnt;
          var ex = meta.edge;
          if ((ex[e * 2] && ex[e * 2] === ex[e2 * 2]) ||
              (ex[e * 2 + 1] && ex[e * 2 + 1] === ex[e2 * 2 + 1])) continue;
          var x0 = ring[e * 2], y0 = ring[e * 2 + 1], x1 = ring[e2 * 2], y1 = ring[e2 * 2 + 1];
          var dx = x1 - x0, dy = y1 - y0, l = Math.hypot(dx, dy);
          if (l < 0.5) continue;
          var nx = -dy / l * band, ny = dx / l * band;
          if (!meta.right) { nx = -nx; ny = -ny; }
          var z0 = (heights ? heights[ringBase + e] : level) + lift;
          var z1 = (heights ? heights[ringBase + e2] : level) + lift;
          surf.push(
            x0, y0, z0, 0, foam, x1, y1, z1, 0, foam, x1 + nx, y1 + ny, z1, 1, foam,
            x0, y0, z0, 0, foam, x1 + nx, y1 + ny, z1, 1, foam, x0 + nx, y0 + ny, z0, 1, foam
          );
        }
      }
    }
  }

  var total = surf.length + fill.length;
  var vertices = total ? new Float32Array(total) : new Float32Array(0);
  if (total) {
    vertices.set(surf, 0);
    vertices.set(fill, surf.length);
  }
  return {
    result: {
      jobId: msg.jobId,
      type: 'water',
      vertices: vertices,
      surf: surf.length / 5,
      count: total / 5,
    },
    transfers: [vertices.buffer],
  };
}

// =============================================================== INSTANCES
function buildInstances(msg) {
  var ox = msg.ox, oy = msg.oy, scale = msg.scale;
  var viewBox = msg.viewBox;
  var raw = msg.raw; // Float64Array: [lng, lat, elev, size, kind, colorRgb, yawOrNaN] (7/item)
  var count = raw.length / 7;

  var buckets = [[], [], []]; // 0: marker, 1: campsite, 2: tree
  var seen = new Set();

  for (var i = 0; i < count; i++) {
    var lng = raw[i * 7];
    var lat = raw[i * 7 + 1];
    var elev = raw[i * 7 + 2];
    var size = raw[i * 7 + 3];
    var kind = raw[i * 7 + 4] | 0;
    var rgb = raw[i * 7 + 5] | 0;
    var yaw = raw[i * 7 + 6];
    if (kind < 0 || kind > 2) continue;

    var x = ((lng + 180) / 360 - ox) / scale;
    var s = Math.sin(lat * Math.PI / 180);
    var y = (0.5 - Math.log((1 + s) / (1 - s)) / (4 * Math.PI) - oy) / scale;
    if (viewBox && (x < viewBox.x0 || x > viewBox.x1 || y < viewBox.y0 || y > viewBox.y1)) continue;

    // Spatial dedup for repeating POIs / objects across adjacent vector tiles.
    var cell = kind === 0 ? 1.5 : 8.0;
    var key = kind + ':' + Math.round(x / cell) + ':' + Math.round(y / cell);
    if (seen.has(key)) continue;
    seen.add(key);

    if (!isFinite(yaw)) {
      yaw = hash2(Math.round(lng * 1e5), Math.round(lat * 1e5)) * Math.PI * 2;
    }
    var r = ((rgb >> 16) & 255) / 255;
    var g = ((rgb >> 8) & 255) / 255;
    var b = (rgb & 255) / 255;
    buckets[kind].push(x, y, elev, size, r, g, b, yaw);
  }

  var total = (buckets[0].length + buckets[1].length + buckets[2].length) / 8;
  var instances = new Float32Array(total * 8);
  var groups = [[0, 0], [0, 0], [0, 0]];
  var offset = 0;
  for (var k = 0; k < 3; k++) {
    var bkt = buckets[k];
    var n = bkt.length / 8;
    groups[k] = [offset, n];
    if (n > 0) {
      instances.set(bkt, offset * 8);
      offset += n;
    }
  }

  return {
    result: {
      jobId: msg.jobId,
      type: 'instances',
      instances: instances,
      groups: groups,
      total: total,
    },
    transfers: [instances.buffer],
  };
}

// =============================================================== DISPATCH
self.onmessage = function (e) {
  var msg = e.data;
  if (!msg || !msg.type) return;
  try {
    var out;
    if (msg.type === 'shadows') out = buildShadows(msg);
    else if (msg.type === 'water') out = buildWater(msg);
    else if (msg.type === 'instances') out = buildInstances(msg);
    else return;
    self.postMessage(out.result, out.transfers);
  } catch (err) {
    self.postMessage({
      jobId: msg.jobId,
      type: msg.type,
      error: (err && err.message) || 'worker error',
    });
  }
};
