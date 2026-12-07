// Terra service worker: app shell + map tile cache + photo cache (offline / faster repeat visits).
// Every runtime cache is capped, so storage stays bounded however much someone browses.
const V = 'terra-v7', TILES = 'terra-tiles-v1', IMGS = 'terra-img-v1';
const LIMITS = { [TILES]: 2000, [IMGS]: 400 };
self.addEventListener('install', e => { self.skipWaiting(); e.waitUntil(caches.open(V).then(c => c.addAll(['./', './index.html']))); });
self.addEventListener('activate', e => e.waitUntil((async () => {
  for (const k of await caches.keys()) if (![V, TILES, IMGS].includes(k)) await caches.delete(k);
  await self.clients.claim();
})()));
const isTile = u => /api\.protomaps\.com\/tiles\/v4\/|protomaps\.github\.io\/basemaps-assets\/|tiles\.mapterhorn\.com|tiles\.openfreemap\.org|arcgisonline\.com|gibs\.earthdata/.test(u);
const isImg = u => /\/uploads\/|\/seed\/|upload\.wikimedia\.org/.test(u);
const trimTimers = {};
self.addEventListener('fetch', e => {
  const req = e.request; if (req.method !== 'GET') return;
  const url = req.url;
  if (url.includes('/api/') || url.includes('/tiles/spots/')) return; // live data: always the network (HTTP cache still applies)
  if (new URL(url).pathname.includes('/app/')) return; // the Flutter app (…/app/) has its own service worker
  const bucket = isTile(url) ? TILES : isImg(url) ? IMGS : /\/assets\//.test(url) ? V : null;
  if (bucket) {
    e.respondWith((async () => {
      const cache = await caches.open(bucket);
      const hit = await cache.match(req); if (hit) return hit;
      const res = await fetch(req);
      if (res.ok || res.type === 'opaque') {
        cache.put(req, res.clone());
        if (LIMITS[bucket]) { clearTimeout(trimTimers[bucket]); trimTimers[bucket] = setTimeout(() => trim(bucket), 5000); }
      }
      return res;
    })());
  } else if (req.mode === 'navigate') {
    e.respondWith(fetch(req).catch(() => caches.match('./index.html')));
  }
});
async function trim(name) {
  const c = await caches.open(name), keys = await c.keys();
  for (let i = 0; i < keys.length - LIMITS[name]; i++) await c.delete(keys[i]); // oldest first
}
