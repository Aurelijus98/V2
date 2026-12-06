import type { Map as MLMap, CustomLayerInterface, CustomRenderMethodInput } from 'maplibre-gl';
import earcut from 'earcut';
import type { LightState } from '../three/landmarks';

const MIN_ZOOM = 13.5, MAX_FEATURES = 3500, MAX_LEN = 90, LEN_CAP = 1.8;
const clamp01 = (x: number) => Math.min(1, Math.max(0, x));
const mercX = (lon: number) => (lon + 180) / 360;
const mercY = (lat: number) => (180 - (180 / Math.PI) * Math.log(Math.tan(Math.PI / 4 + lat * Math.PI / 360))) / 360;

const MASK_VS = `attribute vec3 a_pos; uniform mat4 u_matrix;
void main() { gl_Position = u_matrix * vec4(a_pos, 1.0); }`;
const MASK_FS = `precision mediump float; void main() { gl_FragColor = vec4(1.0); }`;
const QUAD_VS = `attribute vec2 a_pos;
void main() { gl_Position = vec4(a_pos, 0.0, 1.0); }`;
const QUAD_FS = `precision mediump float; uniform vec4 u_color;
void main() { gl_FragColor = u_color; }`;

function program(gl: WebGL2RenderingContext, vs: string, fs: string) {
  const compile = (type: number, src: string) => {
    const s = gl.createShader(type)!;
    gl.shaderSource(s, src); gl.compileShader(s);
    if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) console.warn('shadow shader', gl.getShaderInfoLog(s));
    return s;
  };
  const p = gl.createProgram()!;
  gl.attachShader(p, compile(gl.VERTEX_SHADER, vs));
  gl.attachShader(p, compile(gl.FRAGMENT_SHADER, fs));
  gl.bindAttribLocation(p, 0, 'a_pos');
  gl.linkProgram(p);
  if (!gl.getProgramParameter(p, gl.LINK_STATUS)) console.warn('shadow program', gl.getProgramInfoLog(p));
  return p;
}

