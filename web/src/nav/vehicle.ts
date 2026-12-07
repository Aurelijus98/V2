// Navigacijos 3D transportas (Tesla stiliumi): automobilis / kemperis / sunkvežimis / motociklas (.glb iš scripts/gen-vehicles.mjs).
// • three.js custom sluoksnis žemėlapio viršuje: transportas visada matomas (gylis išvalomas – pastatai ir kalvos jo neuždengia).
// • Dydis: arti – beveik tikras (≤1,5–2,4 karto), toliau – padidinamas, kad matytųsi (automagistralėje kamera aukštai).
// • Šviesa pritvirtinta prie pasaulio (ne prie mašinos), po mašina – minkštas šešėlis; stabdant ryškėja galiniai žibintai.
// • three.js ir modelis kraunami tik pirmą kartą pradėjus važiuoti.
import type { Map as MLMap, CustomLayerInterface, CustomRenderMethodInput } from 'maplibre-gl';
import maplibregl from 'maplibre-gl';
import type { VehicleKind, LngLat } from './route';

export type VehicleModel = 'car' | 'van' | 'truck' | 'moto';
export const modelFor = (k: VehicleKind): VehicleModel => k === 'truck' ? 'truck' : k === 'camper' ? 'van' : k === 'motorcycle' || k === 'moped' ? 'moto' : 'car';
// modelio ilgis (m) ir norimas ilgis ekrane (CSS px) iš viršaus – sunkesniam daugiau, kad būtų aišku, kas važiuoja
const SIZE: Record<VehicleModel, { len: number; wid: number; px: number }> = {
  car: { len: 4.7, wid: 1.85, px: 70 }, van: { len: 7.5, wid: 2.35, px: 84 }, truck: { len: 16.5, wid: 2.55, px: 118 }, moto: { len: 2.1, wid: 0.8, px: 54 },
};
const ID = 'nav-vehicle';
const MAX_SCALE: [number, number][] = [[15.5, 7], [16.5, 4.5], [17.5, 2.4], [18.5, 1.6], [19, 1.45]];
function maxScale(z: number) {
  const t = MAX_SCALE;
  if (z <= t[0][0]) return t[0][1];
  for (let i = 1; i < t.length; i++) if (z <= t[i][0]) { const [a, va] = t[i - 1], [b, vb] = t[i]; return va + (vb - va) * (z - a) / (b - a); }
  return t[t.length - 1][1];
}

export interface VehicleLayer {
  /** Rodyti transportą (null – paslėpti). */
  show(kind: VehicleKind | null): void;
  /** Kas kadrą: vieta, kryptis (° nuo šiaurės pagal laikrodžio rodyklę), stabdymas 0..1. */
  set(at: LngLat, bearing: number, brake?: number): void;
}

