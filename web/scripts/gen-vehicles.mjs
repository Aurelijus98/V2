// Generuoja navigacijos transporto modelius (.glb, CC0, procedūriškai): automobilis, kemperis, sunkvežimis, motociklas.
// Paleidimas: node scripts/gen-vehicles.mjs  →  public/models/{car,van,truck,moto}.glb
// Modelio erdvė: Y – aukštyn, priekis – −Z, vienetai – metrai, (0,0,0) – žemė po transporto viduriu.
// Medžiagų vardai (body, glass, trim, tire, rim, head, tail) naudojami vehicle.ts (stabdžių žibintai ir pan.).
import * as THREE from 'three';
import { GLTFExporter } from 'three/examples/jsm/exporters/GLTFExporter.js';
import { mergeGeometries, mergeVertices } from 'three/examples/jsm/utils/BufferGeometryUtils.js';
import { writeFileSync, mkdirSync } from 'node:fs';

// minimalus FileReader polyfill Node aplinkai (GLTFExporter jį naudoja)
globalThis.FileReader = class { readAsArrayBuffer(b) { b.arrayBuffer().then(r => { this.result = r; this.onloadend?.(); }); }
  readAsDataURL(b) { b.arrayBuffer().then(r => { this.result = 'data:application/octet-stream;base64,' + Buffer.from(r).toString('base64'); this.onloadend?.(); }); } };

const ss = (a, b, x) => { const t = Math.max(0, Math.min(1, (x - a) / (b - a))); return t * t * (3 - 2 * t); };
const mat = (name, color, o = {}) => new THREE.MeshStandardMaterial({ name, color, roughness: 0.5, metalness: 0, ...o });
const palette = body => ({
  body: mat('body', body, { metalness: 0.15, roughness: 0.3 }),
  glass: mat('glass', 0x18202a, { metalness: 0.5, roughness: 0.12 }),
  trim: mat('trim', 0x23272c, { roughness: 0.7 }),
  tire: mat('tire', 0x16181b, { roughness: 0.95 }),
  rim: mat('rim', 0x9aa1a9, { metalness: 0.7, roughness: 0.35 }),
  head: mat('head', 0xffffff, { emissive: 0xeaf3ff, emissiveIntensity: 1, roughness: 0.2 }),
  tail: mat('tail', 0x4a0808, { emissive: 0xff2020, emissiveIntensity: 0.6, roughness: 0.3 }),
});

/** Detalių rinkinys: viena medžiaga – viena sujungta geometrija (mažai piešimo kvietimų). */
function kit(M) {
  const parts = new Map();
  // be UV (tekstūrų nėra), viršūnės sujungiamos (aštrios briaunos lieka – skiriasi normalės)
  const add = (g, m) => { const k = M[m]; if (!parts.has(k)) parts.set(k, []); g.deleteAttribute('uv'); g.clearGroups(); parts.get(k).push(g); return g; };
  const box = (m, w, h, d, x, y, z, rx = 0, ry = 0) => { const g = new THREE.BoxGeometry(w, h, d); if (rx) g.rotateX(rx); if (ry) g.rotateY(ry); g.translate(x, y, z); return add(g, m); };
  /** Šoninis profilis (x – pirmyn, y – aukštyn) ištempiamas per plotį ir pasukamas, kad priekis būtų −Z.
   *  warp(x, y, z) → plotis × daugiklis: siauresni priekis/galas ir viršus (iš viršaus atrodo kaip mašina, ne kaip dėžė);
   *  tada normalės sulyginamos (lygus, ne briaunotas paviršius). */
  const side = (m, draw, width, bevel = 0.05, size = bevel * 0.8, warp = null) => {
    const s = new THREE.Shape(); draw(s);
    let g = new THREE.ExtrudeGeometry(s, { depth: width - 2 * bevel, bevelEnabled: true, bevelThickness: bevel, bevelSize: size, bevelSegments: 3, curveSegments: 12 });
    g.translate(0, 0, -(width - 2 * bevel) / 2); g.rotateY(Math.PI / 2);
    if (warp) {
      g.deleteAttribute('normal'); g.deleteAttribute('uv'); g = mergeVertices(g, 1e-4);
      const p = g.attributes.position;
      for (let i = 0; i < p.count; i++) p.setX(i, p.getX(i) * warp(p.getX(i), p.getY(i), p.getZ(i)));
      g.computeVertexNormals();
    }
    return add(g, m);
  };
  const wheel = (r, w, x, y, z, rimR = r * 0.62) => {
    const t = new THREE.CylinderGeometry(r, r, w, 22); t.rotateZ(Math.PI / 2); t.translate(x, y, z); add(t, 'tire');
    const c = new THREE.CylinderGeometry(rimR, rimR, w + 0.012, 20); c.rotateZ(Math.PI / 2); c.translate(x, y, z); add(c, 'rim');
  };
  const build = name => {
    const root = new THREE.Group(); root.name = name;
    for (const [m, gs] of parts) { const mesh = new THREE.Mesh(mergeVertices(mergeGeometries(gs.map(g => g.index ? g.toNonIndexed() : g)), 1e-4), m); mesh.name = m.name; root.add(mesh); }
    return root;
  };
  return { add, box, side, wheel, build };
}

