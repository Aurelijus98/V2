// Terra service worker: app shell + žemėlapio plytelių kešas (offline / greitesnis pakartotinis atidarymas)
const V = 'terra-v5', TILES = 'terra-tiles-v1', MAX_TILES = 2000;
self.addEventListener('install', e => { self.skipWaiting(); e.waitUntil(caches.open(V).then(c => c.addAll(['./', './index.html']))); });
self.addEventListener('activate', e => e.waitUntil((async () => {
  for (const k of await caches.keys()) if (![V, TILES].includes(k)) await caches.delete(k);
  await self.clients.claim();
})()));
const isTile = u => /api\.protomaps\.com\/tiles\/v4\/|protomaps\.github\.io\/basemaps-assets\/|tiles\.mapterhorn\.com|tiles\.openfreemap\.org|arcgisonline\.com|gibs\.earthdata|upload\.wikimedia\.org/.test(u);
let trimTimer;
self.addEventListener('fetch', e => {
  const req = e.request; if (req.method !== 'GET') return;
  const url = req.url;
  if (url.includes('/api/')) return; // API – visada tinklas
  if (isTile(url) || /\/uploads\/|\/assets\//.test(url)) {
    e.respondWith((async () => {
      const cache = await caches.open(isTile(url) ? TILES : V);
      const hit = await cache.match(req); if (hit) return hit;
      const res = await fetch(req);
      if (res.ok || res.type === 'opaque') { cache.put(req, res.clone()); clearTimeout(trimTimer); trimTimer = setTimeout(trim, 5000); }
      return res;
    })());
  } else if (req.mode === 'navigate') {
    e.respondWith(fetch(req).catch(() => caches.match('./index.html')));
  }
});
async function trim() {
  const c = await caches.open(TILES), keys = await c.keys();
  for (let i = 0; i < keys.length - MAX_TILES; i++) await c.delete(keys[i]);
}
