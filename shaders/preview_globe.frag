// Preview globe (web): perspective ray-cast sphere textured with a Natural
// Earth land/border mask, Mapbox-Standard-like day/night basemap colours, the
// app's night-overlay bands and an atmosphere halo. Mirrors the parameters
// the mobile app sends to Mapbox, so the two read the same way.
#version 460 core
#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uCenterPx;  // globe centre on screen
uniform float uRadius;   // globe radius, px
uniform float uCamDist;  // camera → tangent-plane distance, px
uniform vec3 uEast;      // camera basis in Earth-fixed coordinates
uniform vec3 uNorth;
uniform vec3 uCenter;
uniform vec3 uSun;       // unit vector to the subsolar point
uniform float uNight;    // basemap preset: 0 day … 1 night
uniform float uOverlay;  // night-overlay zoom fade (Mapbox expression)
uniform vec3 uHalo;      // sky-atmosphere halo colour
uniform vec3 uLight;     // directional light colour
uniform float uTexelPx;  // mask texels per screen px at the centre
uniform sampler2D uMask; // R land, G borders (equirectangular)

out vec4 fragColor;

const float PI = 3.14159265358979;
const vec3 OVERLAY = vec3(0.008, 0.016, 0.039); // NightOverlay.color 0xFF02040A

const vec3 DAY_WATER = vec3(0.553, 0.792, 0.925);
const vec3 DAY_LAND = vec3(0.925, 0.918, 0.882);
const vec3 DAY_BORDER = vec3(0.690, 0.627, 0.776);
const vec3 NIGHT_WATER = vec3(0.039, 0.078, 0.141);
const vec3 NIGHT_LAND = vec3(0.098, 0.125, 0.180);
const vec3 NIGHT_BORDER = vec3(0.243, 0.259, 0.384);

float hash(vec2 p) {
  return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

// One NightOverlay band: cap where the sun is below `altitude`.
vec3 band(vec3 col, float sunAlt, float altitude, float alpha, float aa) {
  float inside = 1.0 - smoothstep(altitude - aa, altitude + aa, sunAlt);
  return mix(col, OVERLAY, alpha * uOverlay * inside);
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  vec2 p = frag - uCenterPx;
  p.y = -p.y;

  vec3 ro = vec3(0.0, 0.0, uRadius + uCamDist);
  vec3 rd = normalize(vec3(p, -uCamDist));
  float b = dot(ro, rd);
  float c = dot(ro, ro) - uRadius * uRadius;
  float h = b * b - c;

  // Space: OLED black, a faint navy falloff and night-preset stars.
  float miss = sqrt(max(dot(ro, ro) - b * b, 0.0)); // ray's closest approach
  vec3 col = mix(vec3(0.0), vec3(0.012, 0.02, 0.05), exp(-max(miss - uRadius, 0.0) / (0.9 * uRadius)));
  float star = step(0.9975, hash(floor(frag / 1.5)));
  col += star * uNight * 0.55 * hash(floor(frag / 1.5) + 7.0);

  if (h > 0.0) {
    float t = -b - sqrt(h);
    vec3 nv = (ro + t * rd) / uRadius; // view-space normal
    vec3 w = normalize(nv.x * uEast + nv.y * uNorth + nv.z * uCenter);

    float lat = asin(clamp(w.z, -1.0, 1.0));
    float lon = atan(w.y, w.x);
    vec2 uv = vec2(lon / (2.0 * PI) + 0.5, 0.5 - lat / PI);
    vec4 mask = texture(uMask, uv);

    // Sharpen the bilinear mask edge to about one screen pixel.
    float foreshorten = max(nv.z, 0.15);
    float k = clamp(0.5 * uTexelPx / foreshorten, 0.04, 0.5);
    float land = smoothstep(0.5 - k, 0.5 + k, mask.r);
    float border = smoothstep(0.25, 0.75, mask.g) * land * 0.75;

    vec3 water = mix(DAY_WATER, NIGHT_WATER, uNight);
    vec3 ground = mix(DAY_LAND, NIGHT_LAND, uNight);
    vec3 line = mix(DAY_BORDER, NIGHT_BORDER, uNight);
    vec3 surface = mix(mix(water, ground, land), line, border);

    // Directional light tint (golden hour warms the day basemap).
    surface *= mix(vec3(1.0), uLight, 0.22 * (1.0 - uNight));

    // Night overlay, identical bands to NightOverlay.bands.
    float sunAlt = degrees(asin(clamp(dot(w, uSun), -1.0, 1.0)));
    float aa = 0.35 / foreshorten;
    surface = band(surface, sunAlt, 0.0, 0.30, aa);
    surface = band(surface, sunAlt, -6.0, 0.18, aa);
    surface = band(surface, sunAlt, -12.0, 0.14, aa);
    surface = band(surface, sunAlt, -18.0, 0.12, aa);

    // Atmospheric haze toward the limb, brighter on the lit side.
    float lit = smoothstep(-0.25, 0.35, dot(w, uSun));
    float haze = pow(1.0 - nv.z, 3.0) * mix(0.35, 0.75, lit);
    surface = mix(surface, uHalo, haze);

    // Antialiased limb.
    float edge = clamp(sqrt(h) / max(uRadius * 0.012, 1.0), 0.0, 1.0);
    col = mix(col, surface, edge);
  } else {
    // Halo just outside the limb, sun-side weighted.
    float alt = (miss - uRadius) / uRadius;
    vec2 dir = normalize(p + 1e-4);
    vec3 limb = normalize(dir.x * uEast + dir.y * uNorth);
    float lit = smoothstep(-0.4, 0.5, dot(limb, uSun));
    float glow = exp(-alt / 0.028) * 0.85 + exp(-alt / 0.11) * 0.22;
    col += uHalo * glow * mix(0.35, 1.0, lit);
  }

  fragColor = vec4(col, 1.0);
}