export function createShadows(map: MLMap) {
  let sun = { az: 180, alt: 45 }, lastKey = '', timer: number | undefined;
  let bldgSource = '';
  let gl: WebGL2RenderingContext | null = null;
  let maskProg: WebGLProgram | null = null, quadProg: WebGLProgram | null = null;
  let uMatrix: WebGLUniformLocation | null = null, uColor: WebGLUniformLocation | null = null;
  let vbo: WebGLBuffer | null = null, quadVbo: WebGLBuffer | null = null;
  let pending: Float32Array | null = null, vertCount = 0;
  // RTC: koordinatės reliatyvios centrui – fp32 pasaulinė matrica z17+ dreba judinant
  let originX = 0, originY = 0;
  const projMat = new Float32Array(16);

  function rebuild() {
    const z = map.getZoom();
    if (z < MIN_ZOOM || sun.alt <= 0.3) {
      if (map.getLayer('building-shadows')) { pending = new Float32Array(0); map.triggerRepaint(); }
      return;
    }
    if (!ensureLayer() || !gl) return;
    const ext = map.getStyle()?.layers.find(l => l.type === 'fill-extrusion') as any;
    if (!ext) return;
    bldgSource = ext.source;
    const feats = map.querySourceFeatures(ext.source, { sourceLayer: ext['source-layer'], filter: ext.filter });
    const R = Math.PI / 180;
    const tanAlt = Math.tan(Math.max(sun.alt, 0.5) * R);
    const ux = -Math.sin(sun.az * R), uy = -Math.cos(sun.az * R);
    const ctr = map.getCenter();
    originX = mercX(ctr.lng); originY = mercY(ctr.lat);
    const sZ = 1 / (40075016.686 * Math.cos(ctr.lat * R)); // tiksliai atitinka MapLibre mainMatrix Z skalę (pagal centro platumą)
    const hasTerrain = !!map.getTerrain();
    const verts: number[] = [];
    let n = 0;
    for (const f of feats) {
      if (n++ >= MAX_FEATURES) break;
      const p = f.properties as any;
      // ~0.15 m persidengimas su žemesniu aukštu – jokių subpikselinių plyšių tarp building:part jungčių
      const h = +(p.height ?? p.render_height ?? 8), h0 = Math.max(0, +(p.min_height ?? p.render_min_height ?? 0) - 0.15);
      if (!(h > 0.5) || h0 >= h) continue;
      const g = f.geometry as any;
      const rings: number[][][] = g.type === 'Polygon' ? [g.coordinates[0]] : g.type === 'MultiPolygon' ? g.coordinates.map((c: any) => c[0]) : [];
      for (const ring of rings) {
        if (ring.length < 4) continue;
        const cosLat = Math.cos(ring[0][1] * R);
        const s = 1 / (40075016.686 * cosLat);
        const kLon = ux / (111320 * cosLat), kLat = uy / 110540;
        const kMx = ux * s, kMy = -uy * s;
        // tas pats reach() ir h, ir h0 – gretimo aukšto apačia tiksliai sutampa su žemesnio viršūne (jokiu tarpų)
        const Lflat = Math.min(h / tanAlt, h * LEN_CAP, MAX_LEN), L0flat = Math.min(h0 / tanAlt, h0 * LEN_CAP, MAX_LEN);
        const x0: number[] = [], y0: number[] = [], z0: number[] = [];
        const x1: number[] = [], y1: number[] = [], z1: number[] = [];

        // Greitasis kelias lygiai vietovei (95% miesto pastatų): tik 2 reljefo užklausos vietoj 40+
        let isFlat = !hasTerrain, flatZ = 0, bldgElev = 0;
        if (hasTerrain) {
          const eA = map.queryTerrainElevation([ring[0][0], ring[0][1]]) ?? 0;
          const mid = ring[ring.length >> 1];
          const eB = map.queryTerrainElevation([mid[0], mid[1]]) ?? eA;
          const eTip = map.queryTerrainElevation([ring[0][0] + Lflat * kLon, ring[0][1] + Lflat * kLat]) ?? eA;
          if (Math.abs(eB - eA) < 1.5 && Math.abs(eTip - eA) < 1.5) {
            isFlat = true;
            flatZ = (Math.max(eA, eB, eTip) + 0.8) * sZ;
          } else {
            bldgElev = Math.max(eA, eB);
            for (const [lon, lat] of ring) bldgElev = Math.max(bldgElev, map.queryTerrainElevation([lon, lat]) ?? 0);
          }
        }
        if (isFlat) {
          const dx0 = L0flat * kMx, dy0 = L0flat * kMy, dx1 = Lflat * kMx, dy1 = Lflat * kMy;
          for (const [lon, lat] of ring) {
            const bx = mercX(lon) - originX, by = mercY(lat) - originY;
            x0.push(bx + dx0); y0.push(by + dy0); z0.push(flatZ);
            x1.push(bx + dx1); y1.push(by + dy1); z1.push(flatZ);
          }
        } else {
          // Kalnuotas šlaitas: saulės spindulio sankirta su 3D reljefu, kad šešėlis gultų ant šlaito
          const perVert = ring.length <= 16;
          const projectOnSlope = (lon: number, lat: number, hRel: number, lFlat: number): [number, number] => {
            if (hRel <= 0) return [0, (map.queryTerrainElevation([lon, lat]) ?? bldgElev) + 0.8];
            const topElev = bldgElev + hRel;
            const cap = Math.min(hRel * LEN_CAP * 1.4, MAX_LEN);
            let t = Math.min(lFlat, cap), gv = bldgElev;
            for (let k = 0; k < 3; k++) {
              gv = map.queryTerrainElevation([lon + t * kLon, lat + t * kLat]) ?? bldgElev;
              const nt = Math.max(0, Math.min(cap, (topElev - gv) / tanAlt));
              if (Math.abs(nt - t) < 0.4) { t = nt; break; }
              t += (nt - t) * 0.6;
            }
            gv = map.queryTerrainElevation([lon + t * kLon, lat + t * kLat]) ?? gv;
            return [t, gv + 0.8];
          };
          const [defT0] = perVert ? [0] : projectOnSlope(ring[0][0], ring[0][1], h0, L0flat);
          const [defT1] = perVert ? [0] : projectOnSlope(ring[0][0], ring[0][1], h, Lflat);
          for (const [lon, lat] of ring) {
            const bx = mercX(lon) - originX, by = mercY(lat) - originY;
            let t0: number, e0: number, t1: number, e1: number;
            if (perVert) {
              [t0, e0] = projectOnSlope(lon, lat, h0, L0flat);
              [t1, e1] = projectOnSlope(lon, lat, h, Lflat);
            } else {
              t0 = defT0; t1 = defT1;
              e0 = (map.queryTerrainElevation([lon + t0 * kLon, lat + t0 * kLat]) ?? bldgElev) + 0.8;
              e1 = (map.queryTerrainElevation([lon + t1 * kLon, lat + t1 * kLat]) ?? bldgElev) + 0.8;
            }
            x0.push(bx + t0 * kMx); y0.push(by + t0 * kMy); z0.push(e0 * sZ);
            x1.push(bx + t1 * kMx); y1.push(by + t1 * kMy); z1.push(e1 * sZ);
          }
        }
        const flat: number[] = [];
        for (let i = 0; i < ring.length - 1; i++) flat.push(ring[i][0], ring[i][1]);
        const idx = earcut(flat);
        for (let i = 0; i < idx.length; i += 3) {
          const a = idx[i], b = idx[i + 1], c = idx[i + 2];
          // abu pėdsakai ant žemės: apatinis ties min_height projekcija, viršutinis ties height projekcija
          verts.push(x0[a], y0[a], z0[a], x0[b], y0[b], z0[b], x0[c], y0[c], z0[c]);
          verts.push(x1[a], y1[a], z1[a], x1[b], y1[b], z1[b], x1[c], y1[c], z1[c]);
        }
        for (let i = 0; i < ring.length - 1; i++) {
          const j = i + 1;
          verts.push(
            x0[i], y0[i], z0[i], x0[j], y0[j], z0[j], x1[j], y1[j], z1[j],
            x0[i], y0[i], z0[i], x1[j], y1[j], z1[j], x1[i], y1[i], z1[i],
          );
        }
      }
    }
    pending = new Float32Array(verts);
    map.triggerRepaint();
  }

  function opacity(z: number) {
    const a = sun.alt;
    const fadeIn = clamp01((a - 0.3) / 5);
    const golden = Math.max(0, 1 - Math.abs(a - 5) / 7);
    return 0.27 * fadeIn * (1 - 0.3 * golden) * clamp01((z - MIN_ZOOM) / 1.0);
  }

  const layer: CustomLayerInterface = {
    id: 'building-shadows', type: 'custom', renderingMode: '3d',
    onAdd(_m, ctx) {
      gl = ctx as WebGL2RenderingContext;
      maskProg = program(gl, MASK_VS, MASK_FS);
      quadProg = program(gl, QUAD_VS, QUAD_FS);
      uMatrix = gl.getUniformLocation(maskProg, 'u_matrix');
      uColor = gl.getUniformLocation(quadProg, 'u_color');
      vbo = gl.createBuffer();
      quadVbo = gl.createBuffer();
      gl.bindBuffer(gl.ARRAY_BUFFER, quadVbo);
      gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 1, -1, -1, 1, 1, 1]), gl.STATIC_DRAW);
      schedule(200);
    },
    render(_ctx, args: CustomRenderMethodInput) {
      const g = gl;
      if (!g || !maskProg || !quadProg) return;
      if (!pending && (!vertCount || opacity(map.getZoom()) < 0.004)) return;
      const prevProg = g.getParameter(g.CURRENT_PROGRAM) as WebGLProgram | null;
      const prevAb = g.getParameter(g.ARRAY_BUFFER_BINDING) as WebGLBuffer | null;
      const prevBlend = g.isEnabled(g.BLEND);
      const prevDepth = g.isEnabled(g.DEPTH_TEST);
      const prevDepthFunc = g.getParameter(g.DEPTH_FUNC) as number;
      const prevDepthMask = g.getParameter(g.DEPTH_WRITEMASK) as boolean;
      const prevStencil = g.isEnabled(g.STENCIL_TEST);
      const prevColorMask = g.getParameter(g.COLOR_WRITEMASK) as boolean[];
      const prevSrcRGB = g.getParameter(g.BLEND_SRC_RGB) as number, prevDstRGB = g.getParameter(g.BLEND_DST_RGB) as number;
      const prevSrcA = g.getParameter(g.BLEND_SRC_ALPHA) as number, prevDstA = g.getParameter(g.BLEND_DST_ALPHA) as number;
      const prevEqRGB = g.getParameter(g.BLEND_EQUATION_RGB) as number, prevEqA = g.getParameter(g.BLEND_EQUATION_ALPHA) as number;
      const prevScissor = g.isEnabled(g.SCISSOR_TEST);
      const prevCull = g.isEnabled(g.CULL_FACE);
      const prevPolyOffset = g.isEnabled(g.POLYGON_OFFSET_FILL);

      if (pending) {
        g.bindBuffer(g.ARRAY_BUFFER, vbo);
        g.bufferData(g.ARRAY_BUFFER, pending, g.DYNAMIC_DRAW);
        vertCount = pending.length / 3;
        pending = null;
      }
      const op = opacity(map.getZoom());
      if (vertCount && op >= 0.004) {
        // 1 žingsnis: rašom šešėlių siluetą į stencil buferį su 3D reljefo DEPTH_TEST (kalnai užstoja už jų esančius šešėlius, o persidengimai nesudvigubėja)
        g.disable(g.SCISSOR_TEST);
        g.disable(g.CULL_FACE);
        g.disable(g.BLEND);
        g.depthMask(false);
        g.colorMask(false, false, false, false);
        g.clearStencil(0);
        g.stencilMask(0xFF);
        g.clear(g.STENCIL_BUFFER_BIT);
        g.enable(g.STENCIL_TEST);
        g.stencilFunc(g.ALWAYS, 1, 0xFF);
        g.stencilOp(g.KEEP, g.KEEP, g.REPLACE);
        if (map.getTerrain()) {
          g.enable(g.DEPTH_TEST);
          g.depthFunc(g.LEQUAL);
          g.enable(g.POLYGON_OFFSET_FILL);
          g.polygonOffset(-2, -2);
        } else {
          g.disable(g.DEPTH_TEST);
        }
        g.useProgram(maskProg);
        // RTC: transliacija sulankstoma float64 tikslumu – shaderis dauginasi tik mažas koordinates (be drebėjimo)
        const m = args.defaultProjectionData.mainMatrix as unknown as number[];
        for (let i = 0; i < 16; i++) projMat[i] = m[i];
        projMat[12] = m[12] + m[0] * originX + m[4] * originY;
        projMat[13] = m[13] + m[1] * originX + m[5] * originY;
        projMat[14] = m[14] + m[2] * originX + m[6] * originY;
        projMat[15] = m[15] + m[3] * originX + m[7] * originY;
        g.uniformMatrix4fv(uMatrix, false, projMat);
        g.bindBuffer(g.ARRAY_BUFFER, vbo);
        g.enableVertexAttribArray(0);
        g.vertexAttribPointer(0, 3, g.FLOAT, false, 0, 0);
        g.drawArrays(g.TRIANGLES, 0, vertCount);

        // 2 žingsnis: uždažom šešėlio spalvą tik kur stencil == 1 ir iškart išvalom stencil atgal į 0
        g.disable(g.POLYGON_OFFSET_FILL);
        g.disable(g.DEPTH_TEST);
        g.colorMask(true, true, true, true);
        g.enable(g.BLEND);
        g.blendEquation(g.FUNC_ADD);
        g.blendFunc(g.SRC_ALPHA, g.ONE_MINUS_SRC_ALPHA);
        g.stencilFunc(g.EQUAL, 1, 0xFF);
        g.stencilOp(g.ZERO, g.ZERO, g.ZERO);
        g.useProgram(quadProg);
        g.uniform4f(uColor, 0.075, 0.095, 0.17, op);
        g.bindBuffer(g.ARRAY_BUFFER, quadVbo);
        g.vertexAttribPointer(0, 2, g.FLOAT, false, 0, 0);
        g.drawArrays(g.TRIANGLE_STRIP, 0, 4);
        g.disableVertexAttribArray(0);
      }

      g.useProgram(prevProg);
      g.bindBuffer(g.ARRAY_BUFFER, prevAb);
      g.colorMask(prevColorMask[0], prevColorMask[1], prevColorMask[2], prevColorMask[3]);
      g.depthMask(prevDepthMask);
      g.depthFunc(prevDepthFunc);
      if (prevDepth) g.enable(g.DEPTH_TEST); else g.disable(g.DEPTH_TEST);
      if (prevStencil) g.enable(g.STENCIL_TEST); else g.disable(g.STENCIL_TEST);
      if (prevPolyOffset) g.enable(g.POLYGON_OFFSET_FILL); else g.disable(g.POLYGON_OFFSET_FILL);
      if (prevBlend) g.enable(g.BLEND); else g.disable(g.BLEND);
      g.blendFuncSeparate(prevSrcRGB, prevDstRGB, prevSrcA, prevDstA);
      g.blendEquationSeparate(prevEqRGB, prevEqA);
      if (prevScissor) g.enable(g.SCISSOR_TEST); else g.disable(g.SCISSOR_TEST);
      if (prevCull) g.enable(g.CULL_FACE); else g.disable(g.CULL_FACE);
    },
  };

  function ensureLayer() {
    if (map.getLayer('building-shadows')) return true;
    const layers = map.getStyle()?.layers ?? [];
    if (!layers.length) return false;
    // virš žemės/palydovo, bet PO gatvių žymėmis ir pastatais (pastatai stiliaus gale)
    const before = layers.find(l => l.type === 'symbol')?.id ?? layers.find(l => l.type === 'fill-extrusion')?.id;
    map.addLayer(layer, before);
    return true;
  }

  const schedule = (delay = 180) => { clearTimeout(timer); timer = window.setTimeout(rebuild, delay); };
  map.on('moveend', () => schedule(180));
  map.on('zoomend', () => schedule(120));
  map.on('sourcedata', e => {
    const ev = e as any;
    if (ev.isSourceLoaded && ev.sourceDataType !== 'metadata' && map.getZoom() >= MIN_ZOOM && (ev.sourceId === 'dem' || !bldgSource || ev.sourceId === bldgSource))
      schedule(450);
  });
  map.on('style.load', () => { lastKey = ''; bldgSource = ''; schedule(500); });

  return {
    setSun(l: LightState) {
      sun = { az: l.sunAz, alt: l.sunAlt };
      const key = Math.round(l.sunAz) + ':' + Math.round(l.sunAlt * 2);
      if (key !== lastKey) { lastKey = key; map.triggerRepaint(); schedule(120); }
    },
  };
}
