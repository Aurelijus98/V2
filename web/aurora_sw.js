// Aurora service worker: the app and the map tiles kept on the device, so a
// second visit starts faster and a visited area opens offline.
//
// * The page itself (navigations): network first, the saved copy only when
//   offline, so a new deploy is always picked up.
// * App files of this deploy (same origin): kept in a cache named after the
//   deploy (VERSION, the commit); files with ?v=<commit> are taken from it
//   first, the rest are served from it and refreshed in the background.
//   A new deploy installs a new worker, which deletes the old caches.
// * Map data (OpenFreeMap vector tiles, glyphs and TileJSON, Mapterhorn
//   terrain, NASA city lights, Esri photo tiles): cache first, in a
//   tile cache capped at MAX_TILES entries (oldest dropped first). Range
//   requests (the Overture PMTiles buildings) and failed or opaque
//   responses are never stored.
'use strict';

var VERSION = '__AURORA_BUILD__';
var SHELL = 'aurora-shell-' + VERSION;
var TILES = 'aurora-tiles-v1';
var MAX_TILES = 2500;
var TRIM_EVERY = 60;

var TILE_HOSTS = [
  'tiles.openfreemap.org',
  'tiles.mapterhorn.com',
  'gibs.earthdata.nasa.gov',
  'server.arcgisonline.com',
];

self.addEventListener('install', function (event) {
  // The page and its bootstrap, so an offline reload has something to
  // start from; everything else is saved as it is first used.
  event.waitUntil(
    caches.open(SHELL).then(function (cache) {
      return cache.addAll(['./', 'flutter_bootstrap.js?v=' + VERSION]).catch(function () {});
    }).then(function () { return self.skipWaiting(); })
  );
});

self.addEventListener('activate', function (event) {
  event.waitUntil(
    caches.keys().then(function (keys) {
      return Promise.all(keys.map(function (key) {
        if (key.indexOf('aurora-shell-') === 0 && key !== SHELL) return caches.delete(key);
        return null;
      }));
    }).then(function () { return self.clients.claim(); })
  );
});

function isTile(url) {
  return TILE_HOSTS.indexOf(url.hostname) !== -1;
}

var puts = 0;
function trimTiles() {
  return caches.open(TILES).then(function (cache) {
    return cache.keys().then(function (keys) {
      var extra = keys.length - MAX_TILES;
      if (extra <= 0) return null;
      // Cache keys come back oldest first.
      return Promise.all(keys.slice(0, extra).map(function (k) { return cache.delete(k); }));
    });
  }).catch(function () {});
}

function storable(response) {
  return response && response.ok && response.status === 200 && response.type !== 'opaque';
}

function tileFirst(request) {
  return caches.open(TILES).then(function (cache) {
    return cache.match(request).then(function (hit) {
      if (hit) return hit;
      return fetch(request).then(function (response) {
        if (storable(response)) {
          cache.put(request, response.clone()).then(function () {
            if (++puts % TRIM_EVERY === 0) trimTiles();
          }).catch(function () {});
        }
        return response;
      });
    });
  });
}

function tileRefresh(request, event) {
  return caches.open(TILES).then(function (cache) {
    return cache.match(request).then(function (hit) {
      var network = fetch(request).then(function (response) {
        if (storable(response)) cache.put(request, response.clone()).catch(function () {});
        return response;
      });
      if (hit) {
        event.waitUntil(network.catch(function () {}));
        return hit;
      }
      return network;
    });
  });
}

function shellFirst(request) {
  return caches.open(SHELL).then(function (cache) {
    return cache.match(request).then(function (hit) {
      if (hit) return hit;
      return fetch(request).then(function (response) {
        if (storable(response)) cache.put(request, response.clone()).catch(function () {});
        return response;
      });
    });
  });
}

function shellRefresh(request, event) {
  return caches.open(SHELL).then(function (cache) {
    return cache.match(request).then(function (hit) {
      var network = fetch(request).then(function (response) {
        if (storable(response)) cache.put(request, response.clone()).catch(function () {});
        return response;
      });
      if (hit) {
        event.waitUntil(network.catch(function () {}));
        return hit;
      }
      return network;
    });
  });
}

function page(request) {
  return fetch(request).then(function (response) {
    if (storable(response)) {
      var copy = response.clone();
      caches.open(SHELL).then(function (cache) { return cache.put('./', copy); }).catch(function () {});
    }
    return response;
  }).catch(function () {
    return caches.open(SHELL).then(function (cache) {
      return cache.match('./').then(function (hit) {
        return hit || Response.error();
      });
    });
  });
}

self.addEventListener('fetch', function (event) {
  var request = event.request;
  if (request.method !== 'GET' || request.headers.has('range')) return;
  var url = new URL(request.url);
  if (request.mode === 'navigate') {
    if (url.origin === self.location.origin) event.respondWith(page(request));
    return;
  }
  if (url.origin === self.location.origin) {
    // Only this app's own folder (the worker's scope).
    if (request.url.indexOf(self.registration.scope) !== 0) return;
    if (url.pathname.endsWith('aurora_sw.js')) return;
    event.respondWith(url.searchParams.has('v') ? shellFirst(request) : shellRefresh(request, event));
    return;
  }
  if (!isTile(url)) return;
  // TileJSON and style documents (no file extension, or .json) can point to
  // a newer tile set: served from the cache but refreshed each time. Tiles,
  // glyphs and terrain never change at a URL: cache first.
  var last = url.pathname.split('/').pop();
  var doc = url.hostname !== 'server.arcgisonline.com' &&
    (last.indexOf('.') === -1 || /\.json$/.test(last));
  event.respondWith(doc ? tileRefresh(request, event) : tileFirst(request));
});
