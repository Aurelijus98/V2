// Photoreal Earth seen from space, ray-cast per pixel.
//
// Surface: NASA Blue Marble NG albedo, VIIRS Black Marble city lights,
// Mapterhorn relief normals, MODIS water mask (GGX sun glint), 8K clouds
// with cast shadows. Sky: single-scattering Rayleigh + Mie + ozone
// atmosphere (Chapman-function transmittance), so the twilight band,
// red limb sunsets and the blue rim come from the physics rather than
// hand-picked colours. Background: Milky Way in galactic coordinates,
// rotated with sidereal time. HDR → ACES filmic → sRGB, dithered.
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
uniform sampler2D uColor;  // sRGB albedo
uniform sampler2D uClouds; // cloud cover (greyscale)
uniform sampler2D uLights; // 0 water, else 40 + 215·lights^(1/2.2) (half res.)
uniform sampler2D uRelief; // 0 water, else 1 + h/30 m (half resolution)
uniform sampler2D uStars;  // galactic panorama
uniform sampler2D uBorders; // distance to land borders: 32 per texel (180°/2048)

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
  float coverage = 0.0;
  vec3 surface = vec3(0.0);
  vec3 trans = vec3(1.0);
  vec3 scatter = vec3(0.0);
  float aerial = 1.0;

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

      vec3 albedo = srgbToLinear(colorAt(uv, lod).rgb);

      // Country borders: a soft line of constant on-screen width (logical
      // px) with a faint glow, drawn into the surface under the clouds and
      // growing a little stronger as the camera comes closer.
      float bTexel = texture(uBorders, uv).r * (255.0 / 32.0);
      float pxPerTexel = (PI / 2048.0) / (t * apx) * uPxScale * sqrt(max(cosV, 0.04));
      float bPx = bTexel * pxPerTexel;
      float bLine = max(1.0 - smoothstep(0.25, 1.05, bPx), 0.32 * (1.0 - smoothstep(0.0, 3.0, bPx)));
      float border = bLine * mix(0.16, 0.5, smoothstep(260.0, 1500.0, uRadius)) *
                     smoothstep(0.1, 0.4, cosV) * step(bTexel, 7.9);
      albedo = mix(albedo, vec3(0.78, 0.76, 0.70), border);
      vec2 lw = lightsAt(uv, lod);
      float water = lw.y;
      float lights = lw.x;
      float cloud = smoothstep(0.06, 0.95, cloudsAt(uv, lod));

      vec3 east = normalize(vec3(-w.y, w.x, 0.0) + vec3(1e-6, 0.0, 0.0));
      vec3 north = cross(w, east);

      // Relief normal from the DEM (forward differences at this level).
      vec3 n = w;
      if (water < 0.99) {
        float lr = lod - 1.0;
        float stepU = exp2(max(floor(lr), 0.0) + 1.0) / uTexW;
        float h0 = heightAt(uv, lr);
        float hE = heightAt(uv + vec2(stepU, 0.0), lr);
        float hN = heightAt(uv - vec2(0.0, 2.0 * stepU), lr);
        float dxE = stepU * TAU * EARTH_M * cosLat;
        float dyN = 2.0 * stepU * PI * EARTH_M;
        vec2 slope = vec2(hE - h0, hN - h0) / vec2(dxE, dyN) * uReliefGain;
        n = normalize(w - slope.x * east - slope.y * north);
      }

      float cs = dot(w, uSun);
      vec3 tSun = sunTransmit(1.0, cs);
      vec3 tCloudTop = sunTransmit(1.0016, cs); // ~10 km: lit a little longer

      // Cloud shadows: the cloud deck sits ~9 km up along the sun ray.
      float sunUp = max(cs, 0.12);
      vec2 shift = 0.0014 * vec2(dot(uSun, east), dot(uSun, north)) / sunUp;
      float shadow = smoothstep(0.06, 0.95, cloudsAt(uv + vec2(shift.x / (TAU * cosLat), -shift.y / PI), lod));

      // Sky light (blue fill) fading through twilight.
      vec3 ambient = SUN_E * vec3(0.010, 0.017, 0.032) * smoothstep(-0.12, 0.35, cs);
      vec3 direct = SUN_E * tSun * (1.0 - 0.78 * shadow);

      // Land / ocean.
      float nl = max(dot(n, uSun), 0.0);
      vec3 ground = albedo / PI * (direct * nl + ambient);
      if (water > 0.0) {
        vec3 hv = normalize(uSun - rd);
        float nh = max(dot(w, hv), 0.0);
        float nv = max(cosV, 1e-3);
        float fres = 0.02 + 0.98 * pow(1.0 - nv, 5.0);
        float spec = ggx(nh, 0.22) * fres / (4.0 * nv) ;
        vec3 skyRefl = SUN_E * vec3(0.012, 0.022, 0.045) * smoothstep(-0.1, 0.4, cs);
        vec3 ocean = albedo / PI * (direct * max(cs, 0.0) + ambient) * (1.0 - fres) +
                     direct * spec * step(0.0, cs) + skyRefl * fres;
        ground = mix(ground, ocean, water);
      }

      // City lights: on through civil twilight, dimmed and diffused by cloud.
      float night = smoothstep(0.02, -0.10, cs);
      vec3 lampColor = mix(vec3(1.0, 0.55, 0.22), vec3(1.0, 0.82, 0.6), clamp(lights * 3.0, 0.0, 1.0));
      vec3 emission = 3.4 * lights * lampColor * night;
      ground += emission * (1.0 - 0.85 * cloud);
      ground += border * night * vec3(0.07, 0.06, 0.045); // faint at night

      // Cloud tops: bright, forward-scattering, lit after ground sunset.
      float wrap = clamp((cs + 0.08) / 1.08, 0.0, 1.0);
      vec3 cloudCol = 0.85 / PI * (SUN_E * tCloudTop * wrap + ambient * 1.4);
      float glow = lightsAt(uv, lod + 3.0).x;
      cloudCol += 0.9 * glow * vec3(1.0, 0.6, 0.3) * night;
      surface = mix(ground, cloudCol, cloud);

      float edge = (1.0 - miss) * uRadius / uPxScale; // device px inside limb
      coverage = clamp(edge + 0.5, 0.0, 1.0);
      aerial = mix(AERIAL, 1.0, pow(1.0 - cosV, 4.0));
    }
    scatter = inScatter(eye, rd, tA0, tA1, uSun, trans);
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
