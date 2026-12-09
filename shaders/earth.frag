// Photoreal Earth seen from space, ray-cast per pixel.
//
// Surface (uStyle 0): NASA Blue Marble NG albedo, VIIRS Black Marble city
// lights, Mapterhorn relief normals, MODIS water mask (GGX sun glint), 8K
// clouds with cast shadows. uStyle 1: the street map's stylized vector
// palette, lit per pixel by the sun (light by day, the same hues deeper at
// night; classes read from the same albedo, water mask and relief), with
// mountains tinted by height, sculptural hillshade, no clouds. Sky: single-scattering Rayleigh + Mie + ozone
// atmosphere (Chapman-function transmittance), so the twilight band,
// red limb sunsets and the blue rim come from the physics rather than
// hand-picked colours. Background: Milky Way in galactic coordinates,
// rotated with sidereal time. HDR → ACES filmic → sRGB, dithered.
//
// The Moon: its true direction, phase and (near side) face from the
// ELP-2000/82 ephemeris, drawn closer than it is (MOON_SHOW Earth radii) so
// it can be seen around the globe. Its true position casts the eclipses:
// the Moon's umbra and penumbra on the Earth, the Earth's on the Moon.
//
// Textures are mip atlases (see tool/earth_textures.py): level 0 is the top
// W×W/2, level k ≥ 1 sits at x = W(1 − 2^(1−k)), y = W/2. Levels are chosen
// analytically from the pixel footprint, so nothing shimmers and the ±180°
// seam never shows.
#version 460 core
#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uCenterPx;   // globe centre on screen, logical px
uniform float uRadius;    // globe radius, logical px
uniform float uCamDist;   // eye → tangent plane, logical px
uniform vec3 uEast;       // camera basis, Earth-fixed
uniform vec3 uNorth;
uniform vec3 uUp;
uniform vec3 uSun;        // unit vector to the sun, Earth-fixed
uniform vec3 uGalX;       // Earth-fixed → galactic rotation rows
uniform vec3 uGalY;
uniform vec3 uGalZ;
uniform float uPxScale;   // logical px per device px
uniform float uTexW;      // colour/sky level-0 width (8192 or 4096)
uniform float uStarsW;    // stars level-0 width
uniform float uExposure;
uniform float uStarGain;
uniform float uReliefGain;
uniform vec3 uMoon;       // unit vector to the Moon, Earth-fixed
uniform float uMoonDist;  // Earth centre → Moon centre, Earth radii (true)
uniform vec3 uMoonNorth;  // the Moon's north, perpendicular to uMoon
uniform vec3 uSunE;       // unit vector to the Sun, exact (eclipses)
uniform float uSunDist;   // Earth centre → Sun, Earth radii
uniform float uSunRad;    // angular radius of the Sun, radians
uniform float uMoonOn;    // 1 once the Moon's map has loaded
uniform float uStyle;     // 0 the photo, 1 the stylized vector palette
uniform sampler2D uColor;  // sRGB albedo
uniform sampler2D uClouds; // cloud cover (greyscale)
uniform sampler2D uLights; // 0 water, else 40 + 215·lights^(1/2.2) (half res.)
uniform sampler2D uRelief; // 0 water, else 1 + h/30 m (half resolution)
uniform sampler2D uStars;  // galactic panorama
uniform sampler2D uBorders; // distance to land borders: 32 per texel (180°/2048)
uniform sampler2D uMoonMap; // LRO colour map of the Moon (NASA SVS)

out vec4 fragColor;

const float PI = 3.14159265359;
const float TAU = 6.28318530718;
const float EARTH_M = 6371000.0;

// Atmosphere in Earth radii. Scale heights are stretched ×1.6 so the shell
// reads at globe scale; optical depths stay physical.
const float HR = 0.00201;  // Rayleigh scale height (8 km × 1.6)
const float HM = 0.000301; // Mie scale height (1.2 km × 1.6)
const float RA = 1.0141;   // top of atmosphere (7 HR)
const vec3 TAU_R = vec3(0.0464, 0.108, 0.2648);  // vertical Rayleigh depth
const vec3 TAU_O = vec3(0.00975, 0.0282, 0.0013); // ozone absorption
const float TAU_M = 0.021;  // Mie scattering (clear air)
const float TAU_MX = 0.024; // Mie extinction
// Aerial perspective over the disc, as a fraction of the physical value:
// satellite "true colour" removes most Rayleigh haze; the limb keeps it all.
const float AERIAL = 0.42;
const float G_MIE = 0.76;
const float SUN_E = 22.0;   // solar irradiance, scene units
const int STEPS = 14;
const float MOON_R = 0.272710;  // true radius, Earth radii
const float MOON_SHOW = 16.0;   // drawn this far out (beyond the farthest eye)
const float MOON_SHOW_R = MOON_R; // at its true size
const float ECLIPSE_COS = 0.99956; // Sun–Moon within 1.7°: an eclipse is possible