// ---------- Automobilis: aptakus elektrinis sedanas (~Model 3 proporcijos: 4.69 × 1.85 × 1.44 m) ----------
function car() {
  const k = kit(palette(0xe9edf2));
  const FA = 1.48, RA = -1.395, R = 0.335; // ašys (x pirmyn), ratų spindulys
  k.side('body', s => {
    s.moveTo(-2.33, 0.36);
    s.quadraticCurveTo(-2.36, 0.24, -2.2, 0.2);
    s.lineTo(-1.82, 0.2);
    s.absarc(RA, R, 0.41, Math.PI, 0, true);
    s.lineTo(-0.985, 0.19); s.lineTo(1.07, 0.19);
    s.absarc(FA, R, 0.41, Math.PI, 0, true);
    s.lineTo(1.89, 0.22); s.lineTo(2.2, 0.24);
    s.quadraticCurveTo(2.37, 0.3, 2.36, 0.5);   // priekinis buferis
    s.quadraticCurveTo(2.33, 0.68, 2.05, 0.76); // nosis
    s.quadraticCurveTo(1.4, 0.88, 0.8, 0.97);   // variklio dangtis
    s.lineTo(-1.62, 0.99);                       // juosmens linija
    s.quadraticCurveTo(-2.18, 1.02, -2.3, 0.88); // bagažinės dangtis su lūpa
    s.quadraticCurveTo(-2.37, 0.62, -2.33, 0.36);
  }, 1.85, 0.07, 0.05, (x, y, z) => (1 - (z < 0 ? 0.2 : 0.13) * ss(0.5, 1, Math.abs(z) / 2.36)) * (1 - 0.08 * ss(0.55, 1.05, y)));
  // stiklinis salonas su stiklo stogu (siauresnis, apvalesni šonai)
  k.side('glass', s => {
    s.moveTo(0.88, 0.95);
    s.quadraticCurveTo(0.3, 1.3, -0.1, 1.42);
    s.quadraticCurveTo(-0.8, 1.47, -1.25, 1.3);
    s.quadraticCurveTo(-1.62, 1.1, -1.8, 0.98);
    s.lineTo(0.88, 0.95);
  }, 1.56, 0.12, 0.04, (x, y, z) => (1 - 0.26 * ss(0.98, 1.47, y)) * (1 - (z < 0 ? 0.1 * ss(0.2, 0.9, -z) : 0.12 * ss(0.9, 1.8, z))));
  for (const sx of [-1, 1]) {
    k.box('body', 0.2, 0.1, 0.09, sx * 0.98, 1.02, -0.72);           // veidrodėliai
    k.box('head', 0.34, 0.07, 0.14, sx * 0.55, 0.68, -2.27, -0.35);   // priekiniai žibintai
    k.box('tail', 0.46, 0.11, 0.12, sx * 0.5, 0.84, 2.33, 0.25);     // galiniai žibintai
    k.wheel(R, 0.245, sx * 0.83, R, -FA);
    k.wheel(R, 0.245, sx * 0.83, R, -RA);
  }
  k.box('trim', 1.25, 0.1, 0.08, 0, 0.34, -2.36);  // apatinės grotelės
  k.box('trim', 1.5, 0.12, 0.08, 0, 0.3, 2.33);    // difuzorius
  k.box('trim', 1.7, 0.04, 3.0, 0, 0.17, 0.05);    // dugnas (matosi iš šono)
  return k.build('car');
}