export function createVehicle(map: MLMap): VehicleLayer {
  let THREE: typeof import('three') | null = null, loader: any = null;
  let renderer: import('three').WebGLRenderer | null = null;
  let scene: import('three').Scene, camera: import('three').Camera, holder: import('three').Group, shadow: import('three').Mesh;
  const models = new Map<VehicleModel, { obj: import('three').Object3D; tail: any[] }>();
  let want: VehicleModel | null = null, cur: { obj: import('three').Object3D; tail: any[] } | null = null;
  let at: LngLat = [0, 0], brg = 0, brake = 0, frames = 0;

  async function load(m: VehicleModel) {
    if (!THREE || models.has(m)) return;
    const g = await loader.loadAsync(`./models/${m}.glb`);
    const tail: any[] = [];
    g.scene.traverse((o: any) => { if (o.isMesh && o.material?.name === 'tail') tail.push(o.material); });
    models.set(m, { obj: g.scene, tail });
    if (want === m) { pick(); map.triggerRepaint(); }
  }
  function pick() {
    const e = want ? models.get(want) : null;
    if (cur?.obj && cur !== e) holder.remove(cur.obj);
    cur = e ?? null;
    if (cur && want) {
      holder.add(cur.obj);
      const s = SIZE[want]; shadow.scale.set(s.wid * 1.5, s.len * 1.25, 1);
    }
  }
  /** Sluoksnis visada paskutinis: po jo niekas nepiešia (gylio buferį išvalom). */
  function ontop() {
    if (!map.getLayer(ID)) { if (want) map.addLayer(layer); return; }
    const order = (map as any).getLayersOrder?.() as string[] | undefined;
    if (order && order[order.length - 1] !== ID) map.moveLayer(ID);
  }
  map.on('style.load', () => { if (want && !map.getLayer(ID)) map.addLayer(layer); });

  const layer: CustomLayerInterface = {
    id: ID, type: 'custom', renderingMode: '3d',
    async onAdd(m, gl) {
      if (!THREE) {
        THREE = await import('three');
        const { GLTFLoader } = await import('three/examples/jsm/loaders/GLTFLoader.js');
        loader = new GLTFLoader();
      }
      const T = THREE;
      camera = new T.Camera(); scene = new T.Scene(); holder = new T.Group(); scene.add(holder);
      scene.add(new T.HemisphereLight(0xe8eeff, 0x4a4640, 1.25));
      const sun = new T.DirectionalLight(0xffffff, 2.1); sun.position.set(0.45, 0.8, 0.35); scene.add(sun);
      // minkštas šešėlis: radialinis gradientas ant plokštumos po transportu
      const c = document.createElement('canvas'); c.width = c.height = 64;
      const x = c.getContext('2d')!, gr = x.createRadialGradient(32, 32, 4, 32, 32, 32);
      gr.addColorStop(0, 'rgba(0,0,0,0.55)'); gr.addColorStop(0.6, 'rgba(0,0,0,0.3)'); gr.addColorStop(1, 'rgba(0,0,0,0)');
      x.fillStyle = gr; x.fillRect(0, 0, 64, 64);
      shadow = new T.Mesh(new T.PlaneGeometry(1, 1), new T.MeshBasicMaterial({ map: new T.CanvasTexture(c), transparent: true, depthWrite: false }));
      shadow.rotation.x = -Math.PI / 2; shadow.position.y = 0.03; shadow.renderOrder = -1; holder.add(shadow);
      renderer = new T.WebGLRenderer({ canvas: m.getCanvas(), context: gl as WebGL2RenderingContext, antialias: true });
      renderer.autoClear = false;
      if (want) { await load(want); pick(); }
    },
    onRemove() { renderer = null; cur = null; },
    render(_gl, args: CustomRenderMethodInput) {
      if (!renderer || !THREE || !cur || !want) return;
      const z = map.getZoom();
      if (z < 12) return; // iš toli (gaublio vaizde) transporto nerodom
      const T = THREE, s = SIZE[want];
      // metrai viename CSS px žemėlapio centre (MapLibre: 512 px plytelės)
      const mpp = 78271.517 * Math.cos(at[1] * Math.PI / 180) / 2 ** z;
      // kiek kartų didinam: arti (mieste) – beveik tikras dydis, kad nebūtų pastato dydžio; toli (automagistralėje) – daugiau, kad matytųsi
      const scale = Math.max(1, Math.min(s.px * mpp / s.len, maxScale(z)));
      const elev = map.queryTerrainElevation(at) ?? 0;
      const mc = maplibregl.MercatorCoordinate.fromLngLat(at, elev);
      const u = mc.meterInMercatorCoordinateUnits() * scale;
      const main = new T.Matrix4().fromArray(args.defaultProjectionData.mainMatrix as unknown as number[]);
      const model = new T.Matrix4().makeTranslation(mc.x, mc.y, mc.z).scale(new T.Vector3(u, -u, u)).multiply(new T.Matrix4().makeRotationX(Math.PI / 2));
      camera.projectionMatrix = main.multiply(model);
      holder.rotation.y = -brg * Math.PI / 180; // priekis −Z → kryptis nuo šiaurės pagal laikrodžio rodyklę
      for (const m of cur.tail) m.emissiveIntensity = 0.55 + brake * 1.6;
      renderer.resetState();
      renderer.clearDepth();
      renderer.render(scene, camera);
    },
  };

  return {
    show(kind) {
      const m = kind ? modelFor(kind) : null;
      if (m === want) return;
      want = m;
      if (!m) { if (cur && holder) holder.remove(cur.obj); cur = null; map.triggerRepaint(); return; } // sluoksnis lieka (nieko nepiešia) – kitą kartą nereikia kurti iš naujo
      ontop();
      if (THREE && holder) { if (models.has(m)) pick(); else load(m); }
      map.triggerRepaint();
    },
    set(p, b, br = 0) {
      at = p; brg = b; brake = br;
      if (want && ++frames % 90 === 0) ontop(); // kiti sluoksniai (pvz. 3D modeliai) galėjo atsirasti virš mūsų
      if (want) map.triggerRepaint();
    },
  };
}
