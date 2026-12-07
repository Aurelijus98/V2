// Saulės padėtis (NOAA supaprastinta, ~0.1°)
const R = Math.PI / 180;
export interface LatLon { lat: number; lon: number }

export function subsolarPoint(date: Date): LatLon {
  const d = date.getTime() / 86400000 - 10957.5;
  const g = (357.529 + 0.98560028 * d) * R;
  const q = 280.459 + 0.98564736 * d;
  const L = (q + 1.915 * Math.sin(g) + 0.02 * Math.sin(2 * g)) * R;
  const e = (23.439 - 0.00000036 * d) * R;
  const ra = Math.atan2(Math.cos(e) * Math.sin(L), Math.cos(L)) / R;
  const dec = Math.asin(Math.sin(e) * Math.sin(L)) / R;
  const eqt = ((((q - ra) % 360) + 540) % 360 - 180) / 15;
  const utcH = date.getUTCHours() + date.getUTCMinutes() / 60 + date.getUTCSeconds() / 3600;
  const lon = ((-15 * (utcH - 12 + eqt) + 540) % 360) - 180;
  return { lat: dec, lon };
}

export function sunAltAz(lat: number, lon: number, sp: LatLon) {
  const la = lat * R, dec = sp.lat * R, H = (lon - sp.lon) * R;
  const alt = Math.asin(Math.sin(la) * Math.sin(dec) + Math.cos(la) * Math.cos(dec) * Math.cos(H));
  const az = Math.atan2(Math.sin(H), Math.cos(H) * Math.sin(la) - Math.tan(dec) * Math.cos(la));
  return { alt: alt / R, az: (az / R + 180 + 360) % 360 };
}