// ---------- Kemperis: alkovinis (7.5 × 2.35 × 3.2 m) ----------
function van() {
  const k = kit(palette(0xf1f1ec));
  const FA = 2.55, RA = -1.55, R = 0.37;
  k.side('body', s => {
    s.moveTo(-3.75, 0.55);
    s.lineTo(-3.55, 0.42); s.lineTo(-2.05, 0.42);
    s.absarc(RA, R, 0.45, Math.PI, 0, true);
    s.lineTo(-1.1, 0.4); s.lineTo(2.1, 0.4);
    s.absarc(FA, R, 0.45, Math.PI, 0, true);
    s.lineTo(3.0, 0.42); s.lineTo(3.4, 0.44);
    s.quadraticCurveTo(3.72, 0.48, 3.72, 0.8);
    s.lineTo(3.62, 1.15);
    s.quadraticCurveTo(3.25, 1.3, 2.88, 1.36);  // variklio dangtis
    s.lineTo(2.36, 2.14);                        // priekinis stiklas (stiklas – atskirai)
    s.lineTo(2.78, 2.28);                        // alkovos apačia
    s.quadraticCurveTo(3.16, 2.4, 3.1, 2.76);    // alkovos nosis
    s.quadraticCurveTo(3.0, 3.18, 2.4, 3.2);
    s.lineTo(-3.55, 3.2);
    s.quadraticCurveTo(-3.75, 3.2, -3.75, 2.95);
    s.lineTo(-3.75, 0.55);
  }, 2.35, 0.06, 0.05);
  k.side('glass', s => { s.moveTo(2.95, 1.35); s.lineTo(2.42, 2.2); s.lineTo(2.3, 2.12); s.lineTo(2.8, 1.3); s.lineTo(2.95, 1.35); }, 2.1, 0.03, 0.02);
  const W = 2.35 / 2 + 0.012;
  for (const sx of [-1, 1]) {
    k.box('glass', 0.03, 0.55, 0.62, sx * W, 1.75, -2.1);  // kabinos šoninis langas
    k.box('glass', 0.03, 0.55, 0.95, sx * W, 1.9, -0.4);   // gyvenamosios dalies langai
    k.box('glass', 0.03, 0.5, 0.75, sx * W, 1.9, 1.9);
    k.box('trim', 0.03, 0.1, 6.4, sx * W, 1.0, 0.15);      // šoninė juosta
    k.box('head', 0.3, 0.12, 0.1, sx * 0.78, 1.0, -3.7);
    k.box('tail', 0.12, 0.42, 0.06, sx * 1.05, 0.95, 3.81);
    k.box('trim', 0.2, 0.18, 0.1, sx * 1.22, 1.8, -2.75);   // veidrodėliai
    k.wheel(R, 0.25, sx * 0.97, R, -FA);
    k.wheel(R, 0.25, sx * 0.97, R, -RA);
  }
  k.box('glass', 1.6, 0.9, 0.03, 0, 2.1, 3.81);  // galinis langas
  k.box('trim', 2.2, 0.2, 0.12, 0, 0.48, -3.74);  // priekinis buferis
  k.box('trim', 2.3, 0.18, 0.1, 0, 0.5, 3.75);   // galinis buferis
  k.box('trim', 0.9, 0.2, 0.7, 0, 3.3, 0.6);     // stogo liukas / kondicionierius
  return k.build('van');
}

