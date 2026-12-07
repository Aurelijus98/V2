// Duomenimis valdomas 3D modelių (.glb) sluoksnis: three.js MapLibre custom layer.
// • Registras: public/landmarks.json (lon, lat, scale, rotation, minzoom) – modelių kodas nekeičiamas.
// • Tik matomi: modeliai kraunami tik kai patenka į kameros ribas ir zoom ≥ minzoom (LOD), likę atlaisvinami (LRU).
// • three.js (~150 kB gz) kraunamas TIK kai pirmas modelis patenka į vaizdą – gaublio vaizde kaina 0.
// • Apšvietimas sinchronizuotas su laiko juosta (Saulė/Mėnulis).
import type { Map as MLMap, CustomLayerInterface, CustomRenderMethodInput } from 'maplibre-gl';
import maplibregl from 'maplibre-gl';

export interface Landmark { id: string; name: string; lon: number; lat: number; model: string; scale?: number; rotation?: number; minzoom?: number; altitude?: number }
export interface LightState { sunAz: number; sunAlt: number; day: number; moonAz: number; moonAlt: number; moonLight: number }

const MAX_LOADED = 6;          // vienu metu atmintyje (mobiliesiems)
const FADE = 0.8;              // zoom intervalas išryškėjimui virš minzoom

export function createLandmarks(map: MLMap) {
  let registry: Landmark[] = [];
  let THREE: typeof import('three') | null = null;
  let loader: any = null;
  let renderer: import('three').WebGLRenderer | null = null;
  let scene: import('three').Scene, camera: import('three').Camera, sun: import('three').DirectionalLight, moon: import('three').DirectionalLight, amb: import('three').HemisphereLight;
  const loaded = new Map<string, { obj: import('three').Object3D; used: number; mats: any[] }>();
  const loading = new Set<string>();
  let visible: Landmark[] = [];
  let light: LightState = { sunAz: 180, sunAlt: 45, day: 1, moonAz: 0, moonAlt: -10, moonLight: 0 };

  fetch('./landmarks.json').then(r => r.json()).then(j => { registry = j.landmarks || []; cull(); }).catch(() => {});

  // --- kurie modeliai matomi (frustum culling pagal ribas + LOD pagal zoom) ---
  function cull() {
    if (!registry.length) return;
    const z = map.getZoom(), b = map.getBounds();
    const pad = 0.25 * (b.getEast() - b.getWest());
    visible = registry.filter(l => z >= (l.minzoom ?? 14.5) && l.lon > b.getWest() - pad && l.lon < b.getEast() + pad && l.lat > b.getSouth() - pad && l.lat < b.getNorth() + pad);
    if (visible.length && !map.getLayer('landmarks-3d')) map.addLayer(layer); // three.js įkeliamas tik dabar
    for (const l of visible) ensureLoaded(l);
    map.triggerRepaint();
  }
  map.on('moveend', e => { if (!(e as any).navFrame) cull(); }); // navigacijos kadrai – ne kas kadrą
  map.on('style.load', () => { if (visible.length && !map.getLayer('landmarks-3d')) map.addLayer(layer); });

  async function ensureLoaded(l: Landmark) {
    if (loaded.has(l.id) || loading.has(l.id) || !THREE) return;
    loading.add(l.id);
    try {
      const gltf = await loader.loadAsync(l.model);
      const obj = gltf.scene as import('three').Object3D, mats: any[] = [];
      obj.traverse((o: any) => { if (o.isMesh) { o.material.transparent = true; mats.push(o.material); o.castShadow = o.receiveShadow = false; } });
      loaded.set(l.id, { obj, used: performance.now(), mats });
      // LRU: atlaisvinam seniausiai naudotus
      if (loaded.size > MAX_LOADED) {
        const old = [...loaded.entries()].filter(([id]) => !visible.some(v => v.id === id)).sort((a, b) => a[1].used - b[1].used)[0];
        if (old) { old[1].obj.traverse((o: any) => { o.geometry?.dispose(); o.material?.dispose?.(); }); loaded.delete(old[0]); }
      }
      map.triggerRepaint();
    } catch (e) { console.warn('model failed', l.id, e); } finally { loading.delete(l.id); }
  }

  const layer: CustomLayerInterface = {
    id: 'landmarks-3d', type: 'custom', renderingMode: '3d',
    async onAdd(m, gl) {
      THREE = await import('three');
      const { GLTFLoader } = await import('three/examples/jsm/loaders/GLTFLoader.js');
      loader = new GLTFLoader();
      camera = new THREE.Camera(); scene = new THREE.Scene();
      amb = new THREE.HemisphereLight(0xdfe8ff, 0x55504a, 0.9); scene.add(amb);
      sun = new THREE.DirectionalLight(0xffffff, 2.2); scene.add(sun);
      moon = new THREE.DirectionalLight(0x9fb4ff, 0); scene.add(moon);
      renderer = new THREE.WebGLRenderer({ canvas: m.getCanvas(), context: gl as WebGL2RenderingContext, antialias: true });
      renderer.autoClear = false;
      cull();
    },
    render(gl, args: CustomRenderMethodInput) {
      if (!renderer || !THREE || !visible.length) return;
      const z = map.getZoom();
      const T = THREE;
      // šviesos kryptis (vietinė ENU: x – rytai, y – aukštyn, z – pietūs)
      const dir = (az: number, alt: number) => { const a = az * Math.PI / 180, e = Math.max(alt, 3) * Math.PI / 180; return new T.Vector3(Math.sin(a) * Math.cos(e), Math.sin(e), -Math.cos(a) * Math.cos(e)); };
      sun.position.copy(dir(light.sunAz, light.sunAlt)); sun.intensity = 2.4 * light.day;
      sun.color.setHSL(0.09, light.sunAlt < 10 ? 0.8 : 0.1, 0.75);
      moon.position.copy(dir(light.moonAz, light.moonAlt)); moon.intensity = light.moonAlt > 0 ? 0.6 * light.moonLight * (1 - light.day) : 0;
      amb.intensity = 0.25 + 0.75 * light.day;
      const main = new T.Matrix4().fromArray(args.defaultProjectionData.mainMatrix as unknown as number[]);
      for (const l of visible) {
        const e = loaded.get(l.id); if (!e) continue;
        e.used = performance.now();
        const fade = Math.min(1, (z - (l.minzoom ?? 14.5)) / FADE);
        for (const mt of e.mats) mt.opacity = fade;
        const elev = l.altitude ?? map.queryTerrainElevation([l.lon, l.lat]) ?? 0;
        const mc = maplibregl.MercatorCoordinate.fromLngLat([l.lon, l.lat], elev);
        const s = mc.meterInMercatorCoordinateUnits() * (l.scale ?? 1);
        const model = new T.Matrix4().makeTranslation(mc.x, mc.y, mc.z)
          .scale(new T.Vector3(s, -s, s))
          .multiply(new T.Matrix4().makeRotationX(Math.PI / 2))
          .multiply(new T.Matrix4().makeRotationY(-(l.rotation ?? 0) * Math.PI / 180));
        camera.projectionMatrix = main.clone().multiply(model);
        scene.add(e.obj);
        renderer.resetState();
        renderer.render(scene, camera);
        scene.remove(e.obj);
      }
    },
  };

  return {
    setLight(s: LightState) { light = s; if (visible.length) map.triggerRepaint(); },
    get registry() { return registry; },
  };
}
