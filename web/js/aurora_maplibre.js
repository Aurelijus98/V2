// Aurora Globe: MapLibre GL JS for the maplibre Flutter package, from this
// site instead of a CDN, plus what the package does not do itself.
//
// load(config) imports the bundled MapLibre GL JS v6 and PMTiles before the
// first map, and publishes them as `maplibregl` and `pmtiles`, which the
// package's loader then uses as they are. On the way it
//  * wraps the pmtiles:// protocol the package registers, so building tiles
//    read ahead of a flight come from memory (aurora_tiles.js);
//  * notes every map the package creates, to predict the tiles it is about
//    to need (AuroraTiles.watch) and to tell Flutter whether its view has
//    finished loading (settled).
// prefetch(destination) warms the tiles of a flight's destination.
(function () {
  'use strict';

  var maps = [];
  var config = {};
  var loading = null;
  var desktop = !/Mobi/.test(navigator.userAgent);

  function abs(path) { return new URL(path, document.baseURI).href; }

  function script(src) {
    return new Promise(function (resolve, reject) {
      var s = document.createElement('script');
      s.src = src;
      s.async = true;
      s.onload = resolve;
      s.onerror = reject;
      document.head.appendChild(s);
    });
  }

  function stylesheet(href) {
    if (document.querySelector('link[data-aurora-maplibre]')) return;
    var link = document.createElement('link');
    link.rel = 'stylesheet';
    link.href = href;
    link.setAttribute('data-aurora-maplibre', '');
    document.head.appendChild(link);
  }

  function seen(map) {
    maps.push(map);
    if (maps.length > 4) maps.shift();
    if (globalThis.AuroraTiles && config.watch) {
      AuroraTiles.watch(map, { sources: config.watch, desktop: desktop });
    }
  }

  /// A copy of the module namespace (which is frozen), so the pmtiles
  /// protocol the package registers can be wrapped; every map is noted on
  /// its first repaint request (the constructor makes one).
  function adopt(module) {
    var ns = {};
    Object.keys(module).forEach(function (k) { ns[k] = module[k]; });
    ns.addProtocol = function (name, fn) {
      if (name === 'pmtiles' && globalThis.AuroraTiles) fn = AuroraTiles.wrap(fn);
      return module.addProtocol(name, fn);
    };
    var proto = module.Map.prototype;
    if (!proto.__aurora) {
      proto.__aurora = true;
      var repaint = proto.triggerRepaint;
      proto.triggerRepaint = function () {
        if (!this.__auroraSeen) {
          this.__auroraSeen = true;
          try { seen(this); } catch (e) { /* the map works without it */ }
        }
        return repaint.apply(this, arguments);
      };
    }
    return ns;
  }

  /// Resolves true once MapLibre GL JS and PMTiles are in place (false when
  /// they could not be loaded: the package then loads its own).
  function load(options) {
    config = options || {};
    if (loading) return loading;
    if (globalThis.maplibregl) return (loading = Promise.resolve(false));
    var base = config.base || 'vendor/';
    stylesheet(abs(base + 'maplibre-gl/maplibre-gl.css'));
    loading = Promise.all([
      import(abs(base + 'maplibre-gl/maplibre-gl.mjs')),
      globalThis.pmtiles ? null : script(abs(base + 'pmtiles/pmtiles.js')),
    ]).then(function (loaded) {
      var module = loaded[0];
      try {
        // Tiles parse on more cores; more photo tiles in flight.
        var cores = navigator.hardwareConcurrency || 4;
        module.setWorkerCount(Math.max(2, Math.min(8, cores - 2)));
        module.setMaxParallelImageRequests(desktop ? 32 : 20);
      } catch (e) { /* defaults */ }
      globalThis.maplibregl = adopt(module);
      return true;
    }).catch(function (e) {
      console.warn('[Aurora] bundled MapLibre GL JS not loaded', e);
      loading = null;
      return false;
    });
    return loading;
  }

  /// Whether the newest map has every tile of its view (true without one).
  function settled() {
    var map = maps[maps.length - 1];
    if (!map) return true;
    try { return map.areTilesLoaded(); } catch (e) { return true; }
  }

  function tileAt(lng, lat, z) {
    var n = Math.pow(2, z);
    return [
      Math.min(n - 1, Math.max(0, Math.floor(AuroraTiles.mercX(lng) * n))),
      Math.min(n - 1, Math.max(0, Math.floor(AuroraTiles.mercY(lat) * n))),
    ];
  }

  function around(template, lng, lat, z, radius) {
    var t = tileAt(lng, lat, z), n = Math.pow(2, z);
    for (var dy = -radius; dy <= radius; dy++) {
      var y = t[1] + dy;
      if (y < 0 || y >= n) continue;
      for (var dx = -radius; dx <= radius; dx++) {
        var x = ((t[0] + dx) % n + n) % n;
        AuroraTiles.warm(template.replace('{z}', z).replace('{x}', x).replace('{y}', y));
      }
    }
  }

  /// Warms the tiles of a flight's destination: photo levels the descent
  /// passes through, terrain, streets, and the buildings into memory.
  /// d: {lng, lat, overture?: 'pmtiles://…'}.
  function prefetch(d) {
    if (!globalThis.AuroraTiles || !d) return;
    var lng = d.lng, lat = d.lat;
    if (config.satellite) {
      for (var z = 5; z <= 13; z++) {
        around(config.satellite, lng, lat, z + 1, z >= 10 && desktop ? 2 : 1);
      }
    }
    if (config.dem) {
      for (var zd = 9; zd <= 12; zd++) around(config.dem, lng, lat, zd, 1);
    }
    var map = maps[maps.length - 1];
    var osm = map && map.getSource && map.getSource('osm');
    if (osm && osm.tiles && osm.tiles[0]) {
      for (var zs = 12; zs <= 14; zs++) around(osm.tiles[0], lng, lat, zs, 1);
    }
    if (d.overture) {
      [14, 13].slice(0, desktop ? 2 : 1).forEach(function (zb) {
        var t = tileAt(lng, lat, zb);
        for (var by = -1; by <= 1; by++) {
          for (var bx = -1; bx <= 1; bx++) AuroraTiles.prefetch(d.overture, zb, t[0] + bx, t[1] + by);
        }
      });
    }
  }

  globalThis.AuroraMapLibre = { load: load, settled: settled, prefetch: prefetch };
})();
