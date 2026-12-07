// ?embed=1 – žemėlapis Flutter programėlės viduje (Android/iOS WebView arba Flutter web iframe).
// Programėlė piešia savo sąsają (viršutinė juosta, srautas, vietos kortelė), o čia lieka tik gaublys ir navigacija.
// Žinutės (JSON):
//   žemėlapis → programėlė: ready, count, mode, spot {id, lon, lat}, deselect, camera {zoom, sat, lon, lat, pitch},
//                           nav {state}, pin {id}
//   programėlė → žemėlapis: open {id, fly}, deselect, fly {lon, lat}, directions {lon, lat, title, id}, locate, globe,
//                           satellite, sheet {bottom, right}, refresh, view {lon, lat, zoom}, fit {bbox}, pins {items},
//                           tilt {pitch}, photos {show}
export const EMBED = new URLSearchParams(location.search).has('embed');

export type Outgoing = { type: string; [k: string]: unknown };
export function post(m: Outgoing) {
  if (!EMBED) return;
  const w = window as any;
  try {
    if (w.VeroBridge?.postMessage) w.VeroBridge.postMessage(JSON.stringify(m)); // Flutter WebView: JavaScriptChannel
    else if (window.parent !== window) window.parent.postMessage({ vero: m }, '*'); // Flutter web: iframe
  } catch { /* programėlė dar neklauso */ }
}

export function onCommand(fn: (c: any) => void) {
  if (!EMBED) return;
  const run = (c: any) => { try { fn(typeof c === 'string' ? JSON.parse(c) : c); } catch (e) { console.error('embed command', e); } };
  (window as any).vero = { cmd: run }; // WebView: controller.runJavaScript('vero.cmd({...})')
  window.addEventListener('message', e => { if (e.source === window.parent && e.data && e.data.veroCmd) run(e.data.veroCmd); });
}