float hash12(vec2 p) {
  vec3 p3 = fract(vec3(p.xyx) * 0.1031);
  p3 += dot(p3, p3.yzx + 33.33);
  return fract((p3.x + p3.y) * p3.z);
}

// ── atlas sampling ──────────────────────────────────────────────────────────

vec2 atlasUV(vec2 uv, float k, float w) {
  float s = exp2(-k);
  vec2 size = vec2(w, 0.5 * w) * s;
  vec2 origin = k < 0.5 ? vec2(0.0) : vec2(w * (1.0 - 2.0 * s), 0.5 * w);
  vec2 px = clamp(uv * size, vec2(0.5), size - vec2(0.5));
  return (origin + px) / vec2(w, 0.75 * w);
}

vec4 colorAt(vec2 uv, float lod) {
  float l = clamp(lod, 0.0, log2(uTexW) - 4.0);
  float k = floor(l);
  return mix(texture(uColor, atlasUV(uv, k, uTexW)),
             texture(uColor, atlasUV(uv, k + 1.0, uTexW)), l - k);
}

float cloudsAt(vec2 uv, float lod) {
  float l = clamp(lod, 0.0, log2(uTexW) - 4.0);
  float k = floor(l);
  return mix(texture(uClouds, atlasUV(uv, k, uTexW)).r,
             texture(uClouds, atlasUV(uv, k + 1.0, uTexW)).r, l - k);
}

// x: linear city lights, y: water fraction. [lod] is in colour-atlas units.
vec2 lightsAt(vec2 uv, float lod) {
  float w = 0.5 * uTexW;
  float l = clamp(lod - 1.0, 0.0, log2(w) - 4.0);
  float k = floor(l);
  float code = 255.0 * mix(texture(uLights, atlasUV(uv, k, w)).r,
                           texture(uLights, atlasUV(uv, k + 1.0, w)).r, l - k);
  return vec2(pow(clamp((code - 40.0) / 215.0, 0.0, 1.0), 2.2),
              1.0 - smoothstep(12.0, 28.0, code));
}

float heightAt(vec2 uv, float lod) {
  float w = 0.5 * uTexW;
  float l = clamp(lod, 0.0, log2(w) - 3.0);
  float k = floor(l);
  float code = 255.0 * mix(texture(uRelief, atlasUV(uv, k, w)).r,
                           texture(uRelief, atlasUV(uv, k + 1.0, w)).r, l - k);
  return max(code - 1.0, 0.0) * 30.0;
}

vec3 starsAt(vec2 uv, float lod) {
  float l = clamp(lod, 0.0, log2(uStarsW) - 4.0);
  float k = floor(l);
  return mix(texture(uStars, atlasUV(uv, k, uStarsW)).rgb,
             texture(uStars, atlasUV(uv, k + 1.0, uStarsW)).rgb, l - k);
}

// ── eclipses ───────────────────────────────────────────────────────────────

// Fraction of a disc of radius a covered by one of radius b, centres c apart.
float discOverlap(float a, float b, float c) {
  if (c >= a + b) return 0.0;
  if (c <= abs(a - b)) return b >= a ? 1.0 : (b * b) / (a * a);
  float a2 = a * a;
  float b2 = b * b;
  float c2 = c * c;
  float lens = a2 * acos(clamp((c2 + a2 - b2) / (2.0 * c * a), -1.0, 1.0)) +
               b2 * acos(clamp((c2 + b2 - a2) / (2.0 * c * b), -1.0, 1.0)) -
               0.5 * sqrt(max((-c + a + b) * (c + a - b) * (c - a + b) * (c + a + b), 0.0));
  return clamp(lens / (PI * a2), 0.0, 1.0);
}

// Angle between unit vectors, exact also for tiny angles (no acos).
float angleBetween(vec3 u, vec3 v) { return atan(length(cross(u, v)), dot(u, v)); }

// Sunlight the Moon leaves at Earth-fixed point p (Earth radii): 1 outside
// its shadow, 0 in the umbra. Angles in solar radii keep float precision.
float moonShadow(vec3 p) {
  vec3 v = uMoon * uMoonDist - p;
  float d = length(v);
  float rm = asin(MOON_R / d);
  float c = angleBetween(v / d, uSunE);
  return 1.0 - discOverlap(1.0, rm / uSunRad, c / uSunRad);
}

// Sunlight the Earth (and its atmosphere, +2 %) leaves at a point p on the
// Moon (Earth radii, Earth-fixed): the lunar eclipse.
float earthShadow(vec3 p) {
  float d = length(p);
  vec3 toSun = normalize(uSunE * uSunDist - p);
  float re = asin(min(1.02 / d, 1.0));
  float c = angleBetween(-p / d, toSun);
  return 1.0 - discOverlap(1.0, re / uSunRad, c / uSunRad);
}

// ── atmosphere ──────────────────────────────────────────────────────────────