// ---------- Sunkvežimis: vilkikas su puspriekabe (16.5 × 2.55 × 4.0 m) ----------
function truck() {
  const M = palette(0x2c4d86); M.box = mat('box', 0xeef0f2, { roughness: 0.55 });
  const k = kit(M);
  // kabina (priekis z = −8.25)
  const cab = k.side('body', s => {
    s.moveTo(-1.15, 0.95); s.lineTo(1.1, 0.95); s.lineTo(1.18, 1.6); s.lineTo(1.15, 3.4);
    s.quadraticCurveTo(1.1, 3.75, 0.7, 3.78); s.lineTo(-1.15, 3.78); s.lineTo(-1.15, 0.95);
  }, 2.5, 0.08, 0.06);
  cab.translate(0, 0, -7.1);
  k.box('glass', 2.2, 0.95, 0.05, 0, 2.75, -8.33, 0.05);
  for (const sx of [-1, 1]) {
    k.box('glass', 0.04, 0.75, 0.9, sx * 1.27, 2.7, -7.6);
    k.box('trim', 0.12, 0.5, 0.12, sx * 1.42, 2.6, -8.0);    // veidrodžiai
    k.box('head', 0.4, 0.14, 0.06, sx * 0.9, 1.3, -8.37);
    k.box('tail', 0.32, 0.16, 0.06, sx * 1.0, 1.15, 8.28);
    k.wheel(0.52, 0.36, sx * 1.02, 0.52, -7.2);
    k.wheel(0.52, 0.62, sx * 0.9, 0.52, -4.5);               // dvigubi varantieji
    for (const z of [5.1, 6.4, 7.7]) k.wheel(0.48, 0.5, sx * 0.97, 0.48, z);
    k.box('trim', 0.04, 0.42, 3.6, sx * 1.2, 0.95, 1.2);     // šoninės apsaugos
  }
  k.box('trim', 2.5, 0.38, 0.16, 0, 0.92, -8.3);   // buferis
  k.box('trim', 2.3, 0.34, 6.4, 0, 0.82, -5.3);    // vilkiko rėmas
  k.box('trim', 1.2, 0.3, 13.0, 0, 1.08, 1.55);    // priekabos rėmas
  k.box('trim', 2.3, 0.14, 0.12, 0, 0.62, 8.15);   // galinė apsauga
  k.box('box', 2.55, 2.75, 13.6, 0, 2.625, 1.45);  // puspriekabė
  return k.build('truck');
}

