// GPU dienos/nakties gaublio tekstūra: vienas fragment shader, ~1 ms kadrui.
// Diena: Esri World Imagery · Naktis: NASA VIIRS City Lights · Debesys: vakar dienos NOAA-20 VIIRS.
import type { LatLon } from './sun';

const Z = 3, N = 1 << Z, T = 256, S = N * T, R = Math.PI / 180;
const ymd = (n: number) => new Date(Date.now() - n * 864e5).toISOString().slice(0, 10);
type UrlFn = (z: number, x: number, y: number) => string;
const SRC: Record<'day' | 'night' | 'cloud', UrlFn> = {
  day: (z, x, y) => `https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/${z}/${y}/${x}`,
  night: (z, x, y) => `https://gibs.earthdata.nasa.gov/wmts/epsg3857/best/VIIRS_CityLights_2012/default/2012-01-01/GoogleMapsCompatible_Level8/${z}/${y}/${x}.jpg`,
  cloud: (z, x, y) => `https://gibs.earthdata.nasa.gov/wmts/epsg3857/best/VIIRS_NOAA20_CorrectedReflectance_TrueColor/default/${ymd(1)}/GoogleMapsCompatible_Level9/${z}/${y}/${x}.jpg`,
};

async function mosaic(fn: UrlFn): Promise<HTMLCanvasElement> {
  const c = document.createElement('canvas'); c.width = c.height = S;
  const g = c.getContext('2d')!;
  const jobs: Promise<void>[] = [];
  for (let x = 0; x < N; x++) for (let y = 0; y < N; y++)
    jobs.push(fetch(fn(Z, x, y)).then(r => (r.ok ? r.blob() : null)).then(b => (b ? createImageBitmap(b) : null))
      .then(img => { if (img) { g.drawImage(img, x * T, y * T); img.close(); } }).catch(() => {}));
  await Promise.all(jobs);
  return c;
}

const VS = 'attribute vec2 p; varying vec2 v; void main(){ v = vec2(p.x*.5+.5, .5-p.y*.5); gl_Position = vec4(p,0.,1.); }';
const FS = `precision highp float;
uniform sampler2D uDay, uNight, uCloud; uniform vec3 uSun; uniform vec2 uTx; varying vec2 v;
const float PI = 3.14159265;
float sinh_(float x){ return .5*(exp(x)-exp(-x)); }
float cloudAt(vec2 uv){ vec3 k = texture2D(uCloud, uv).rgb; float mn = min(k.r,min(k.g,k.b)), mx = max(k.r,max(k.g,k.b));
  return clamp((mn-.686)/.235,0.,1.) * (1.-clamp((mx-mn)/.176,0.,1.)); }
void main(){
  float lat = atan(sinh_(PI*(1.-2.*v.y))), lon = (v.x*2.-1.)*PI;
  vec3 n = vec3(cos(lat)*cos(lon), cos(lat)*sin(lon), sin(lat));
  float s = dot(n, uSun);
  vec3 day = texture2D(uDay, v).rgb, night = texture2D(uNight, v).rgb;
  float c = 0.;
  for (int i=-1;i<=1;i++) for (int j=-1;j<=1;j++) c += cloudAt(v + vec2(float(i),float(j))*uTx*1.6);
  c = c/9. * clamp((62.-abs(degrees(lat)))/15.,0.,1.) * .85;
  if (min(day.r,min(day.g,day.b)) > .667) c *= .3;
  float t = smoothstep(-.21, .07, s);
  float lit = .35 + .65*clamp(s*3.+.2, 0., 1.);
  float dusk = max(0., 1.-abs(s+.03)/.09);
  float water = smoothstep(.02, .09, day.b-day.r) * (1.-c);
  vec3 d = mix(day, vec3(.97,.98,1.), c) * lit * vec3(1.+dusk*.35, 1.+dusk*.05, 1.-dusk*.25);
  d += vec3(1.,.93,.8) * (pow(max(s,0.),60.)*.45 + pow(max(s,0.),8.)*.06) * water;
  vec3 nl = vec3(night.r*1.25+day.r*.05, night.g*1.05+day.g*.06, night.b*.7+day.b*.11+.024);
  nl = nl*(1.-c*.6) + c*vec3(.086,.10,.15);
  gl_FragColor = vec4(mix(nl, d, t), 1.);
}`;

export async function createDayNight(canvas: HTMLCanvasElement): Promise<(sp: LatLon) => void> {
  canvas.width = canvas.height = S;
  const gl = canvas.getContext('webgl', { preserveDrawingBuffer: true, antialias: false, alpha: false });
  if (!gl) throw new Error('WebGL unavailable');
  const [day, night, cloud] = await Promise.all([mosaic(SRC.day), mosaic(SRC.night), mosaic(SRC.cloud)]);
  const sh = (type: number, src: string) => {
    const s = gl.createShader(type)!; gl.shaderSource(s, src); gl.compileShader(s);
    if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s) || 'shader');
    return s;
  };
  const pr = gl.createProgram()!;
  gl.attachShader(pr, sh(gl.VERTEX_SHADER, VS)); gl.attachShader(pr, sh(gl.FRAGMENT_SHADER, FS));
  gl.bindAttribLocation(pr, 0, 'p'); gl.linkProgram(pr); gl.useProgram(pr);
  gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
  gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 1, -1, -1, 1, 1, 1]), gl.STATIC_DRAW);
  gl.enableVertexAttribArray(0); gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
  ([['uDay', day], ['uNight', night], ['uCloud', cloud]] as const).forEach(([name, img], i) => {
    gl.activeTexture(gl.TEXTURE0 + i); gl.bindTexture(gl.TEXTURE_2D, gl.createTexture());
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGB, gl.RGB, gl.UNSIGNED_BYTE, img);
    gl.uniform1i(gl.getUniformLocation(pr, name), i);
    img.width = img.height = 0;
  });
  gl.uniform2f(gl.getUniformLocation(pr, 'uTx'), 1 / S, 1 / S);
  const uSun = gl.getUniformLocation(pr, 'uSun');
  gl.viewport(0, 0, S, S);
  return sp => {
    const d = sp.lat * R, l = sp.lon * R;
    gl.uniform3f(uSun, Math.cos(d) * Math.cos(l), Math.cos(d) * Math.sin(l), Math.sin(d));
    gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
  };
}