// Column density toward the sun relative to the vertical column at the
// ground (Schüler 2012). x = R/H, h = altitude/H.
float chapman(float x, float h, float c) {
  float s = sqrt(x + h);
  if (c >= 0.0) return s / (s * c + 1.0) * exp(-h);
  float x0 = sqrt(1.0 - c * c) * (x + h);
  return 2.0 * sqrt(x0) * exp(min(x - x0, 30.0)) - s / (1.0 - s * c) * exp(-h);
}

// Sunlight transmittance at radius r (Earth radii), sun cosine c.
vec3 sunTransmit(float r, float c) {
  // Below the geometric horizon the planet blocks the sun; soften by ~0.5°.
  float horizon = -sqrt(max(1.0 - 1.0 / (r * r), 0.0));
  float lit = smoothstep(horizon - 0.009, horizon + 0.004, c);
  if (lit <= 0.0) return vec3(0.0);
  float cr = chapman(1.0 / HR, (r - 1.0) / HR, max(c, horizon));
  float cm = chapman(1.0 / HM, (r - 1.0) / HM, max(c, horizon));
  return lit * exp(-(TAU_R + TAU_O) * cr - TAU_MX * cm);
}

float phaseR(float mu) { return 0.0596831 * (1.0 + mu * mu); }

float phaseM(float mu) {
  float g2 = G_MIE * G_MIE;
  return 0.1193662 * (1.0 - g2) * (1.0 + mu * mu) /
         ((2.0 + g2) * pow(1.0 + g2 - 2.0 * G_MIE * mu, 1.5));
}

// In-scattered light along ro + rd·[t0, t1]; returns the transmittance of
// the segment in `trans`.
vec3 inScatter(vec3 ro, vec3 rd, float t0, float t1, vec3 sun, out vec3 trans) {
  float ds = (t1 - t0) / float(STEPS);
  float odR = 0.0;
  float odM = 0.0;
  vec3 sumR = vec3(0.0);
  vec3 sumM = vec3(0.0);
  for (int i = 0; i < STEPS; i++) {
    vec3 p = ro + rd * (t0 + (float(i) + 0.5) * ds);
    float r = length(p);
    float dR = exp(-(r - 1.0) / HR) * ds / HR;
    float dM = exp(-(r - 1.0) / HM) * ds / HM;
    odR += 0.5 * dR;
    odM += 0.5 * dM;
    vec3 t = exp(-(TAU_R + TAU_O) * odR - TAU_MX * odM) *
             sunTransmit(r, dot(p, sun) / r);
    sumR += t * dR;
    sumM += t * dM;
    odR += 0.5 * dR;
    odM += 0.5 * dM;
  }
  trans = exp(-(TAU_R + TAU_O) * odR - TAU_MX * odM);
  float mu = dot(rd, sun);
  return SUN_E * (sumR * TAU_R * phaseR(mu) + sumM * TAU_M * phaseM(mu));
}

// ── surface ─────────────────────────────────────────────────────────────────

vec3 srgbToLinear(vec3 c) { return pow(c, vec3(2.2)); }

float ggx(float nh, float a) {
  float a2 = a * a;
  float d = nh * nh * (a2 - 1.0) + 1.0;
  return a2 / (PI * d * d);
}

vec3 aces(vec3 x) {
  return clamp((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14), 0.0, 1.0);
}

// The scene-linear value aces() maps to display value y (its inverse).
vec3 invAces(vec3 y) {
  y = clamp(y, 0.0, 0.98);
  vec3 a = 2.51 - 2.43 * y;
  vec3 b = 0.03 - 0.59 * y;
  return (-b + sqrt(b * b + 0.56 * a * y)) / (2.0 * a);
}

