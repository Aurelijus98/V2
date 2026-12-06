// Google Photorealistic 3D Tiles (pasaulinis fotogrametrinis 3D: Eifelio bokštas, tiltai, visi miestai).
// Neprivaloma: reikia VITE_GOOGLE_MAPS_KEY (Map Tiles API). deck.gl + loaders.gl kraunami tik įjungus.
import type { Map as MLMap } from 'maplibre-gl';

export const PHOTOREAL_KEY = import.meta.env.VITE_GOOGLE_MAPS_KEY as string | undefined;

export async function enablePhotoreal(map: MLMap, on: boolean) {
  const st = map as any;
  if (!st.__pr) {
    const [{ MapboxOverlay }, { Tile3DLayer }] = await Promise.all([import('@deck.gl/mapbox'), import('@deck.gl/geo-layers')]);
    const layer = new Tile3DLayer({
      id: 'google-3d', data: 'https://tile.googleapis.com/v1/3dtiles/root.json',
      loadOptions: { fetch: { headers: { 'X-GOOG-API-KEY': PHOTOREAL_KEY! } } },
      operation: 'terrain+draw', opacity: 1,
    } as any);
    st.__pr = new MapboxOverlay({ interleaved: true, layers: [layer] });
  }
  const toggle = (vis: 'visible' | 'none') => { for (const l of map.getStyle().layers) if (l.type === 'fill-extrusion') map.setLayoutProperty(l.id, 'visibility', vis); };
  if (on) { map.addControl(st.__pr); toggle('none'); } else { map.removeControl(st.__pr); toggle('visible'); }
}
