// GPU dienos/nakties/debesų sluoksnis virš palydovo: skaidrus dieną (kraunasi ryškios Esri plytelės),
// tamsus su NASA VIIRS miestų šviesomis naktį ir subtiliais NOAA-20 debesimis.
import type { LatLon } from './sun';

const Z = 3, N = 1 << Z, T = 256, S = N * T, R = Math.PI / 180;
const ymd = (n: number) => new Date(Date.now() - n * 864e5).toISOString().slice(0, 10);
type UrlFn = (z: number, x: number, y: number) => string;
const nightUrl: UrlFn = (z, x, y) =>
  `https://gibs.earthdata.nasa.gov/wmts/epsg3857/best/VIIRS_CityLights_2012/default/2012-01-01/GoogleMapsCompatible_Level8/${z}/${y}/${x}.jpg`;
const cloudUrl = (date: string): UrlFn => (z, x, y) =>
  `https://gibs.earthdata.nasa.gov/wmts/epsg3857/best/VIIRS_NOAA20_CorrectedReflectance_TrueColor/default/${date}/GoogleMapsCompatible_Level9/${z}/${y}/${x}.jpg`;

async function pickCloudDate(): Promise<string> {
  for (const d of [ymd(1), ymd(2)]) {
    try { const r = await fetch(cloudUrl(d)(1, 0, 0), { method: 'HEAD' }); if (r.ok) return d; } catch {}
  }
  return ymd(1);
}

async function mosaic(fn: UrlFn): Promise<HTMLCanvasElement> {
  const c = document.createElement('canvas'); c.width = c.height = S;
  const g = c.getContext('2d')!;
  const queue: [number, number][] = [];
  for (let x = 0; x < N; x++) for (let y = 0; y < N; y++) queue.push([x, y]);
  // Ribojam lygiagrečius NASA GIBS užklausų srautus (6/mozaikai), kad neužkimštų Esri/vektoriaus tinklo ir Android RAM
  const worker = async () => {
    for (let item = queue.pop(); item; item = queue.pop()) {
      const [x, y] = item;
      try {
        const r = await fetch(fn(Z, x, y));
        if (!r.ok) continue;
        const img = await createImageBitmap(await r.blob());
        g.drawImage(img, x * T, y * T);
        img.close();
      } catch {}
    }
  };
  await Promise.all(Array.from({ length: 6 }, worker));
  return c;
}

const VS = 'attribute vec2 p; varying vec2 v; void main(){ v = vec2(p.x*.5+.5, .5-p.y*.5); gl_Position = vec4(p,0.,1.); }';
const FS = `precision highp float;
uniform sampler2D uNight, uCloud; uniform vec3 uSun; uniform vec2 uTx; varying vec2 v;
const float PI = 3.14159265;
float sinh_(float x){ return .5*(exp(x)-exp(-x)); }
float cloudAt(vec2 uv){ vec3 k = texture2D(uCloud, uv).rgb; float mn = min(k.r,min(k.g,k.b)), mx = max(k.r,max(k.g,k.b));
  return clamp((mn-.72)/.22,0.,1.) * (1.-clamp((mx-mn)/.11,0.,1.)); }
void main(){
  float lat = atan(sinh_(PI*(1.-2.*v.y))), lon = (v.x*2.-1.)*PI;
  vec3 n = vec3(cos(lat)*cos(lon), cos(lat)*sin(lon), sin(lat));
  float s = dot(n, uSun);
  vec3 night = texture2D(uNight, v).rgb;
  float c = (cloudAt(v)*2. + cloudAt(v+vec2(uTx.x,0.)*.6) + cloudAt(v-vec2(uTx.x,0.)*.6)
    + cloudAt(v+vec2(0.,uTx.y)*.6) + cloudAt(v-vec2(0.,uTx.y)*.6)) / 6.;
  c *= clamp((62.-abs(degrees(lat)))/15.,0.,1.) * .42;

  float t = smoothstep(-.21, .07, s);
  float shade = (1. - clamp(s*3.+.2, 0., 1.)) * .42;
  float dusk = max(0., 1.-abs(s+.03)/.09);

  float duskA = dusk * .26;
  float termA = clamp(shade + duskA, 0., .62);
  vec3 termRgb = mix(vec3(.02,.05,.14), vec3(.95,.42,.14), duskA / max(termA, .001));
  float dayCloudA = c * t;
  vec3 dayCloudRgb = mix(vec3(.96,.97,1.), vec3(1.,.76,.58), dusk * .65);
  float dayA = dayCloudA + termA * (1. - dayCloudA);
  vec3 dayRgb = dayA > .001 ? (dayCloudRgb * dayCloudA + termRgb * termA * (1. - dayCloudA)) / dayA : vec3(0.);

  float nBaseA = .82;
  vec3 city = vec3(night.r*1.35, night.g*1.08, night.b*.65) * (1. - c*.55);
  float cityL = clamp(max(city.r, max(city.g, city.b)), 0., 1.);
  float nightA = mix(nBaseA, .96, cityL);
  vec3 nightRgb = clamp(vec3(.016,.039,.149) * (1. - cityL*.85) + city + c*vec3(.07,.09,.14), 0., 1.);

  float a = mix(nightA, dayA, t);
  vec3 rgb = a > .001 ? mix(nightRgb * nightA, dayRgb * dayA, t) / a : vec3(0.);
  gl_FragColor = vec4(rgb * a, a);
}`;

// Terminatorius piešiamas IŠKART (tuščios 1×1 tekstūros = tamsi naktis be šviesų/debesų), o NASA mozaikos kraunasi fone:
// pirma miestų šviesos, tada debesys; kiekvienai atėjus kviečiamas onTextures() → perpiešti. Anksčiau 5–10 s globusas rodė dieną visur.
export function createDayNight(canvas: HTMLCanvasElement, onTextures: () => void): (sp: LatLon) => void {
  canvas.width = canvas.height = S;
  const gl = canvas.getContext('webgl', { preserveDrawingBuffer: true, antialias: false, alpha: true, premultipliedAlpha: true });
  if (!gl) throw new Error('WebGL unavailable');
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
  const tex = (['uNight', 'uCloud'] as const).map((name, i) => {
    const t = gl.createTexture()!;
    gl.activeTexture(gl.TEXTURE0 + i); gl.bindTexture(gl.TEXTURE_2D, t);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGB, 1, 1, 0, gl.RGB, gl.UNSIGNED_BYTE, new Uint8Array(3));
    gl.uniform1i(gl.getUniformLocation(pr, name), i);
    return t;
  });
  const upload = (i: number, img: HTMLCanvasElement) => {
    gl.activeTexture(gl.TEXTURE0 + i); gl.bindTexture(gl.TEXTURE_2D, tex[i]);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGB, gl.RGB, gl.UNSIGNED_BYTE, img);
    img.width = img.height = 0; // atlaisvinam 16 MB 2D drobę
    onTextures();
  };
  gl.uniform2f(gl.getUniformLocation(pr, 'uTx'), 1 / S, 1 / S);
  const uSun = gl.getUniformLocation(pr, 'uSun');
  gl.viewport(0, 0, S, S);
  (async () => {
    const cDate = pickCloudDate();
    upload(0, await mosaic(nightUrl));
    upload(1, await mosaic(cloudUrl(await cDate)));
  })().catch(e => console.warn('day/night imagery unavailable', e));
  return sp => {
    const d = sp.lat * R, l = sp.lon * R;
    gl.uniform3f(uSun, Math.cos(d) * Math.cos(l), Math.cos(d) * Math.sin(l), Math.sin(d));
    gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
  };
}
