import type { Map as MLMap, CustomLayerInterface, CustomRenderMethodInput } from 'maplibre-gl';
import earcut from 'earcut';
import type { LightState } from '../three/landmarks';

const MIN_ZOOM = 13.5, MAX_FEATURES = 9000, MAX_LEN = 90, LEN_CAP = 1.8;
const DBG = typeof location !== 'undefined' && new URLSearchParams(location.search).has('shdebug');
const clamp01 = (x: number) => Math.min(1, Math.max(0, x));
const mercX = (lon: number) => (lon + 180) / 360;
const mercY = (lat: number) => (180 - (180 / Math.PI) * Math.log(Math.tan(Math.PI / 4 + lat * Math.PI / 360))) / 360;

const MASK_VS = `attribute vec3 a_pos; uniform mat4 u_matrix;
void main() { gl_Position = u_matrix * vec4(a_pos, 1.0); }`;
const MASK_FS = `precision mediump float; void main() { gl_FragColor = vec4(1.0); }`;
const QUAD_VS = `attribute vec2 a_pos; varying vec2 v_uv;
void main() { v_uv = a_pos * 0.5 + 0.5; gl_Position = vec4(a_pos, 0.0, 1.0); }`;
const QUAD_FS = `precision mediump float; varying vec2 v_uv; uniform sampler2D u_tex; uniform vec4 u_color; uniform vec2 u_texel;
void main() {
  vec2 o = u_texel * 0.5;
  float a = (texture2D(u_tex, v_uv - o).a + texture2D(u_tex, v_uv + vec2(o.x, -o.y)).a + texture2D(u_tex, v_uv + vec2(-o.x, o.y)).a + texture2D(u_tex, v_uv + o).a) * 0.25;
  gl_FragColor = vec4(u_color.rgb, u_color.a * a);
}`;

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
  let gl: WebGL2RenderingContext | null = null;
  let maskProg: WebGLProgram | null = null, quadProg: WebGLProgram | null = null;
  let uMatrix: WebGLUniformLocation | null = null, uTex: WebGLUniformLocation | null = null, uColor: WebGLUniformLocation | null = null, uTexel: WebGLUniformLocation | null = null;
  let vbo: WebGLBuffer | null = null, quadVbo: WebGLBuffer | null = null;
  let fbo: WebGLFramebuffer | null = null, maskTex: WebGLTexture | null = null, fw = 0, fh = 0;
  let pending: Float32Array | null = null, vertCount = 0;
  // koordinatės reliatyvios centrui: fp32 pasaulinė matrica z17+ duoda pikselių drebėjimą sukant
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
    const feats = map.querySourceFeatures(ext.source, { sourceLayer: ext['source-layer'], filter: ext.filter });
    const R = Math.PI / 180;
    const exag = (map.getTerrain() as any)?.exaggeration ?? 1;
    const tanAlt = Math.tan(Math.max(sun.alt, 0.5) * R);
    const ux = -Math.sin(sun.az * R), uy = -Math.cos(sun.az * R);
    const ctr = map.getCenter();
    originX = mercX(ctr.lng); originY = mercY(ctr.lat);
    // default matrica jau atima centro reljefą → z turi būti reliatyvus centrui, kitaip šešėlis kybo centerElev aukštyje
    const centerElev = map.queryTerrainElevation([ctr.lng, ctr.lat]) ?? 0;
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
        const s = 1 / (40075016.686 * Math.cos(ring[0][1] * R));
        // tas pats reach() ir h, ir h0 – gretimo aukšto apačia tiksliai sutampa su žemesnio viršūne (jokiu tarpų)
        const L = Math.min(h / tanAlt, h * LEN_CAP, MAX_LEN), L0 = Math.min(h0 / tanAlt, h0 * LEN_CAP, MAX_LEN);
        const dx = ux * L * s, dy = -uy * L * s, dx0 = ux * L0 * s, dy0 = -uy * L0 * s;
        const mx: number[] = [], my: number[] = [];
        for (const [lon, lat] of ring) { mx.push(mercX(lon)); my.push(mercY(lat)); }
        const elev = map.queryTerrainElevation([ring[0][0], ring[0][1]]) ?? 0;
        const zz = (elev - (DBG ? centerElev : 0)) * exag * s;
        const flat: number[] = [];
        for (let i = 0; i < ring.length - 1; i++) flat.push(ring[i][0], ring[i][1]);
        const idx = earcut(flat);
        for (let i = 0; i < idx.length; i += 3) {
          const a = idx[i], b = idx[i + 1], c = idx[i + 2];
          // abu pėdsakai ant žemės: apatinis ties min_height projekcija, viršutinis ties height projekcija
          verts.push(mx[a] + dx0 - originX, my[a] + dy0 - originY, zz, mx[b] + dx0 - originX, my[b] + dy0 - originY, zz, mx[c] + dx0 - originX, my[c] + dy0 - originY, zz);
          verts.push(mx[a] + dx - originX, my[a] + dy - originY, zz, mx[b] + dx - originX, my[b] + dy - originY, zz, mx[c] + dx - originX, my[c] + dy - originY, zz);
        }
        for (let i = 0; i < ring.length - 1; i++) {
          const j = i + 1;
          const ax = mx[i] + dx0 - originX, ay = my[i] + dy0 - originY, bx = mx[j] + dx0 - originX, by = my[j] + dy0 - originY;
          const cx = mx[j] + dx - originX, cy = my[j] + dy - originY, ex = mx[i] + dx - originX, ey = my[i] + dy - originY;
          verts.push(ax, ay, zz, bx, by, zz, cx, cy, zz, ax, ay, zz, cx, cy, zz, ex, ey, zz);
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
    return 0.27 * fadeIn * (1 - 0.3 * golden) * clamp01((z - MIN_ZOOM - 0.1) / 0.5);
  }

  function ensureFbo(g: WebGL2RenderingContext, prevFb: WebGLFramebuffer | null) {
    const k = Math.min(1, 2048 / Math.max(g.drawingBufferWidth, g.drawingBufferHeight));
    const w = Math.max(1, Math.ceil(g.drawingBufferWidth * k)), h = Math.max(1, Math.ceil(g.drawingBufferHeight * k));
    if (fbo && fw === w && fh === h) return;
    if (!fbo) { fbo = g.createFramebuffer(); maskTex = g.createTexture(); }
    g.bindTexture(g.TEXTURE_2D, maskTex);
    g.texImage2D(g.TEXTURE_2D, 0, g.RGBA, w, h, 0, g.RGBA, g.UNSIGNED_BYTE, null);
    g.texParameteri(g.TEXTURE_2D, g.TEXTURE_MIN_FILTER, g.LINEAR);
    g.texParameteri(g.TEXTURE_2D, g.TEXTURE_MAG_FILTER, g.LINEAR);
    g.texParameteri(g.TEXTURE_2D, g.TEXTURE_WRAP_S, g.CLAMP_TO_EDGE);
    g.texParameteri(g.TEXTURE_2D, g.TEXTURE_WRAP_T, g.CLAMP_TO_EDGE);
    g.bindFramebuffer(g.FRAMEBUFFER, fbo);
    g.framebufferTexture2D(g.FRAMEBUFFER, g.COLOR_ATTACHMENT0, g.TEXTURE_2D, maskTex, 0);
    g.bindFramebuffer(g.FRAMEBUFFER, prevFb);
    fw = w; fh = h;
  }

  const layer: CustomLayerInterface = {
    id: 'building-shadows', type: 'custom', renderingMode: '3d',
    onAdd(_m, ctx) {
      gl = ctx as WebGL2RenderingContext;
      maskProg = program(gl, MASK_VS, MASK_FS);
      quadProg = program(gl, QUAD_VS, QUAD_FS);
      uMatrix = gl.getUniformLocation(maskProg, 'u_matrix');
      uTex = gl.getUniformLocation(quadProg, 'u_tex');
      uColor = gl.getUniformLocation(quadProg, 'u_color');
      uTexel = gl.getUniformLocation(quadProg, 'u_texel');
      vbo = gl.createBuffer();
      quadVbo = gl.createBuffer();
      gl.bindBuffer(gl.ARRAY_BUFFER, quadVbo);
      gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 1, -1, -1, 1, 1, 1]), gl.STATIC_DRAW);
      schedule(200);
    },
    render(ctx, args: CustomRenderMethodInput) {
      const g = gl;
      if (!g || !maskProg || !quadProg) return;
      if (!pending && (!vertCount || opacity(map.getZoom()) < 0.004)) return;
      const prevFb = g.getParameter(g.FRAMEBUFFER_BINDING) as WebGLFramebuffer | null;
      const vp = g.getParameter(g.VIEWPORT) as Int32Array;
      const prevProg = g.getParameter(g.CURRENT_PROGRAM) as WebGLProgram | null;
      const prevAb = g.getParameter(g.ARRAY_BUFFER_BINDING) as WebGLBuffer | null;
      const prevTex = g.getParameter(g.TEXTURE_BINDING_2D) as WebGLTexture | null;
      const prevActive = g.getParameter(g.ACTIVE_TEXTURE) as number;
      const prevBlend = g.isEnabled(g.BLEND);
      const prevDepth = g.isEnabled(g.DEPTH_TEST);
      const prevDepthMask = g.getParameter(g.DEPTH_WRITEMASK) as boolean;
      const prevColorMask = g.getParameter(g.COLOR_WRITEMASK) as boolean[];
      const prevSrcRGB = g.getParameter(g.BLEND_SRC_RGB) as number, prevDstRGB = g.getParameter(g.BLEND_DST_RGB) as number;
      const prevSrcA = g.getParameter(g.BLEND_SRC_ALPHA) as number, prevDstA = g.getParameter(g.BLEND_DST_ALPHA) as number;
      const prevEqRGB = g.getParameter(g.BLEND_EQUATION_RGB) as number, prevEqA = g.getParameter(g.BLEND_EQUATION_ALPHA) as number;
      const prevClear = g.getParameter(g.COLOR_CLEAR_VALUE) as Float32Array;
      const prevScissor = g.isEnabled(g.SCISSOR_TEST);
      const prevCull = g.isEnabled(g.CULL_FACE);

      if (pending) {
        g.bindBuffer(g.ARRAY_BUFFER, vbo);
        g.bufferData(g.ARRAY_BUFFER, pending, g.DYNAMIC_DRAW);
        vertCount = pending.length / 3;
        pending = null;
      }
      const op = opacity(map.getZoom());
      if (vertCount && op >= 0.004) {
        ensureFbo(g, prevFb);
        g.bindFramebuffer(g.FRAMEBUFFER, fbo);
        g.viewport(0, 0, fw, fh);
        g.disable(g.DEPTH_TEST);
        g.disable(g.SCISSOR_TEST);
        g.disable(g.CULL_FACE);
        g.depthMask(false);
        g.colorMask(true, true, true, true);
        g.clearColor(0, 0, 0, 0);
        g.clear(g.COLOR_BUFFER_BIT);
        g.enable(g.BLEND);
        g.blendEquation(g.MAX);
        g.useProgram(maskProg);
        // transliacija sulankstoma float64 tikslumu į mažą matricą – shaderis dauginasi tik mažas koordinates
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

        g.bindFramebuffer(g.FRAMEBUFFER, prevFb);
        g.viewport(vp[0], vp[1], vp[2], vp[3]);
        g.blendEquation(g.FUNC_ADD);
        g.blendFunc(g.SRC_ALPHA, g.ONE_MINUS_SRC_ALPHA);
        g.useProgram(quadProg);
        g.activeTexture(g.TEXTURE0);
        g.bindTexture(g.TEXTURE_2D, maskTex);
        g.uniform1i(uTex, 0);
        g.uniform4f(uColor, DBG ? 0.85 : 0.075, DBG ? 0.1 : 0.095, DBG ? 0.1 : 0.17, DBG ? 0.7 : op);
        g.uniform2f(uTexel, 1 / fw, 1 / fh);
        g.bindBuffer(g.ARRAY_BUFFER, quadVbo);
        g.vertexAttribPointer(0, 2, g.FLOAT, false, 0, 0);
        g.drawArrays(g.TRIANGLE_STRIP, 0, 4);
        g.disableVertexAttribArray(0);
      }

      g.activeTexture(prevActive);
      g.bindTexture(g.TEXTURE_2D, prevTex);
      g.useProgram(prevProg);
      g.bindBuffer(g.ARRAY_BUFFER, prevAb);
      g.bindFramebuffer(g.FRAMEBUFFER, prevFb);
      g.viewport(vp[0], vp[1], vp[2], vp[3]);
      g.colorMask(prevColorMask[0], prevColorMask[1], prevColorMask[2], prevColorMask[3]);
      g.depthMask(prevDepthMask);
      if (prevDepth) g.enable(g.DEPTH_TEST); else g.disable(g.DEPTH_TEST);
      if (prevBlend) g.enable(g.BLEND); else g.disable(g.BLEND);
      g.blendFuncSeparate(prevSrcRGB, prevDstRGB, prevSrcA, prevDstA);
      g.blendEquationSeparate(prevEqRGB, prevEqA);
      g.clearColor(prevClear[0], prevClear[1], prevClear[2], prevClear[3]);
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

  const schedule = (delay = 120) => { clearTimeout(timer); timer = window.setTimeout(rebuild, delay); };
  map.on('moveend', () => schedule());
  map.on('zoomend', () => schedule(60));
  map.on('sourcedata', e => { if ((e as any).isSourceLoaded && (e as any).sourceDataType !== 'metadata' && map.getZoom() >= MIN_ZOOM) schedule(400); });
  map.on('style.load', () => { lastKey = ''; schedule(500); });

  return {
    setSun(l: LightState) {
      sun = { az: l.sunAz, alt: l.sunAlt };
      map.triggerRepaint();
      const key = Math.round(l.sunAz) + ':' + Math.round(l.sunAlt * 2);
      if (key !== lastKey) { lastKey = key; schedule(60); }
    },
  };
}
