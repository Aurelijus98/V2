import type { Map as MLMap, CustomLayerInterface, CustomRenderMethodInput } from 'maplibre-gl';
import earcut from 'earcut';
import type { LightState } from '../three/landmarks';

const MIN_ZOOM = 13.5, MAX_FEATURES = 3500, MAX_LEN = 90, LEN_CAP = 1.8;
const clamp01 = (x: number) => Math.min(1, Math.max(0, x));
const mercX = (lon: number) => (lon + 180) / 360;
const mercY = (lat: number) => (180 - (180 / Math.PI) * Math.log(Math.tan(Math.PI / 4 + lat * Math.PI / 360))) / 360;

const MASK_VS = `attribute vec3 a_pos; uniform mat4 u_matrix;
void main() {
  vec4 p = u_matrix * vec4(a_pos, 1.0);
  // pastumia tik clip-space gylį (be x/y poslinkio ore!) – šešėlis prigludęs prie sienos, nedingsta arti, o kalnai užstoja
  p.z -= 0.0006 * p.w;
  gl_Position = p;
}`;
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
  let bldgSource = '', srcDirty = true;
  let gl: WebGL2RenderingContext | null = null;
  let maskProg: WebGLProgram | null = null, quadProg: WebGLProgram | null = null;
  let uMatrix: WebGLUniformLocation | null = null, uColor: WebGLUniformLocation | null = null;
  let vbo: WebGLBuffer | null = null, ibo: WebGLBuffer | null = null, quadVbo: WebGLBuffer | null = null;
  // Pakartotinai naudojami typed buferiai (jokio GC per rebuild) ir indeksuotas piešimas (3.75× mažiau viršūnių)
  let vBuf = new Float32Array(24576), iBuf = new Uint32Array(32768);
  let pendingV: Float32Array | null = null, pendingI: Uint32Array | null = null, idxCount = 0;
  let builtBox: { w: number; e: number; s: number; n: number; sunKey: string; z: number } | null = null;
  // RTC: koordinatės reliatyvios centrui – fp32 pasaulinė matrica z17+ dreba judinant
  let originX = 0, originY = 0;
  const projMat = new Float32Array(16);
  // Pakartotinai naudojami laikini masyvai (vietoj ~24k naujų JS masyvų alokacijų per rebuild)
  const polyLon: number[] = [], polyLat: number[] = [], clippedG: number[] = [], gElev: number[] = [], flat: number[] = [];

  const ensureV = (need: number) => {
    if (need <= vBuf.length) return;
    let cap = vBuf.length; while (cap < need) cap <<= 1;
    const next = new Float32Array(cap); next.set(vBuf); vBuf = next;
  };
  const ensureI = (need: number) => {
    if (need <= iBuf.length) return;
    let cap = iBuf.length; while (cap < need) cap <<= 1;
    const next = new Uint32Array(cap); next.set(iBuf); iBuf = next;
  };

  function rebuild() {
    if (map.isMoving() || map.isZooming()) { schedule(180); return; }
    const z = map.getZoom();
    if (z < MIN_ZOOM || sun.alt <= 0.3) {
      builtBox = null;
      if (map.getLayer('building-shadows') && idxCount > 0) {
        pendingV = vBuf.subarray(0, 0); pendingI = iBuf.subarray(0, 0);
        map.triggerRepaint();
      }
      return;
    }
    if (!ensureLayer() || !gl) return;
    const ext = map.getStyle()?.layers.find(l => l.type === 'fill-extrusion') as any;
    if (!ext) return;
    bldgSource = ext.source;
    const bnd = map.getBounds();
    const sunKey = Math.round(sun.az) + ':' + Math.round(sun.alt * 2);
    // Jei kamera sukiojosi/zoomino jau paruoštos zonos viduje ir nebuvo naujų plytelių – 0ms perskaičiavimas!
    if (!srcDirty && builtBox && builtBox.sunKey === sunKey && Math.abs(z - builtBox.z) < 1.5 &&
        bnd.getWest() >= builtBox.w && bnd.getEast() <= builtBox.e &&
        bnd.getSouth() >= builtBox.s && bnd.getNorth() <= builtBox.n) return;

    srcDirty = false;
    const feats = map.querySourceFeatures(ext.source, { sourceLayer: ext['source-layer'], filter: ext.filter });
    const padLon = (bnd.getEast() - bnd.getWest()) * 0.25, padLat = (bnd.getNorth() - bnd.getSouth()) * 0.25;
    const minLon = bnd.getWest() - padLon, maxLon = bnd.getEast() + padLon;
    const minLat = bnd.getSouth() - padLat, maxLat = bnd.getNorth() + padLat;
    const R = Math.PI / 180;
    const tanAlt = Math.tan(Math.max(sun.alt, 0.5) * R);
    const ux = -Math.sin(sun.az * R), uy = -Math.cos(sun.az * R);
    const ctr = map.getCenter();
    originX = mercX(ctr.lng); originY = mercY(ctr.lat);
    const sZ = 1 / (40075016.686 * Math.cos(ctr.lat * R)); // tiksliai atitinka MapLibre mainMatrix Z skalę (pagal centro platumą)
    const hasTerrain = !!map.getTerrain();
    let vLen = 0, iLen = 0, n = 0;

    for (const f of feats) {
      if (n >= MAX_FEATURES) break;
      const p = f.properties as any;
      // ~0.15 m persidengimas su žemesniu aukštu – jokių subpikselinių plyšių tarp building:part jungčių
      const h = +(p.height ?? p.render_height ?? 8), h0 = Math.max(0, +(p.min_height ?? p.render_min_height ?? 0) - 0.15);
      if (!(h > 0.5) || h0 >= h) continue;
      const g = f.geometry as any;
      const rings: number[][][] = g.type === 'Polygon' ? [g.coordinates[0]] : g.type === 'MultiPolygon' ? g.coordinates.map((c: any) => c[0]) : [];
      for (const ring of rings) {
        if (ring.length < 4) continue;
        const p0 = ring[0];
        if (p0[0] < minLon || p0[0] > maxLon || p0[1] < minLat || p0[1] > maxLat) continue;
        n++;
        const m = ring.length - 1;
        const cosLat = Math.cos(ring[0][1] * R);
        const s = 1 / (40075016.686 * cosLat);
        const kLon = ux / (111320 * cosLat), kLat = uy / 110540;
        const kMx = ux * s, kMy = -uy * s;
        // tas pats reach() ir h, ir h0 – gretimo aukšto apačia tiksliai sutampa su žemesnio viršūne (jokių tarpų)
        const Lflat = Math.min(h / tanAlt, h * LEN_CAP, MAX_LEN), L0flat = Math.min(h0 / tanAlt, h0 * LEN_CAP, MAX_LEN);

        // MapLibre fill-extrusion stogo aukštį skaičiuoja nuo poligono centro (get_elevation(a_centroid) + height)
        let cLon = 0, cLat = 0;
        for (let i = 0; i < m; i++) { cLon += ring[i][0]; cLat += ring[i][1]; }
        cLon /= m; cLat /= m;

        let isFlat = !hasTerrain, bldgElev = 0;
        if (hasTerrain) {
          bldgElev = map.queryTerrainElevation([cLon, cLat]) ?? 0;
          const e0 = map.queryTerrainElevation([ring[0][0], ring[0][1]]) ?? bldgElev;
          const mid = ring[m >> 1];
          const eB = map.queryTerrainElevation([mid[0], mid[1]]) ?? bldgElev;
          const eTip = map.queryTerrainElevation([cLon + Lflat * kLon, cLat + Lflat * kLat]) ?? bldgElev;
          if (Math.abs(e0 - bldgElev) < 1.2 && Math.abs(eB - bldgElev) < 1.2 && Math.abs(eTip - bldgElev) < 1.2) isFlat = true;
        }

        polyLon.length = 0; polyLat.length = 0; clippedG.length = 0;
        if (isFlat) {
          for (let i = 0; i < m; i++) { polyLon.push(ring[i][0]); polyLat.push(ring[i][1]); }
        } else {
          // Kalnuotas šlaitas: nukerpam po šlaitu panirusią pastato dalį (roofAlt <= ground), kad šešėlis niekada nekiltų virš stogo
          const roofAlt = bldgElev + h;
          gElev.length = 0;
          let anyAbove = false, allAbove = true;
          for (let i = 0; i < m; i++) {
            const ev = map.queryTerrainElevation([ring[i][0], ring[i][1]]) ?? bldgElev;
            gElev.push(ev);
            if (roofAlt > ev + 0.1) anyAbove = true; else allAbove = false;
          }
          if (!anyAbove) continue;
          if (allAbove) {
            for (let i = 0; i < m; i++) { polyLon.push(ring[i][0]); polyLat.push(ring[i][1]); clippedG.push(gElev[i]); }
          } else {
            // Sutherland–Hodgman kirpimas ties lygmeniu roofAlt - gElev == 0 (tik virš žemės išlindusi pastato dalis)
            for (let i = 0; i < m; i++) {
              const j = (i + 1) % m;
              const di = roofAlt - gElev[i], dj = roofAlt - gElev[j];
              if (di > 0) { polyLon.push(ring[i][0]); polyLat.push(ring[i][1]); clippedG.push(gElev[i]); }
              if ((di > 0) !== (dj > 0)) {
                const u = di / (di - dj);
                polyLon.push(ring[i][0] + (ring[j][0] - ring[i][0]) * u);
                polyLat.push(ring[i][1] + (ring[j][1] - ring[i][1]) * u);
                clippedG.push(roofAlt);
              }
            }
          }
        }

        const pm = polyLon.length;
        if (pm < 3) continue;

        // Įrašom tik 2·pm viršūnių (pado žiedas + stogo projekcijos žiedas), o trikampius aprašom indeksais
        const baseV = vLen / 3, roofV = baseV + pm;
        ensureV(vLen + pm * 6);
        if (isFlat) {
          const flatZ = bldgElev * sZ;
          const dx0 = L0flat * kMx, dy0 = L0flat * kMy, dx1 = Lflat * kMx, dy1 = Lflat * kMy;
          let vb = vLen, vr = vLen + pm * 3;
          for (let i = 0; i < pm; i++) {
            const bx = mercX(polyLon[i]) - originX, by = mercY(polyLat[i]) - originY;
            vBuf[vb++] = bx + dx0; vBuf[vb++] = by + dy0; vBuf[vb++] = flatZ;
            vBuf[vr++] = bx + dx1; vBuf[vr++] = by + dy1; vBuf[vr++] = flatZ;
          }
        } else {
          const roofAlt = bldgElev + h, baseAlt = bldgElev + h0;
          const cap1 = Math.min(h * LEN_CAP * 1.4, MAX_LEN), cap0 = Math.min(h0 * LEN_CAP * 1.4, MAX_LEN);
          const projectAlt = (lon: number, lat: number, topAlt: number, gStart: number, cap: number): [number, number] => {
            const dh = topAlt - gStart;
            if (dh <= 0.05) return [0, gStart];
            let t = Math.min(dh / tanAlt, cap), gv = gStart;
            for (let k = 0; k < 3; k++) {
              gv = map.queryTerrainElevation([lon + t * kLon, lat + t * kLat]) ?? gStart;
              const nt = Math.max(0, Math.min(cap, (topAlt - gv) / tanAlt));
              if (Math.abs(nt - t) < 0.35) { t = nt; break; }
              t += (nt - t) * 0.6;
            }
            gv = map.queryTerrainElevation([lon + t * kLon, lat + t * kLat]) ?? gv;
            return [t, gv];
          };
          let vb = vLen, vr = vLen + pm * 3;
          for (let i = 0; i < pm; i++) {
            const lon = polyLon[i], lat = polyLat[i], g0 = clippedG[i];
            const bx = mercX(lon) - originX, by = mercY(lat) - originY;
            const [t0, e0] = h0 > 0 ? projectAlt(lon, lat, baseAlt, g0, cap0) : [0, g0];
            const [t1, e1] = projectAlt(lon, lat, roofAlt, g0, cap1);
            vBuf[vb++] = bx + t0 * kMx; vBuf[vb++] = by + t0 * kMy; vBuf[vb++] = e0 * sZ;
            vBuf[vr++] = bx + t1 * kMx; vBuf[vr++] = by + t1 * kMy; vBuf[vr++] = e1 * sZ;
          }
        }
        vLen += pm * 6;

        flat.length = 0;
        for (let i = 0; i < pm; i++) flat.push(polyLon[i], polyLat[i]);
        const idx = earcut(flat);
        ensureI(iLen + idx.length * (h0 > 0 ? 2 : 1) + pm * 6);
        for (let i = 0; i < idx.length; i += 3) {
          const a = idx[i], b = idx[i + 1], c = idx[i + 2];
          // stogo šešėlis (ir apatinio pado projekcija tik pakeltoms building:part dalims – ant žemės stovintis padas slepiasi po pačiu pastatu)
          if (h0 > 0) { iBuf[iLen++] = baseV + a; iBuf[iLen++] = baseV + b; iBuf[iLen++] = baseV + c; }
          iBuf[iLen++] = roofV + a; iBuf[iLen++] = roofV + b; iBuf[iLen++] = roofV + c;
        }
        for (let i = 0; i < pm; i++) {
          const j = (i + 1) % pm;
          iBuf[iLen++] = baseV + i; iBuf[iLen++] = baseV + j; iBuf[iLen++] = roofV + j;
          iBuf[iLen++] = baseV + i; iBuf[iLen++] = roofV + j; iBuf[iLen++] = roofV + i;
        }
      }
    }
    builtBox = { w: minLon, e: maxLon, s: minLat, n: maxLat, sunKey, z };
    pendingV = vBuf.subarray(0, vLen);
    pendingI = iBuf.subarray(0, iLen);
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
      ibo = gl.createBuffer();
      quadVbo = gl.createBuffer();
      gl.bindBuffer(gl.ARRAY_BUFFER, quadVbo);
      gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 1, -1, -1, 1, 1, 1]), gl.STATIC_DRAW);
      schedule(200);
    },
    render(_ctx, args: CustomRenderMethodInput) {
      const g = gl;
      if (!g || !maskProg || !quadProg) return;
      if (pendingV && pendingI) {
        g.bindVertexArray?.(null);
        g.bindBuffer(g.ARRAY_BUFFER, vbo);
        g.bufferData(g.ARRAY_BUFFER, pendingV, g.DYNAMIC_DRAW);
        g.bindBuffer(g.ELEMENT_ARRAY_BUFFER, ibo);
        g.bufferData(g.ELEMENT_ARRAY_BUFFER, pendingI, g.DYNAMIC_DRAW);
        g.bindBuffer(g.ELEMENT_ARRAY_BUFFER, null);
        idxCount = pendingI.length;
        pendingV = pendingI = null;
      }
      const op = opacity(map.getZoom());
      if (!idxCount || op < 0.004) return;
      // Nenaudojam jokių sinchroninių gl.getParameter() / gl.isEnabled() (PC Chrome GPU proceso IPC stabdis) –
      // MapLibre drawCustom pats iškart po render() iškviečia context.setDirty() + painter.setBaseState().
      // 1 žingsnis: rašom šešėlių siluetą į stencil buferį su 3D reljefo DEPTH_TEST (kalnai užstoja už jų esančius šešėlius)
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
      g.bindBuffer(g.ELEMENT_ARRAY_BUFFER, ibo);
      g.enableVertexAttribArray(0);
      g.vertexAttribPointer(0, 3, g.FLOAT, false, 0, 0);
      g.drawElements(g.TRIANGLES, idxCount, g.UNSIGNED_INT, 0);
      g.bindBuffer(g.ELEMENT_ARRAY_BUFFER, null);

      // 2 žingsnis: uždažom šešėlio spalvą tik kur stencil == 1 ir iškart išvalom stencil atgal į 0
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
      g.disable(g.STENCIL_TEST);
      g.depthMask(true);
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
  // navigacijos kadrai (navFrame, kas kadrą) praleidžiami – perstatom kartą per sekundę, kai ateina įprastas moveend
  map.on('moveend', e => { if (!(e as any).navFrame) schedule(180); });
  map.on('zoomend', e => { if (!(e as any).navFrame) schedule(120); });
  map.on('sourcedata', e => {
    const ev = e as any;
    if (ev.isSourceLoaded && ev.sourceDataType !== 'metadata' && map.getZoom() >= MIN_ZOOM && (ev.sourceId === 'dem' || !bldgSource || ev.sourceId === bldgSource)) {
      srcDirty = true;
      schedule(450);
    }
  });
  map.on('style.load', () => { lastKey = ''; bldgSource = ''; builtBox = null; srcDirty = true; schedule(500); });

  return {
    setSun(l: LightState) {
      sun = { az: l.sunAz, alt: l.sunAlt };
      const key = Math.round(l.sunAz) + ':' + Math.round(l.sunAlt * 2);
      if (key !== lastKey) { lastKey = key; srcDirty = true; map.triggerRepaint(); schedule(120); }
    },
  };
}