// ---------- Motociklas su vairuotoju (2.2 m) ----------
function moto() {
  const M = palette(0xb8322a); M.rider = mat('rider', 0x2a2e35, { roughness: 0.8 }); M.helmet = mat('helmet', 0xf2f3f5, { roughness: 0.25, metalness: 0.1 });
  const k = kit(M);
  for (const z of [-0.72, 0.7]) {
    const t = new THREE.TorusGeometry(0.245, 0.068, 8, 22); t.rotateY(Math.PI / 2); t.translate(0, 0.313, z); k.add(t, 'tire');
    const c = new THREE.CylinderGeometry(0.2, 0.2, 0.06, 18); c.rotateZ(Math.PI / 2); c.translate(0, 0.313, z); k.add(c, 'rim');
  }
  const cyl = (m, r, len, x, y, z, rx = 0, rz = 0) => { const g = new THREE.CylinderGeometry(r, r, len, 10); if (rz) g.rotateZ(rz); if (rx) g.rotateX(rx); g.translate(x, y, z); return k.add(g, m); };
  const capsule = (m, r, len, x, y, z, rx = 0, rz = 0) => { const g = new THREE.CapsuleGeometry(r, len, 3, 8); if (rz) g.rotateZ(rz); if (rx) g.rotateX(rx); g.translate(x, y, z); return k.add(g, m); };
  const blob = (m, sx, sy, sz, x, y, z) => { const g = new THREE.SphereGeometry(1, 14, 9); g.scale(sx, sy, sz); g.translate(x, y, z); return k.add(g, m); };
  /** Kapsulė tarp dviejų taškų (galūnės, šakė). */
  const limb = (m, r, a, b) => {
    const A = new THREE.Vector3(...a), B = new THREE.Vector3(...b), d = B.clone().sub(A), len = d.length();
    const g = new THREE.CapsuleGeometry(r, Math.max(0.01, len - 2 * r), 3, 8);
    g.applyQuaternion(new THREE.Quaternion().setFromUnitVectors(new THREE.Vector3(0, 1, 0), d.normalize()));
    g.translate((A.x + B.x) / 2, (A.y + B.y) / 2, (A.z + B.z) / 2); return k.add(g, m);
  };
  for (const sx of [-1, 1]) limb('rim', 0.025, [sx * 0.09, 1.02, -0.5], [sx * 0.09, 0.31, -0.72]); // šakė
  blob('body', 0.17, 0.12, 0.3, 0, 0.9, -0.18);        // bakas
  blob('body', 0.2, 0.2, 0.18, 0, 0.92, -0.62);        // priekinis gaubtas
  k.box('trim', 0.28, 0.1, 0.62, 0, 0.86, 0.3);         // sėdynė
  k.box('rim', 0.3, 0.32, 0.46, 0, 0.5, -0.02);         // variklis
  k.box('body', 0.18, 0.1, 0.4, 0, 0.82, 0.72, -0.3);   // galas
  cyl('rim', 0.045, 0.75, 0.17, 0.4, 0.35, Math.PI / 2 - 0.1); // duslintuvas
  cyl('trim', 0.02, 0.7, 0, 1.08, -0.52, 0, Math.PI / 2);      // vairas
  blob('head', 0.08, 0.07, 0.04, 0, 0.94, -0.81);
  k.box('tail', 0.12, 0.05, 0.03, 0, 0.88, 0.93);
  // vairuotojas (pasilenkęs į priekį)
  limb('rider', 0.17, [0, 1.0, 0.24], [0, 1.36, -0.06]);       // liemuo
  blob('helmet', 0.14, 0.15, 0.16, 0, 1.58, -0.14);           // šalmas
  k.box('glass', 0.2, 0.07, 0.04, 0, 1.58, -0.295);           // antveidis
  for (const sx of [-1, 1]) {
    limb('rider', 0.055, [sx * 0.2, 1.36, -0.04], [sx * 0.31, 1.09, -0.5]);  // rankos iki vairo
    limb('rider', 0.075, [sx * 0.14, 0.98, 0.26], [sx * 0.2, 0.88, -0.18]);  // šlaunys
    limb('rider', 0.06, [sx * 0.2, 0.88, -0.18], [sx * 0.2, 0.45, 0.04]);    // blauzdos
  }
  return k.build('moto');
}

mkdirSync('public/models', { recursive: true });
const exporter = new GLTFExporter();
for (const [name, make] of Object.entries({ car, van, truck, moto })) {
  const obj = make();
  const glb = await new Promise((ok, no) => exporter.parse(obj, ok, no, { binary: true }));
  writeFileSync(`public/models/${name}.glb`, Buffer.from(glb));
  const b = new THREE.Box3().setFromObject(obj), s = b.getSize(new THREE.Vector3());
  console.log(`${name}.glb  ${(glb.byteLength / 1024).toFixed(0)} kB  ${s.x.toFixed(2)} × ${s.y.toFixed(2)} × ${s.z.toFixed(2)} m`);
}