// The map's mountain tint (AuroraMapStyle.reliefColor): tan uplands, brown
// and grey rock, snow on the highest peaks; nk = 1 for the night colours.
vec4 reliefTint(float h, float nk) {
  vec3 c0 = mix(vec3(196.0, 180.0, 138.0), vec3(43.0, 38.0, 28.0), nk) / 255.0;
  vec3 c1 = mix(vec3(196.0, 178.0, 134.0), vec3(43.0, 38.0, 28.0), nk) / 255.0;
  vec3 c2 = mix(vec3(168.0, 151.0, 127.0), vec3(38.0, 35.0, 33.0), nk) / 255.0;
  vec3 c3 = mix(vec3(162.0, 154.0, 144.0), vec3(41.0, 40.0, 44.0), nk) / 255.0;
  vec3 c4 = mix(vec3(180.0, 175.0, 172.0), vec3(44.0, 45.0, 51.0), nk) / 255.0;
  vec3 c5 = mix(vec3(246.0, 248.0, 251.0), vec3(63.0, 72.0, 86.0), nk) / 255.0;
  vec3 c6 = mix(vec3(255.0, 255.0, 255.0), vec3(70.0, 80.0, 100.0), nk) / 255.0;
  if (h < 500.0) return vec4(0.0);
  if (h < 1400.0) { float t = (h - 500.0) / 900.0; return vec4(mix(c0, c1, t), 0.24 * t); }
  if (h < 2400.0) { float t = (h - 1400.0) / 1000.0; return vec4(mix(c1, c2, t), mix(0.24, 0.38, t)); }
  if (h < 3600.0) { float t = (h - 2400.0) / 1200.0; return vec4(mix(c2, c3, t), mix(0.38, 0.44, t)); }
  if (h < 5400.0) { float t = (h - 3600.0) / 1800.0; return vec4(mix(c3, c4, t), mix(0.44, 0.5, t)); }
  if (h < 6400.0) { float t = (h - 5400.0) / 1000.0; return vec4(mix(c4, c5, t), mix(0.5, 0.7, t)); }
  float t = clamp((h - 6400.0) / 1200.0, 0.0, 1.0);
  return vec4(mix(c5, c6, t), mix(0.7, 0.85, t));
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  vec2 p = frag - uCenterPx;
  p.y = -p.y;

  // View space in Earth radii: globe at the origin, eye on +z.
  vec3 ro = vec3(0.0, 0.0, 1.0 + uCamDist / uRadius);
  vec3 rdv = normalize(vec3(p, -uCamDist));
  vec3 rd = rdv.x * uEast + rdv.y * uNorth + rdv.z * uUp; // Earth-fixed
  vec3 eye = ro.z * uUp;
  float apx = uPxScale / length(vec3(p, uCamDist)); // radians per device px

  float b = dot(eye, rd);
  float miss = sqrt(max(dot(eye, eye) - b * b, 0.0)); // closest approach
  float hGround = b * b - (dot(eye, eye) - 1.0);
  float hAtmo = b * b - (dot(eye, eye) - RA * RA);
  bool hit = hGround > 0.0 && -b > 0.0;

  // Background: Milky Way + stars, plus the sun's disk and glare.
  vec3 g = vec3(dot(uGalX, rd), dot(uGalY, rd), dot(uGalZ, rd));
  vec2 guv = vec2(0.5 - atan(g.y, g.x) / TAU, 0.5 + asin(clamp(g.z, -1.0, 1.0)) / PI);
  vec3 stars = srgbToLinear(starsAt(guv, log2(apx * uStarsW / TAU)));
  float lum = dot(stars, vec3(0.2126, 0.7152, 0.0722));
  vec3 space = mix(vec3(lum), stars, 0.55) * uStarGain;
  float mu = dot(rd, uSun);
  float disk = smoothstep(0.99996, 0.99999, mu);
  vec3 sunGlow = SUN_E * (disk * 400.0 + 0.0025 * pow(max(mu, 0.0), 900.0) +
                          0.0004 * pow(max(mu, 0.0), 60.0)) * vec3(1.0, 0.96, 0.9);

  vec3 color = space + sunGlow;

  // The Moon, behind everything but the stars and the Sun.
  if (uMoonOn > 0.5) {
    vec3 mc = uMoon * MOON_SHOW;
    vec3 oc = eye - mc;
    float mb = dot(oc, rd);
    float mq = max(dot(oc, oc) - mb * mb, 0.0); // squared miss distance
    float pxM = -mb * apx;                       // Earth radii per device px
    if (mb < 0.0 && sqrt(mq) < MOON_SHOW_R + 2.0 * pxM) {
      float rim = clamp((MOON_SHOW_R - sqrt(mq)) / pxM + 0.5, 0.0, 1.0);
      float tm = -mb - sqrt(max(MOON_SHOW_R * MOON_SHOW_R - mq, 0.0));
      vec3 nrm = normalize(eye + rd * tm - mc);
      // Near side to the Earth, north to the ecliptic pole.
      vec3 xm = -uMoon;
      vec3 ym = cross(uMoonNorth, xm);
      float mlat = asin(clamp(dot(nrm, uMoonNorth), -1.0, 1.0));
      vec2 muv = vec2(atan(dot(nrm, ym), dot(nrm, xm)) / TAU + 0.5, 0.5 - mlat / PI);
      vec3 malb = srgbToLinear(texture(uMoonMap, muv).rgb) * 0.5;
      float mu0 = dot(nrm, uSunE);
      float muV = max(dot(nrm, -rd), 0.0);
      // Lommel–Seeliger with a little Lambert: the Moon's flat bright limb.
      float lit = mu0 > 0.0 ? mix(mu0, 2.0 * mu0 / (mu0 + muV + 1e-3), 0.7) : 0.0;
      // Lunar eclipse: the Earth's penumbra and its red umbra.
      float sunLeft = 1.0;
      vec3 umbraGlow = vec3(0.0);
      if (dot(uMoon, uSunE) < -0.985) {
        sunLeft = earthShadow(uMoon * uMoonDist + nrm * MOON_R);
        umbraGlow = (1.0 - sunLeft) * smoothstep(0.0, 0.3, mu0) *
                    vec3(0.9, 0.3, 0.1) * 0.035;
      }
      // Earthshine: the dark side lit by the day side of the Earth.
      float earthFull = 0.5 * (1.0 + dot(uSunE, uMoon));
      vec3 earthshine = vec3(0.55, 0.65, 1.0) * 0.006 * earthFull;
      vec3 moonCol = malb / PI * SUN_E * (lit * sunLeft + umbraGlow + earthshine);
      color = mix(color, moonCol, rim);
    }
  }
  float coverage = 0.0;
  vec3 surface = vec3(0.0);
  vec3 trans = vec3(1.0);
  vec3 scatter = vec3(0.0);
  float aerial = 1.0;
  float eclView = 1.0; // daylight left by an eclipse where the ray meets the ground

  if (hAtmo > 0.0) {
    float tA0 = max(-b - sqrt(hAtmo), 0.0);
    float tA1 = -b + sqrt(hAtmo);
    if (hit) {
      float t = -b - sqrt(hGround);
      tA1 = t;
      vec3 w = normalize(eye + rd * t); // surface normal = position
      float lat = asin(clamp(w.z, -1.0, 1.0));
      float cosLat = max(cos(lat), 0.02);
      vec2 uv = vec2(atan(w.y, w.x) / TAU + 0.5, 0.5 - lat / PI);
      float cosV = max(dot(w, -rd), 0.0);
      float lod = log2(t * apx * uTexW / TAU * inversesqrt(max(cosV, 0.04)) *
                       inversesqrt(cosLat));

      vec3 photo = colorAt(uv, lod).rgb;
      vec3 albedo = srgbToLinear(photo);

      // Country borders: soft opacity (0.15–0.35), growing gently with zoom.
      float bTexel = texture(uBorders, uv).r * (255.0 / 32.0);
      float pxPerTexel = (PI / 2048.0) / (t * apx) * uPxScale * sqrt(max(cosV, 0.04));
      float bPx = bTexel * pxPerTexel;
      float bLine = max(1.0 - smoothstep(0.25, 1.05, bPx), 0.32 * (1.0 - smoothstep(0.0, 3.0, bPx)));
      float border = bLine * mix(0.15, 0.35, smoothstep(260.0, 1500.0, uRadius)) *
                     smoothstep(0.1, 0.4, cosV) * step(bTexel, 7.9);
      albedo = mix(albedo, vec3(0.78, 0.76, 0.70), border);
      vec2 lw = lightsAt(uv, lod);
      float water = lw.y;
      float lights = lw.x;
      float glow = lightsAt(uv, lod + 3.0).x;

      vec3 east = normalize(vec3(-w.y, w.x, 0.0) + vec3(1e-6, 0.0, 0.0));
      vec3 north = cross(w, east);

      // Relief normal from the DEM (forward differences at this level).
      vec3 n = w;
      vec2 slope = vec2(0.0);
      if (water < 0.99) {
        float lr = lod - 1.0;
        float stepU = exp2(max(floor(lr), 0.0) + 1.0) / uTexW;
        float h0 = heightAt(uv, lr);
        float hE = heightAt(uv + vec2(stepU, 0.0), lr);
        float hN = heightAt(uv - vec2(0.0, 2.0 * stepU), lr);
        float dxE = stepU * TAU * EARTH_M * cosLat;
        float dyN = 2.0 * stepU * PI * EARTH_M;
        slope = vec2(hE - h0, hN - h0) / vec2(dxE, dyN) * uReliefGain;
        n = normalize(w - slope.x * east - slope.y * north);
      }

      float cs = dot(w, uSun);
      // Solar eclipse: the Moon's shadow on the ground and the clouds.
      float ecl = dot(uMoon, uSunE) > ECLIPSE_COS ? moonShadow(w) : 1.0;
      // Squared: the filmic curve hides a half-covered Sun, while from space
      // (DSCOVR) the inner penumbra reads as a clear dark smudge.
      ecl *= ecl;
      eclView = 0.12 + 0.88 * ecl;
      // City lights: on through civil twilight (and in totality).
      float night = smoothstep(0.02, -0.10, cs);
      night = max(night, smoothstep(0.75, 0.995, 1.0 - ecl));
      // Lights are a view from orbit: fade them out on the way down so the
      // handover to the map never shows pixelated blobs (matches the map's
      // city-lights fade between z3 and z5).
      float lightsFade = 1.0 - smoothstep(700.0, 1400.0, uRadius);

      if (uStyle < 1.0) {
        vec3 tSun = sunTransmit(1.0, cs) * ecl;
        vec3 tCloudTop = sunTransmit(1.0016, cs) * ecl; // ~10 km: lit a little longer
        float cloud = smoothstep(0.06, 0.95, cloudsAt(uv, lod));

        // Cloud shadows: the cloud deck sits ~9 km up along the sun ray.
        float sunUp = max(cs, 0.12);
        vec2 shift = 0.0014 * vec2(dot(uSun, east), dot(uSun, north)) / sunUp;
        float shadow = smoothstep(0.06, 0.95, cloudsAt(uv + vec2(shift.x / (TAU * cosLat), -shift.y / PI), lod));

        // Sky light (blue fill) fading through twilight.
        vec3 ambient = SUN_E * vec3(0.010, 0.017, 0.032) * smoothstep(-0.12, 0.35, cs) * eclView;
        vec3 direct = SUN_E * tSun * (1.0 - 0.78 * shadow);

        // Land / ocean.
        float nl = max(dot(n, uSun), 0.0);
        vec3 ground = albedo / PI * (direct * nl + ambient);
        if (water > 0.0) {
          vec3 hv = normalize(uSun - rd);
          float nh = max(dot(w, hv), 0.0);
          float nv = max(cosV, 1e-3);
          float fres = 0.02 + 0.98 * pow(1.0 - nv, 5.0);
          float spec = ggx(nh, 0.28) * fres / (4.0 * nv) ;
          vec3 skyRefl = SUN_E * vec3(0.012, 0.022, 0.045) * smoothstep(-0.1, 0.4, cs);
          vec3 ocean = albedo / PI * (direct * max(cs, 0.0) + ambient) * (1.0 - fres) +
                       direct * spec * step(0.0, cs) + skyRefl * fres;
          ground = mix(ground, ocean, water);
        }

        // City lights, dimmed and diffused by cloud.
        vec3 lampColor = mix(vec3(1.0, 0.55, 0.22), vec3(1.0, 0.82, 0.6), clamp(lights * 3.0, 0.0, 1.0));
        vec3 emission = 3.4 * lights * lampColor * night * lightsFade;
        ground += emission * (1.0 - 0.85 * cloud);
        ground += border * night * vec3(0.07, 0.06, 0.045); // faint at night

        // Cloud tops: bright, forward-scattering, lit after ground sunset.
        float wrap = clamp((cs + 0.08) / 1.08, 0.0, 1.0);
        vec3 cloudCol = 0.85 / PI * (SUN_E * tCloudTop * wrap + ambient * 1.4);
        cloudCol += 0.9 * glow * vec3(1.0, 0.6, 0.3) * night * lightsFade;
        surface = mix(ground, cloudCol, cloud);
      }

      // The stylized vector palette, as the street map draws it, lit by the
      // same sun as the photo: the map's daylight atlas (stone land, green
      // woods and grass, sand deserts, white glaciers, sky-blue water) under
      // real sunlight, reddened and fading to the terminator, and on the
      // night side the map's night hues, dark as the photo's night but
      // never black; tan, rock and snow on the mountains by height,
      // sculptural relief lit from the sun's azimuth, warm city lights.
      if (uStyle > 0.0) {
        float bl = dot(photo, vec3(0.299, 0.587, 0.114));
        float bmax = max(photo.r, max(photo.g, photo.b));
        float bsat = (bmax - min(photo.r, min(photo.g, photo.b))) / max(bmax, 1e-3);
        float warm = photo.r - photo.b;
        float hgt = heightAt(uv, lod - 1.0);
        float iceW = smoothstep(0.52, 0.76, bl) * (1.0 - smoothstep(0.14, 0.34, bsat)) *
                     (1.0 - smoothstep(0.04, 0.12, warm));
        iceW = max(iceW, smoothstep(6200.0, 7400.0, hgt) * smoothstep(0.32, 0.5, bl));
        float sandW = smoothstep(0.28, 0.46, bl) * smoothstep(0.05, 0.15, warm) * (1.0 - iceW);
        float forestW = smoothstep(0.0, 0.05, photo.g - photo.r) *
                        (1.0 - smoothstep(0.2, 0.36, bl)) * (1.0 - iceW);
        float meadowW = smoothstep(-0.03, 0.02, photo.g - photo.r) *
                        (1.0 - forestW) * (1.0 - sandW) * (1.0 - iceW) * 0.75;

        // Day (d) and night (n) colours, 0–255 sRGB, as the map's tables
        // (AuroraMapStyle.groundColors; night hues at its nightDepth).
        vec3 pd = vec3(232.0, 227.0, 215.0);
        vec3 pn = vec3(36.0, 42.0, 56.0);
        pd = mix(pd, vec3(183.0, 217.0, 150.0), meadowW); pn = mix(pn, vec3(41.0, 72.0, 51.0), meadowW);
        pd = mix(pd, vec3(154.0, 196.0, 134.0), forestW); pn = mix(pn, vec3(31.0, 63.0, 45.0), forestW);
        pd = mix(pd, vec3(240.0, 222.0, 172.0), sandW);   pn = mix(pn, vec3(74.0, 66.0, 49.0), sandW);
        pd = mix(pd, vec3(243.0, 247.0, 251.0), iceW);    pn = mix(pn, vec3(86.0, 100.0, 122.0), iceW);
        pd /= 255.0;
        pn *= 0.72 / 255.0;
        // The albedo's own variation as a light texture (tool/ground_tiles.py
        // draws the region view's tiles the same way).
        float mean = mix(mix(mix(mix(0.30, 0.22, meadowW), 0.12, forestW), 0.50, sandW), 0.80, iceW);
        float tex = mix(1.0, clamp(bl / max(mean, 0.05), 0.7, 1.3), 0.25);
        pd *= tex;
        pn *= tex;
        vec4 rd0 = reliefTint(hgt, 0.0);
        vec4 rn0 = reliefTint(hgt, 1.0);
        pd = mix(pd, rd0.rgb, rd0.a * (1.0 - iceW));
        pn = mix(pn, rn0.rgb, rn0.a * (1.0 - iceW));

        // Hillshade: the relief normal, steeper still, lit from the sun's
        // azimuth 45° up (north-west where the sun stands overhead): lilac
        // shade and warm light by day, ink shade and a moonlit rim at night.
        vec3 ns = normalize(w - (slope.x * east + slope.y * north) * 2.0);
        vec3 sunH = uSun - w * cs;
        float sunHL = length(sunH);
        vec3 nw = normalize(north - east);
        vec3 az = normalize(mix(nw, sunH / max(sunHL, 1e-4), smoothstep(0.03, 0.2, sunHL)));
        vec3 L = normalize(w + az);
        float shade = dot(ns, L) / dot(w, L);
        float dark = clamp((1.0 - shade) * 1.6, 0.0, 1.0);
        float lift = clamp((shade - 1.0) * 1.6, 0.0, 1.0);
        pd = mix(pd, vec3(70.0, 80.0, 114.0) / 255.0, dark * 0.45);
        pd = mix(pd, vec3(1.0, 0.99, 0.95), lift * 0.35);
        pn = mix(pn, vec3(3.0, 6.0, 11.0) / 255.0, dark * 0.6);
        pn = mix(pn, vec3(0.42, 0.5, 0.64), lift * 0.12);

        // Water: open sea, lighter within a few pixels of land. From orbit
        // the ocean is the darkest thing on the day side (Blue Marble, EPIC):
        // deep navy, never the map's pale sky blue, which only fades in on
        // the way down so the handover to the street map (radius ~1200 px)
        // has no colour jump.
        float coastal = smoothstep(0.02, 0.45, 1.0 - lightsAt(uv, lod + 2.5).y);
        vec3 seaMap = mix(vec3(125.0, 181.0, 227.0), vec3(141.0, 193.0, 234.0), coastal);
        vec3 seaOrbit = mix(vec3(14.0, 38.0, 82.0), vec3(24.0, 62.0, 112.0), coastal);
        vec3 seaDay = mix(seaOrbit, seaMap, smoothstep(650.0, 1200.0, uRadius));
        pd = mix(pd, seaDay / 255.0, water);
        pn = mix(pn, mix(vec3(19.0, 41.0, 74.0), vec3(27.0, 59.0, 97.0), coastal) * (0.72 / 255.0), water);
        pd = mix(pd, vec3(154.0, 143.0, 179.0) / 255.0, border * 1.15);
        pn = mix(pn, vec3(110.0, 122.0, 146.0) / 255.0, border * 0.8);

        // Sunlight as the photo gets it (normalised to a high sun): the
        // atmosphere's reddening and the cosine fall-off to the terminator,
        // a little sky light into twilight; the night colours beyond.
        vec3 tS = sunTransmit(1.0, cs) * ecl / sunTransmit(1.0, 1.0);
        vec3 sunLit = tS * smoothstep(-0.04, 0.6, cs) +
                      vec3(0.06, 0.08, 0.12) * smoothstep(-0.1, 0.3, cs) * eclView;
        float nightSide = smoothstep(0.08, -0.18, cs);
        nightSide = max(nightSide, 0.85 * smoothstep(0.75, 0.995, 1.0 - ecl));
        vec3 lin = pow(pd, vec3(2.2)) * sunLit + pow(pn, vec3(2.2)) * nightSide;
        vec3 col = pow(lin, vec3(1.0 / 2.2));

        // Sun glint on water only: a wind-roughened sea seen from orbit is a
        // broad, faint sheen (GGX, roughness 0.32) that Fresnel and the
        // geometry term stretch and brighten a little towards the limb. No
        // hard dot, and none on land (water mask squared keeps coasts clean).
        vec3 hv = normalize(uSun - rd);
        float nh = max(dot(w, hv), 0.0);
        float gl = max(cs, 0.0);
        float gv = max(cosV, 1e-3);
        float vh = max(dot(-rd, hv), 0.0);
        float gF = 0.02 + 0.98 * pow(1.0 - vh, 5.0);
        const float GK = 0.16; // Smith-Schlick k for roughness 0.32
        float gG = gl / (gl * (1.0 - GK) + GK) * gv / (gv * (1.0 - GK) + GK);
        float glint = ggx(nh, 0.32) * gF * gG / (4.0 * gv);
        glint = min(glint * 7.0, 0.3) * smoothstep(0.0, 0.08, cs);
        col += vec3(1.0, 0.95, 0.86) * glint * water * water * ecl *
               (1.0 - smoothstep(650.0, 1200.0, uRadius) * 0.6);
        vec3 lamp = mix(vec3(1.0, 0.62, 0.3), vec3(1.0, 0.85, 0.62), clamp(lights * 3.0, 0.0, 1.0));
        col += lamp * (lights * 1.6 + 0.35 * glow) * night * lightsFade;

        // Display colour → scene-linear, so the tone curve gives it back.
        vec3 styl = invAces(pow(clamp(col, 0.0, 0.98), vec3(2.2))) / uExposure;
        surface = mix(surface, styl, uStyle);
      }

      // ── holographic lat/lon graticule ─────────────────────────────────────
      // A faint emerald-turquoise 10° wireframe that follows the sphere:
      // hairline antialiased lines with a soft glow, a slightly stronger
      // equator and 0°/180° meridians, small crosshair ticks. Meridians fade
      // out past ±75° so no web forms at the poles; the whole grid fades
      // away on the dive (space zoom ~2.5→3.5) and dims over city lights.
      float lon = atan(w.y, w.x);
      // Device pixels per radian on the surface (t·apx is rad/px, stretched
      // by 1/cosV towards the limb) — the same footprint the borders use.
      float pxPerRad = sqrt(max(cosV, 0.04)) / max(t * apx, 1e-6);
      const float GRID = PI / 18.0; // 10°
      float dLatPx = abs(fract(lat / GRID + 0.5) - 0.5) * GRID * pxPerRad;
      float dLonPx = abs(fract(lon / GRID + 0.5) - 0.5) * GRID * cosLat * pxPerRad;
      // Meridians converge at the poles: resolve fade + a gentle polar fade.
      float lonResolve = smoothstep(1.5, 4.0, GRID * cosLat * pxPerRad);
      float polarFade = 1.0 - smoothstep(72.0, 80.0, abs(lat) * 180.0 / PI);
      float lineLat = 1.0 - smoothstep(0.2, 0.8, dLatPx);
      float lineLon = (1.0 - smoothstep(0.2, 0.8, dLonPx)) * lonResolve * polarFade;
      float glowLat = exp(-dLatPx * dLatPx / 9.0);
      float glowLon = exp(-dLonPx * dLonPx / 9.0) * lonResolve * polarFade;
      // Crosshair ticks: the lines brighten briefly around each intersection.
      float tick = max(lineLat * (1.0 - smoothstep(1.0, 4.0, dLonPx)) * polarFade,
                       lineLon * (1.0 - smoothstep(1.0, 4.0, dLatPx)));
      // Equator, prime meridian and antimeridian read a little stronger.
      float axis = max(1.0 - smoothstep(0.0, 2.0, abs(lat) * pxPerRad),
                   max(1.0 - smoothstep(0.0, 2.0, abs(lon) * pxPerRad),
                       1.0 - smoothstep(0.0, 2.0, abs(abs(lon) - PI) * pxPerRad)));
      float gridA = (max(lineLat, lineLon) * 0.5 +
                     max(glowLat, glowLon) * 0.10 +
                     tick * 0.30 +
                     axis * max(lineLat, lineLon) * 0.25) *
                    smoothstep(0.06, 0.35, cosV);
      // Fade out on the way down (radius ≈ 115·2^zoom px): gone by the
      // handover to the street map, never over cities.
      float gridZoom = 1.0 - smoothstep(650.0, 1350.0, uRadius);
      // City lights stay the star of the night side: the grid is only a
      // whisper there, cleanly readable by day.
      float gridDim = 1.0 - 0.65 * clamp(lights * 2.5, 0.0, 1.0) * night;
      surface += vec3(0.16, 0.85, 0.64) * gridA * gridZoom * gridDim *
                 mix(0.14, 0.06, night);

      float edge = (1.0 - miss) * uRadius / uPxScale; // device px inside limb
      coverage = clamp(edge + 0.5, 0.0, 1.0);
      aerial = mix(AERIAL, 1.0, pow(1.0 - cosV, 4.0));
      // The stylized globe stays crisp: haze only towards the limb glow.
      // A thin Rayleigh rim, not a milky ring.
      float rimHaze = smoothstep(0.62, 1.0, 1.0 - cosV);
      aerial = mix(aerial, 0.012 + 0.9 * rimHaze * rimHaze * rimHaze, uStyle);
    }
    scatter = inScatter(eye, rd, tA0, tA1, uSun, trans) * eclView;
    trans = mix(vec3(1.0), trans, aerial);
    scatter *= aerial;
  }

  vec3 bg = color * (hit ? vec3(1.0) : trans);
  color = mix(bg, surface * trans, coverage) + scatter;

  vec3 mapped = aces(color * uExposure);
  // ACES flattens bright deserts; restore a little chroma after the curve.
  mapped = clamp(mix(vec3(dot(mapped, vec3(0.2126, 0.7152, 0.0722))), mapped, 1.12), 0.0, 1.0);
  vec3 srgb = pow(mapped, vec3(1.0 / 2.2));
  srgb += (hash12(frag + fract(uCamDist)) - 0.5) / 255.0;
  fragColor = vec4(srgb, 1.0);
}
