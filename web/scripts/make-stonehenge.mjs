// Generuoja low-poly Stonehenge .glb (CC0, procedūriškai) – pavyzdinis modelis landmarks registrui.
// Paleidimas: node scripts/make-stonehenge.mjs
import * as THREE from 'three';
import { GLTFExporter } from 'three/examples/jsm/exporters/GLTFExporter.js';
import { mergeGeometries } from 'three/examples/jsm/utils/BufferGeometryUtils.js';
import { writeFileSync, mkdirSync } from 'node:fs';

// minimalus FileReader polyfill Node aplinkai (GLTFExporter jį naudoja)
globalThis.FileReader = class { readAsArrayBuffer(b) { b.arrayBuffer().then(r => { this.result = r; this.onloadend?.(); }); }
  readAsDataURL(b) { b.arrayBuffer().then(r => { this.result = 'data:application/octet-stream;base64,' + Buffer.from(r).toString('base64'); this.onloadend?.(); }); } };

const stone = new THREE.MeshStandardMaterial({ color: 0x9d968a, roughness: 0.95, flatShading: true });
const grass = new THREE.MeshStandardMaterial({ color: 0x6f8f4e, roughness: 1 });
const scene = new THREE.Scene();
let seed = 3; const rnd = () => (seed = (seed * 16807) % 2147483647) / 2147483647;
const rock = (w, h, d) => {
  const g = new THREE.BoxGeometry(w, h, d, 2, 3, 2), p = g.attributes.position;
  for (let i = 0; i < p.count; i++) p.setXYZ(i, p.getX(i) * (0.9 + rnd() * 0.2), p.getY(i) * (0.95 + rnd() * 0.1), p.getZ(i) * (0.9 + rnd() * 0.2));
  g.computeVertexNormals(); return new THREE.Mesh(g, stone);
};
const base = new THREE.Mesh(new THREE.CylinderGeometry(52, 54, 1, 48), grass); base.position.y = -0.5; scene.add(base);
// išorinis sarsenų ratas (30 akmenų + sąramos)
const N = 30, R = 16.5;
for (let i = 0; i < N; i++) {
  if (i % 9 === 4) continue; // keli nugriuvę
  const a = (i / N) * Math.PI * 2, s = rock(2.1, 4.1, 1.1);
  s.position.set(Math.cos(a) * R, 2.05, Math.sin(a) * R); s.rotation.y = -a + Math.PI / 2; scene.add(s);
  if (i % 9 !== 3 && i % 9 !== 5) {
    const l = rock(3.4, 0.8, 1.0), a2 = a + Math.PI / N;
    l.position.set(Math.cos(a2) * R, 4.5, Math.sin(a2) * R); l.rotation.y = -a2 + Math.PI / 2; scene.add(l);
  }
}
// vidinė trilitų pasaga
for (let i = 0; i < 5; i++) {
  const a = Math.PI * (0.15 + i * 0.175) * 2 - Math.PI * 0.35, r = 9, h = 5 + (i === 2 ? 1.5 : 0);
  for (const off of [-0.09, 0.09]) { const s = rock(2.2, h, 1.2); s.position.set(Math.cos(a + off) * r, h / 2, Math.sin(a + off) * r); s.rotation.y = -a + Math.PI / 2; scene.add(s); }
  const l = rock(4.4, 0.9, 1.2); l.position.set(Math.cos(a) * r, h + 0.45, Math.sin(a) * r); l.rotation.y = -a + Math.PI / 2; scene.add(l);
}
// mėlynieji akmenys
for (let i = 0; i < 22; i++) { const a = (i / 22) * Math.PI * 2, s = rock(0.8, 2 + rnd(), 0.6); s.position.set(Math.cos(a) * 12.5, 1.1, Math.sin(a) * 12.5); scene.add(s); }
const heel = rock(2.4, 4.8, 2.2); heel.position.set(0, 2.4, -34); heel.rotation.z = 0.15; scene.add(heel);

// sujungiam visus akmenis į vieną geometriją → 1 draw call (mobiliesiems)
const geos = [];
scene.traverse(o => { if (o.isMesh && o.material === stone) { o.updateMatrixWorld(); geos.push(o.geometry.clone().applyMatrix4(o.matrixWorld)); } });
const out = new THREE.Scene();
out.add(new THREE.Mesh(mergeGeometries(geos), stone)); // be pagrindo disko – žemę piešia žemėlapis/reljefas
new GLTFExporter().parse(out, glb => {
  mkdirSync('public/models', { recursive: true });
  writeFileSync('public/models/stonehenge.glb', Buffer.from(glb));
  console.log('stonehenge.glb', glb.byteLength, 'bytes');
}, e => console.error(e), { binary: true });
